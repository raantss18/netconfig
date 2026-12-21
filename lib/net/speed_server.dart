/// The local test page: a small HTTP server opened on demand on ONE LAN
/// address, for a limited time, behind a random token, and answering
/// only clients of the listed private ranges. It never contacts anything.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/net/net_tools.dart';
import 'package:netconfig/net/speed_page_assets.dart';

/// Interfaces never offered for the page (containers, bridges, VMs).
bool isExcludedIface(String name) =>
    name.startsWith('docker') ||
    name.startsWith('br-') ||
    name.startsWith('virbr') ||
    name.startsWith('veth');

/// Local networks the page can listen on: a private address on a real
/// interface.
List<LocalNet> speedPageCandidates(List<LocalNet> nets) => [
  for (final n in nets)
    if (!isExcludedIface(n.iface) && isPrivateIpv4(n.address)) n,
];

/// Ranges whose clients the page answers: the local network of [bound]
/// and the private subnets of [subnets]. A range that is not entirely
/// inside RFC 1918 is never added.
List<Cidr> allowedRanges(LocalNet bound, List<Subnet> subnets) {
  final out = <Cidr>[];
  void add(Cidr? c) {
    if (c == null || !isPrivateRange(c)) return;
    if (out.any((o) => o.toString() == c.toString())) return;
    out.add(c);
  }

  add(bound.cidr);
  for (final s in subnets) {
    add(s.range);
  }
  return out;
}

/// Whether [ip] belongs to one of [allowed].
bool isAllowedClient(String ip, List<Cidr> allowed) =>
    allowed.any((c) => c.contains(ip));

/// A random 128-bit token, URL-safe without padding (22 characters).
String newPageToken([Random? random]) {
  final r = random ?? Random.secure();
  final bytes = Uint8List.fromList(List.generate(16, (_) => r.nextInt(256)));
  return base64Url.encode(bytes).replaceAll('=', '');
}

/// Compares [a] and [b] in a time that does not depend on where they
/// differ.
bool constantTimeEquals(String a, String b) {
  final x = utf8.encode(a);
  final y = utf8.encode(b);
  var diff = x.length ^ y.length;
  for (var i = 0; i < x.length; i++) {
    diff |= x[i] ^ (i < y.length ? y[i] : 0);
  }
  return diff == 0;
}

/// Limits of the page server; the defaults are the documented ones
/// (SECURITY.md), smaller values are only used by tests.
class SpeedServerLimits {
  const SpeedServerLimits({
    this.idle = const Duration(seconds: 10),
    this.perRequest = const Duration(seconds: 30),
    this.perIp = 4,
    this.total = 8,
    this.requestBytes = maxRequestBytes,
    this.sessionBytes = 1000000000,
    this.resultBytes = 4096,
    this.resultsPerSession = 20,
    this.resultsPerMinute = 3,
  });

  final Duration idle;
  final Duration perRequest;

  /// Requests handled at the same time, per client address and in all.
  final int perIp;
  final int total;
  final int requestBytes;
  final int sessionBytes;
  final int resultBytes;
  final int resultsPerSession;
  final int resultsPerMinute;
}

/// A result posted by a browser.
class SpeedPageResult {
  const SpeedPageResult(this.clientIp, this.result, this.at);
  final String clientIp;
  final BrowserResult result;
  final DateTime at;
}

/// What the page cubit needs of an open page; faked in tests.
abstract class SpeedPageHandle {
  Uri get url;
  DateTime get expiresAt;
  List<Cidr> get allowed;
  Stream<SpeedPageResult> get results;

  /// Completes once the page is closed (expired or stopped).
  Future<void> get done;
  Future<void> stop();
}

/// The exact Content-Security-Policy of every answer.
const speedPageCsp =
    "default-src 'none'; script-src 'self'; style-src 'self'; "
    "connect-src 'self'; img-src 'none'; base-uri 'none'; "
    "form-action 'none'; frame-ancestors 'none'";

class SpeedPageServer implements SpeedPageHandle {
  SpeedPageServer._(
    this._server,
    this._token,
    this.allowed,
    this.expiresAt,
    this._profile,
    this._limits,
  ) : _host = '${_server.address.address}:${_server.port}';

  /// Opens the page on [address] (a LAN address; loopback in tests) for
  /// [lifetime]. [port] 0 picks a free port.
  static Future<SpeedPageServer> start({
    required InternetAddress address,
    required List<Cidr> allowed,
    required Duration lifetime,
    SpeedProfile profile = SpeedProfile.standard,
    SpeedServerLimits limits = const SpeedServerLimits(),
    int port = 0,
  }) async {
    final server = await HttpServer.bind(address, port);
    server
      ..idleTimeout = limits.idle
      ..autoCompress = false
      ..serverHeader = null;
    final page = SpeedPageServer._(
      server,
      newPageToken(),
      List.unmodifiable(allowed),
      DateTime.now().add(lifetime),
      profile,
      limits,
    );
    page._timer = Timer(lifetime, () => unawaited(page.stop()));
    server.listen((r) => unawaited(page._handle(r)));
    return page;
  }

  final HttpServer _server;
  final String _token;
  final String _host;
  final SpeedProfile _profile;
  final SpeedServerLimits _limits;
  @override
  final List<Cidr> allowed;
  @override
  final DateTime expiresAt;
  Timer? _timer;
  final _results = StreamController<SpeedPageResult>.broadcast();
  final _done = Completer<void>();
  bool _stopped = false;
  final _activeByIp = <String, int>{};
  var _active = 0;
  var _sessionBytes = 0;
  var _resultCount = 0;
  final _resultTimes = <String, List<DateTime>>{};

  int get port => _server.port;

  @override
  Uri get url => Uri.parse('http://$_host/t/$_token/');

  @override
  Stream<SpeedPageResult> get results => _results.stream;

  @override
  Future<void> get done => _done.future;

  bool get isOpen => !_stopped;

  @override
  Future<void> stop() async {
    if (_stopped) {
      await _done.future;
      return;
    }
    _stopped = true;
    _timer?.cancel();
    try {
      await _server.close(force: true);
    } on Object {
      // Already closed.
    }
    await _results.close();
    if (!_done.isCompleted) _done.complete();
  }

  void _headers(HttpResponse res) {
    res.headers
      ..set('Content-Security-Policy', speedPageCsp)
      ..set('Referrer-Policy', 'no-referrer')
      ..set('Cross-Origin-Resource-Policy', 'same-origin')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Cache-Control', 'no-store');
  }

  Future<void> _plain(HttpRequest req, int status, [String text = '']) async {
    final res = req.response..statusCode = status;
    _headers(res);
    res.headers.contentType = ContentType.text;
    res.write(text);
    try {
      await res.close();
    } on Object {
      // Client gone.
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final ip = req.connectionInfo?.remoteAddress.address ?? '';
    if (_stopped) return await _plain(req, 503);
    if (!isAllowedClient(ip, allowed)) {
      return await _plain(req, 403, 'Interdit');
    }
    final host = req.headers.value(HttpHeaders.hostHeader) ?? '';
    if (host.toLowerCase() != _host) return await _plain(req, 404);
    final segments = req.uri.pathSegments;
    if (segments.length != 3 ||
        segments[0] != 't' ||
        !constantTimeEquals(segments[1], _token)) {
      return await _plain(req, 404);
    }
    if ((_activeByIp[ip] ?? 0) >= _limits.perIp || _active >= _limits.total) {
      return await _plain(req, 429, 'Trop de requêtes');
    }
    _active++;
    _activeByIp[ip] = (_activeByIp[ip] ?? 0) + 1;
    final deadline = DateTime.now().add(_limits.perRequest);
    // At the deadline the connection itself is destroyed: a body that
    // stalls, or a client that stops reading, cannot keep its slot open.
    final res = req.response..deadline = _limits.perRequest;
    try {
      final name = segments[2];
      // The socket is closed by then; this only guards against a handler
      // that would not notice.
      await _route(
        req,
        ip,
        name,
        deadline,
      ).timeout(_limits.perRequest + _afterDeadline, onTimeout: () {});
    } on Object {
      // A broken connection: nothing to answer.
    } finally {
      // Done in time: the timer must not cut a later keep-alive request.
      res.deadline = null;
      _active--;
      final left = (_activeByIp[ip] ?? 1) - 1;
      if (left <= 0) {
        _activeByIp.remove(ip);
      } else {
        _activeByIp[ip] = left;
      }
    }
  }

  Future<void> _route(
    HttpRequest req,
    String ip,
    String name,
    DateTime deadline,
  ) async {
    final get = req.method == 'GET';
    final post = req.method == 'POST';
    switch (name) {
      case '' when get:
        return await _file(req, 'text/html', speedPageHtml(_profile));
      case 'app.js' when get:
        return await _file(req, 'text/javascript', speedPageJs);
      case 'app.css' when get:
        return await _file(req, 'text/css', speedPageCss);
      case 'ping' when get:
        return await _plain(req, 200);
      case '__down' when get:
        return await _down(req, deadline);
      case '__up' when post:
        return await _up(req, deadline);
      case 'result' when post:
        return await _result(req, ip);
      case '' ||
          'app.js' ||
          'app.css' ||
          'ping' ||
          '__down' ||
          '__up' ||
          'result':
        return await _plain(req, 405);
      default:
        return await _plain(req, 404);
    }
  }

  Future<void> _file(HttpRequest req, String type, String body) async {
    final res = req.response..statusCode = 200;
    _headers(res);
    res.headers.set(HttpHeaders.contentTypeHeader, '$type; charset=utf-8');
    res.add(utf8.encode(body));
    await res.close();
  }

  /// Bounded by the size of a request and by what is left of the session.
  bool _reserve(int bytes) {
    if (_sessionBytes + bytes > _limits.sessionBytes) return false;
    _sessionBytes += bytes;
    return true;
  }

  static final _buffer = Uint8List(64 * 1024);

  static const _afterDeadline = Duration(seconds: 1);

  Future<void> _down(HttpRequest req, DateTime deadline) async {
    final text = req.uri.queryParameters['bytes'] ?? '';
    final n = RegExp(r'^\d{1,10}$').hasMatch(text) ? int.parse(text) : -1;
    if (n < 1 || n > _limits.requestBytes) return await _plain(req, 400);
    if (!_reserve(n)) return await _plain(req, 429, 'Volume maximal atteint');
    final res = req.response..statusCode = 200;
    _headers(res);
    res.headers.contentType = ContentType.binary;
    res.contentLength = n;
    var left = n;
    while (left > 0) {
      if (_stopped || DateTime.now().isAfter(deadline)) {
        // The answer stays short of its length: the client sees an error.
        unawaited(res.close().catchError((Object _) {}));
        return;
      }
      final len = left < _buffer.length ? left : _buffer.length;
      res.add(Uint8List.sublistView(_buffer, 0, len));
      left -= len;
      await res.flush();
    }
    await res.close();
  }

  Future<void> _up(HttpRequest req, DateTime deadline) async {
    final declared = req.contentLength;
    if (declared > _limits.requestBytes) return await _plain(req, 413);
    var got = 0;
    var tooBig = false;
    await for (final b in req) {
      got += b.length;
      if (got > _limits.requestBytes || !_reserve(b.length)) {
        tooBig = true;
        break;
      }
      if (DateTime.now().isAfter(deadline)) return await _plain(req, 408);
    }
    if (tooBig) return await _plain(req, 413);
    final res = req.response..statusCode = 200;
    _headers(res);
    res.headers.contentType = ContentType.json;
    res.write('{"bytes":$got}');
    await res.close();
  }

  Future<void> _result(HttpRequest req, String ip) async {
    final max = _limits.resultBytes;
    if (req.contentLength > max) return await _plain(req, 400);
    final bytes = BytesBuilder(copy: false);
    await for (final b in req) {
      bytes.add(b);
      if (bytes.length > max) return await _plain(req, 400);
    }
    final now = DateTime.now();
    final recent = (_resultTimes[ip] ?? [])
      ..removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
    _resultTimes[ip] = recent;
    if (_resultCount >= _limits.resultsPerSession ||
        recent.length >= _limits.resultsPerMinute) {
      return await _plain(req, 429, 'Trop de résultats');
    }
    BrowserResult? r;
    try {
      r = parseBrowserResult(jsonDecode(utf8.decode(bytes.takeBytes())));
    } on Object {
      r = null;
    }
    if (r == null) return await _plain(req, 400);
    _resultCount++;
    recent.add(now);
    if (!_results.isClosed) _results.add(SpeedPageResult(ip, r, now));
    return await _plain(req, 200, 'ok');
  }
}
