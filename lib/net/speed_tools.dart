/// Running speed tests: ping series, iperf3, and an HTTP client for a
/// test server (`__down`, `__up`). Every external program is started with
/// a list of arguments built from validated values only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/net/net_tools.dart';

/// Lets the user stop a running HTTP test.
class SpeedCancel {
  final _done = Completer<void>();
  bool get isCancelled => _done.isCompleted;
  Future<void> get whenCancelled => _done.future;
  void cancel() {
    if (!_done.isCompleted) _done.complete();
  }
}

/// A test that could not run, with a message for the user.
class SpeedTestException implements Exception {
  const SpeedTestException(this.message, {this.bytes = 0});
  final String message;

  /// Bytes already moved by the transfer that failed (counted in the
  /// volume of the test).
  final int bytes;
  @override
  String toString() => message;
}

/// Outcome of an HTTP transfer.
class HttpTransfer {
  const HttpTransfer({
    required this.bytes,
    required this.elapsed,
    this.samples = const [],
    this.stoppedByTime = false,
    this.cancelled = false,
  });

  /// Bytes counted on the wire (compressed bodies are not expanded).
  final int bytes;
  final Duration elapsed;
  final List<RateSample> samples;
  final bool stoppedByTime;
  final bool cancelled;

  int? get kbps => rateFromSamples(samples) ?? rateKbps(bytes, elapsed);
}

/// What the speed cubits need from the system; faked in tests.
abstract class SpeedEngine {
  /// Round-trip times of [count] pings to [host] (null: lost). [cancel]
  /// stops the pings; the answers already received are kept.
  Future<List<double?>> pingSamples(
    String host, {
    int count = 20,
    SpeedCancel? cancel,
  });

  Future<bool> hasIperf3();

  /// Whether a TCP connection to [host]:[port] opens within 900 ms.
  Future<bool> probePort(String host, int port);

  Future<IperfResult> iperf(
    String host,
    int port, {
    int seconds = 10,
    int streams = 1,
    bool reverse = false,
  });

  Future<HttpTransfer> download(
    Uri base, {
    required int bytes,
    int streams = 4,
    Duration maxDuration = const Duration(seconds: 10),
    SpeedCancel? cancel,
  });

  /// Round-trip times of [count] empty requests (`__down?bytes=0`) to the
  /// test server at [base], after one request that opens the connection
  /// (null: no answer within 3 s). Used when ICMP gets no answer.
  Future<List<double?>> httpLatency(
    Uri base, {
    int count = 10,
    SpeedCancel? cancel,
  });

  Future<HttpTransfer> upload(
    Uri base, {
    required int bytes,
    int streams = 4,
    Duration maxDuration = const Duration(seconds: 10),
    SpeedCancel? cancel,
  });
}

/// Only an IPv4 address can be a target of ping or iperf3 here.
bool isValidSpeedHost(String host) =>
    Cidr.ipToInt(host) != null &&
    RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host) &&
    isValidTarget(host);

class IoSpeedEngine implements SpeedEngine {
  IoSpeedEngine({
    HttpClient Function()? httpClient,
    bool Function(String base)? baseCheck,
  }) : _newClient = httpClient ?? HttpClient.new,
       _baseCheck = baseCheck ?? isValidSpeedBase;

  final HttpClient Function() _newClient;

  /// [isValidSpeedBase]; tests also accept the loopback address.
  final bool Function(String base) _baseCheck;

  // ------------------------------------------------------------ ping ----

  /// Arguments of `ping`; [interval] 0.2 s first, 1 s when refused.
  static List<String> pingArgs(String host, int count, String interval) => [
    '-n',
    '-c',
    '$count',
    '-i',
    interval,
    '-W',
    '1',
    host,
  ];

  @override
  Future<List<double?>> pingSamples(
    String host, {
    int count = 20,
    SpeedCancel? cancel,
  }) async {
    if (!isValidSpeedHost(host)) {
      throw const SpeedTestException('Adresse invalide.');
    }
    final n = count.clamp(1, 100);
    bool cancelled() => cancel?.isCancelled ?? false;
    // Null when ping cannot start or does not end within [seconds]. The
    // process is killed on time-out and on [cancel].
    Future<ProcessResult?> run(String interval, int seconds) async {
      if (cancelled()) return null;
      final Process p;
      try {
        p = await Process.start('ping', pingArgs(host, n, interval));
      } on Object {
        return null;
      }
      final out = StringBuffer();
      final err = StringBuffer();
      final outDone = p.stdout
          .transform(systemEncoding.decoder)
          .forEach(out.write);
      final errDone = p.stderr
          .transform(systemEncoding.decoder)
          .forEach(err.write);
      var timedOut = false;
      final timer = Timer(Duration(seconds: seconds), () {
        timedOut = true;
        p.kill();
      });
      unawaited(cancel?.whenCancelled.then((_) => p.kill()));
      final code = await p.exitCode;
      timer.cancel();
      try {
        await Future.wait([outDone, errDone])
            .timeout(const Duration(seconds: 2));
      } on Object {
        // Keep what was read.
      }
      if (timedOut) return null;
      return ProcessResult(p.pid, code, '$out', '$err');
    }

    var r = await run('0.2', n ~/ 5 + 6);
    final out = r == null ? '' : '${r.stdout}';
    // Some ping versions refuse an interval under 1 s for a user.
    if (!cancelled() &&
        (r == null || (r.exitCode != 0 && !out.contains('bytes from')))) {
      final err = r == null ? '' : '${r.stderr}';
      if (r == null || err.trim().isNotEmpty) r = await run('1', n + 6);
    }
    if (r == null) {
      if (cancelled()) return const [];
      throw const SpeedTestException('ping est indisponible ou ne répond pas.');
    }
    final samples = parsePingSamples('${r.stdout}');
    if (cancelled()) return samples;
    return samples.isEmpty ? List.filled(n, null) : samples;
  }

  // ---------------------------------------------------------- iperf3 ----

  @override
  Future<bool> hasIperf3() => hasCommand('iperf3');

  @override
  Future<bool> probePort(String host, int port) async {
    if (!isValidSpeedHost(host) || port < 1 || port > 65535) return false;
    try {
      final s = await Socket.connect(
        host,
        port,
        timeout: const Duration(milliseconds: 900),
      );
      s.destroy();
      return true;
    } on Object {
      return false;
    }
  }

  /// Arguments of `iperf3`, from validated values only.
  static List<String> iperfArgs(
    String host,
    int port, {
    required int seconds,
    required int streams,
    required bool reverse,
  }) => [
    '-c',
    host,
    '-p',
    '$port',
    '-t',
    '$seconds',
    '-P',
    '$streams',
    '-J',
    if (reverse) '-R',
  ];

  @override
  Future<IperfResult> iperf(
    String host,
    int port, {
    int seconds = 10,
    int streams = 1,
    bool reverse = false,
  }) async {
    if (!isValidSpeedHost(host) || !isValidIperfPort(port)) {
      throw const SpeedTestException('Adresse ou port invalide.');
    }
    final secs = seconds.clamp(1, 30);
    final Process p;
    try {
      p = await Process.start(
        'iperf3',
        iperfArgs(
          host,
          port,
          seconds: secs,
          streams: streams.clamp(1, 8),
          reverse: reverse,
        ),
      );
    } on ProcessException {
      return const IperfResult(
        error: 'iperf3 n’est pas installé sur cette machine.',
      );
    }
    final out = BytesBuilder(copy: false);
    final stdoutDone = p.stdout.listen((b) {
      if (out.length < 4 << 20) out.add(b);
    }).asFuture<void>();
    unawaited(p.stderr.drain<void>());
    var killed = false;
    final timer = Timer(Duration(seconds: secs + 10), () {
      killed = true;
      p.kill();
    });
    await p.exitCode;
    timer.cancel();
    try {
      await stdoutDone.timeout(const Duration(seconds: 2));
    } on Object {
      // Keep what was read.
    }
    if (killed) {
      return const IperfResult(error: 'iperf3 ne répond plus : test arrêté.');
    }
    return parseIperf3Json(utf8.decode(out.takeBytes(), allowMalformed: true));
  }

  // ------------------------------------------------------------ HTTP ----

  /// User-Agent of every request: the program name, nothing else.
  static const userAgent = 'netconfig';

  HttpClient _client() => _newClient()
    ..userAgent = userAgent
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 5)
    ..idleTimeout = const Duration(seconds: 5);

  static void _check(HttpClientResponse r) {
    if (r.statusCode == 200) return;
    throw SpeedTestException(switch (r.statusCode) {
      429 =>
        'Le serveur de test limite le nombre de tests (429) : réessayez '
            'plus tard.',
      403 => 'Le serveur de test refuse cet appareil (403).',
      >= 300 && < 400 =>
        'Le serveur de test renvoie ailleurs (${r.statusCode}) : '
            'redirection non suivie.',
      _ => 'Le serveur de test répond ${r.statusCode}.',
    });
  }

  void _checkBase(Uri base) {
    if (!_baseCheck(base.toString())) {
      throw const SpeedTestException('Adresse du serveur de test invalide.');
    }
  }

  @override
  Future<HttpTransfer> download(
    Uri base, {
    required int bytes,
    int streams = 4,
    Duration maxDuration = const Duration(seconds: 10),
    SpeedCancel? cancel,
  }) => _transfer(
    base,
    bytes: bytes,
    streams: streams,
    maxDuration: maxDuration,
    cancel: cancel,
    upload: false,
  );

  @override
  Future<HttpTransfer> upload(
    Uri base, {
    required int bytes,
    int streams = 4,
    Duration maxDuration = const Duration(seconds: 10),
    SpeedCancel? cancel,
  }) => _transfer(
    base,
    bytes: bytes,
    streams: streams,
    maxDuration: maxDuration,
    cancel: cancel,
    upload: true,
  );

  @override
  Future<List<double?>> httpLatency(
    Uri base, {
    int count = 10,
    SpeedCancel? cancel,
  }) async {
    _checkBase(base);
    final n = count.clamp(1, 50);
    final client = _client();
    final out = <double?>[];
    try {
      for (var i = 0; i <= n; i++) {
        if (cancel?.isCancelled ?? false) break;
        final sw = Stopwatch()..start();
        double? ms;
        try {
          final req = await client
              .getUrl(base.resolve('__down?bytes=0'))
              .timeout(const Duration(seconds: 3));
          req
            ..followRedirects = false
            ..persistentConnection = true;
          req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
          final res = await req.close().timeout(const Duration(seconds: 3));
          _check(res);
          await res.drain<void>().timeout(const Duration(seconds: 3));
          ms = sw.elapsedMicroseconds / 1000;
        } on SpeedTestException {
          rethrow;
        } on Object {
          ms = null;
        }
        // The first request also opens the connection (TLS): not counted.
        if (i > 0) out.add(ms != null && ms <= maxMs ? ms : null);
      }
    } finally {
      client.close(force: true);
    }
    return out;
  }

  /// Shared buffer of every upload: 64 KB of zeros, never written to.
  static final _zeros = Uint8List(64 * 1024);

  Future<HttpTransfer> _transfer(
    Uri base, {
    required int bytes,
    required int streams,
    required Duration maxDuration,
    required bool upload,
    SpeedCancel? cancel,
  }) async {
    _checkBase(base);
    final total = bytes.clamp(1, 1000000000);
    final n = streams.clamp(1, 8);
    final client = _client();
    final sw = Stopwatch()..start();
    final samples = <RateSample>[];
    var counted = 0;
    var stop = false;
    var byTime = false;
    final subs = <StreamSubscription<List<int>>>{};
    final requests = <HttpClientRequest>{};
    final stopped = Completer<void>();
    void halt() {
      stop = true;
      if (!stopped.isCompleted) stopped.complete();
      for (final s in subs) {
        unawaited(s.cancel());
      }
      for (final r in requests) {
        r.abort();
      }
    }

    final timer = Timer(maxDuration, () {
      byTime = true;
      halt();
    });
    unawaited(cancel?.whenCancelled.then((_) => halt()));
    void count(int len) {
      counted += len;
      samples.add(RateSample(sw.elapsed, counted));
      if (!upload && counted >= total) halt();
    }

    Future<void> worker(int share) async {
      var left = share;
      while (left > 0 && !stop) {
        final size = clampTestBytes(left < chunkBytes ? left : chunkBytes);
        left -= size;
        final HttpClientRequest req;
        if (upload) {
          req = await client.postUrl(base.resolve('__up'));
        } else {
          req = await client.getUrl(base.resolve('__down?bytes=$size'));
        }
        requests.add(req);
        req
          ..followRedirects = false
          ..persistentConnection = true;
        req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (upload) {
          req.contentLength = size;
          req.headers.contentType = ContentType.binary;
          var sent = 0;
          while (sent < size && !stop) {
            final len = size - sent < _zeros.length
                ? size - sent
                : _zeros.length;
            req.add(Uint8List.sublistView(_zeros, 0, len));
            await req.flush();
            sent += len;
            count(len);
          }
          if (stop) return;
        }
        final res = await req.close();
        requests.remove(req);
        _check(res);
        if (upload) {
          await res.drain<void>();
          continue;
        }
        final done = Completer<void>();
        late final StreamSubscription<List<int>> sub;
        sub = res.listen(
          (b) => count(b.length),
          onDone: () {
            subs.remove(sub);
            if (!done.isCompleted) done.complete();
          },
          onError: (Object e) {
            subs.remove(sub);
            if (!done.isCompleted) done.completeError(e);
          },
          cancelOnError: true,
        );
        subs.add(sub);
        // A cancelled subscription never calls onDone.
        await Future.any([done.future, stopped.future]);
      }
    }

    final share = (total + n - 1) ~/ n;
    try {
      // The first failure stops the other workers at once.
      await Future.wait([
        for (var i = 0; i < n; i++) worker(share),
      ], eagerError: true);
    } on SpeedTestException catch (e) {
      halt();
      throw SpeedTestException(e.message, bytes: counted);
    } on Object catch (e) {
      if (!stop) {
        halt();
        throw SpeedTestException(
          'Échec de la connexion au serveur de test : '
          '${e.runtimeType}',
          bytes: counted,
        );
      }
    } finally {
      timer.cancel();
      sw.stop();
      client.close(force: true);
    }
    return HttpTransfer(
      bytes: counted,
      elapsed: samples.isEmpty ? sw.elapsed : samples.last.elapsed,
      samples: samples,
      stoppedByTime: byTime,
      cancelled: cancel?.isCancelled ?? false,
    );
  }
}
