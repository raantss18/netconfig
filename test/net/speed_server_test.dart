@Tags(['skip_very_good_optimization'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/net/net_tools.dart';
import 'package:netconfig/net/speed_server.dart';

final _loop = Cidr.tryParse('127.0.0.0/8')!;

class _Res {
  _Res(this.status, this.headers, this.body);
  final int status;
  final HttpHeaders headers;
  final Uint8List body;
  String get text => utf8.decode(body, allowMalformed: true);
}

Future<_Res> _call(
  Uri url, {
  String method = 'GET',
  List<int>? body,
  String? host,
}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, url);
    req.followRedirects = false;
    if (host != null) req.headers.host = host;
    if (body != null) {
      req
        ..contentLength = body.length
        ..add(body);
    }
    final res = await req.close();
    final b = BytesBuilder(copy: false);
    await res.forEach(b.add);
    return _Res(res.statusCode, res.headers, b.takeBytes());
  } finally {
    client.close(force: true);
  }
}

void main() {
  late SpeedPageServer page;

  Future<SpeedPageServer> open({
    List<Cidr>? allowed,
    Duration lifetime = const Duration(minutes: 1),
    SpeedServerLimits limits = const SpeedServerLimits(),
  }) async {
    page = await SpeedPageServer.start(
      address: InternetAddress.loopbackIPv4,
      allowed: allowed ?? [_loop],
      lifetime: lifetime,
      profile: SpeedProfile.light,
      limits: limits,
    );
    addTearDown(page.stop);
    return page;
  }

  Uri at(String name) => page.url.resolve(name);

  test(
    'the page is served with the exact CSP and same-origin scripts',
    () async {
      await open();
      final r = await _call(page.url);
      expect(r.status, 200);
      expect(r.headers.value('content-security-policy'), speedPageCsp);
      expect(
        speedPageCsp,
        "default-src 'none'; script-src 'self'; style-src 'self'; "
        "connect-src 'self'; img-src 'none'; base-uri 'none'; "
        "form-action 'none'; frame-ancestors 'none'",
      );
      expect(r.headers.value('referrer-policy'), 'no-referrer');
      expect(r.headers.value('cross-origin-resource-policy'), 'same-origin');
      expect(r.headers.value('x-content-type-options'), 'nosniff');
      expect(r.headers.value('cache-control'), 'no-store');
      expect(r.headers.value('access-control-allow-origin'), isNull);
      final scripts = RegExp(
        '<script([^>]*)>(.*?)</script>',
        dotAll: true,
      ).allMatches(r.text).toList();
      expect(scripts, isNotEmpty);
      for (final s in scripts) {
        expect(s[1], contains('src="app.js"'));
        expect(s[2]!.trim(), isEmpty);
      }
      expect(r.text, isNot(contains('style=')));
      expect(r.text, isNot(contains('http')));
      final js = await _call(at('app.js'));
      expect(js.status, 200);
      expect(js.headers.contentType?.mimeType, 'text/javascript');
      expect((await _call(at('app.css'))).status, 200);
      expect((await _call(at('ping'))).status, 200);
    },
  );

  test('a wrong token gives 404', () async {
    await open();
    final bad = page.url.replace(path: '/t/AAAAAAAAAAAAAAAAAAAAAA/');
    expect((await _call(bad)).status, 404);
    expect((await _call(page.url.replace(path: '/'))).status, 404);
    expect(
      (await _call(page.url.replace(path: page.url.path.substring(0, 20))))
          .status,
      404,
    );
  });

  test('a different Host header gives 404', () async {
    await open();
    expect((await _call(page.url, host: 'evil.example')).status, 404);
  });

  test('__down sends exactly the bytes asked, bounds give 400', () async {
    await open();
    final r = await _call(at('__down?bytes=123457'));
    expect(r.status, 200);
    expect(r.body.length, 123457);
    for (final q in ['0', '-1', '50000001', 'abc', '']) {
      expect((await _call(at('__down?bytes=$q'))).status, 400, reason: q);
    }
  });

  test('__up accepts 2 MB and refuses more than the cap with 413', () async {
    await open();
    final r = await _call(at('__up'), method: 'POST', body: Uint8List(2000000));
    expect(r.status, 200);
    expect(jsonDecode(r.text), {'bytes': 2000000});
    await page.stop();
    await open(limits: const SpeedServerLimits(requestBytes: 1000));
    final big = await _call(at('__up'), method: 'POST', body: Uint8List(1001));
    expect(big.status, 413);
    expect((await _call(at('__up'))).status, 405);
  });

  test(
    '/result: a valid result is emitted, invalid or too big gives 400',
    () async {
      await open();
      final got = <SpeedPageResult>[];
      page.results.listen(got.add);
      final ok = await _call(
        at('result'),
        method: 'POST',
        body: utf8.encode(jsonEncode({'down': 5000, 'ping': 3.5, 'ua': 'x'})),
      );
      expect(ok.status, 200);
      final bad = await _call(
        at('result'),
        method: 'POST',
        body: utf8.encode(jsonEncode({'down': -5})),
      );
      expect(bad.status, 400);
      final notJson = await _call(at('result'), method: 'POST', body: [1, 2]);
      expect(notJson.status, 400);
      final big = await _call(
        at('result'),
        method: 'POST',
        body: utf8.encode(jsonEncode({'ua': 'a' * 5000, 'down': 1})),
      );
      expect(big.status, 400);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(got, hasLength(1));
      expect(got.single.clientIp, '127.0.0.1');
      expect(got.single.result.downKbps, 5000);
    },
  );

  test('results: 3 per minute per client', () async {
    await open();
    final body = utf8.encode(jsonEncode({'down': 1}));
    final codes = [
      for (var i = 0; i < 4; i++)
        (await _call(at('result'), method: 'POST', body: body)).status,
    ];
    expect(codes, [200, 200, 200, 429]);
  });

  test('results: 20 per session', () async {
    await open(limits: const SpeedServerLimits(resultsPerMinute: 100));
    final body = utf8.encode(jsonEncode({'down': 1}));
    final codes = [
      for (var i = 0; i < 21; i++)
        (await _call(at('result'), method: 'POST', body: body)).status,
    ];
    expect(codes.where((c) => c == 200), hasLength(20));
    expect(codes.last, 429);
  });

  group('allowed clients', () {
    test('a client of a second listed range is accepted', () async {
      await open(allowed: [Cidr.tryParse('192.168.50.0/24')!, _loop]);
      expect((await _call(page.url)).status, 200);
    });
    test('a client outside the listed ranges gets 403', () async {
      await open(allowed: [Cidr.tryParse('10.0.0.0/8')!]);
      expect((await _call(page.url)).status, 403);
    });
    test('a public range of the subnets is never added', () {
      final bound = LocalNet(
        'wlan0',
        '192.168.1.36',
        Cidr.tryParse('192.168.1.0/24')!,
      );
      final ranges = allowedRanges(bound, [
        Subnet(id: 'a', name: 'Famille', cidr: '192.168.20.0/24'),
        Subnet(id: 'b', name: 'Public', cidr: '41.188.0.0/16'),
        Subnet(id: 'c', name: 'Trop large', cidr: '10.0.0.0/7'),
        Subnet(id: 'd', name: 'CGNAT', cidr: '100.64.0.0/10'),
        Subnet(id: 'e', name: 'Doublon', cidr: '192.168.1.0/24'),
      ]);
      expect(ranges.map((c) => '$c'), ['192.168.1.0/24', '192.168.20.0/24']);
      expect(isAllowedClient('192.168.20.31', ranges), isTrue);
      expect(isAllowedClient('41.188.1.1', ranges), isFalse);
    });
    test('interfaces of containers and VMs are not offered', () {
      LocalNet n(String iface, String ip) =>
          LocalNet(iface, ip, Cidr.tryParse('$ip/24')!);
      final c = speedPageCandidates([
        n('wlan0', '192.168.1.36'),
        n('docker0', '172.17.0.1'),
        n('br-09f0af447025', '172.18.0.1'),
        n('virbr0', '192.168.122.1'),
        n('veth12', '10.1.0.1'),
        n('tailscale0', '100.81.100.67'),
      ]);
      expect(c.map((x) => x.iface), ['wlan0']);
    });
  });

  test('token: 128 bits, compared in constant time', () {
    final a = newPageToken();
    expect(a, hasLength(22));
    expect(base64Url.decode('$a=='), hasLength(16));
    expect(newPageToken(), isNot(a));
    expect(constantTimeEquals(a, a), isTrue);
    expect(constantTimeEquals(a, '${a}x'), isFalse);
    expect(constantTimeEquals(a, a.substring(1)), isFalse);
    expect(constantTimeEquals('', ''), isTrue);
  });

  test('an idle connection is closed', () async {
    await open(
      limits: const SpeedServerLimits(idle: Duration(milliseconds: 200)),
    );
    final s = await Socket.connect(InternetAddress.loopbackIPv4, page.port);
    final closed = Completer<void>();
    s.listen((_) {}, onDone: closed.complete, onError: (_) {});
    await closed.future.timeout(const Duration(seconds: 5));
    s.destroy();
  });

  test('the page closes itself at expiry', () async {
    await open(lifetime: const Duration(milliseconds: 300));
    expect(page.isOpen, isTrue);
    await page.done.timeout(const Duration(seconds: 5));
    expect(page.isOpen, isFalse);
    await expectLater(_call(page.url), throwsA(isA<SocketException>()));
  });

  test('stop() is idempotent', () async {
    await open();
    await page.stop();
    await page.stop();
    expect(page.isOpen, isFalse);
  });

  test('requests beyond the session volume get 429', () async {
    await open(limits: const SpeedServerLimits(sessionBytes: 1000));
    expect((await _call(at('__down?bytes=800'))).status, 200);
    expect((await _call(at('__down?bytes=800'))).status, 429);
  });

  /// Opens a raw connection that sends the headers of a POST of 1000
  /// bytes and no body, so the request stays in progress.
  Future<(Socket, Future<void>)> stalledUpload(String name) async {
    final u = at(name);
    final socket = await Socket.connect(u.host, u.port);
    socket.write(
      'POST ${u.path} HTTP/1.1\r\n'
      'Host: ${u.host}:${u.port}\r\n'
      'Content-Length: 1000\r\n\r\n',
    );
    await socket.flush();
    // Completes when the server closes the connection.
    final closed = socket
        .drain<void>()
        .catchError((Object _) {})
        .whenComplete(socket.destroy);
    return (socket, closed);
  }

  for (final name in ['__up', 'result']) {
    test('a stalled $name body is cut at the per-request deadline', () async {
      await open(
        limits: const SpeedServerLimits(
          perRequest: Duration(milliseconds: 300),
          perIp: 1,
        ),
      );
      final (_, closed) = await stalledUpload(name);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // Still in progress: the slot of this client is taken.
      expect((await _call(at('ping'))).status, 429);
      final t = Stopwatch()..start();
      await closed.timeout(const Duration(seconds: 3));
      expect(t.elapsed, lessThan(const Duration(seconds: 1)));
      // The connection is gone, the slot is free again (the counters are
      // released just after).
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      expect((await _call(at('ping'))).status, 200);
    });
  }

  test('a client that stops reading __down is cut at the deadline', () async {
    await open(
      limits: const SpeedServerLimits(
        perRequest: Duration(milliseconds: 300),
        perIp: 1,
      ),
    );
    final u = at('__down?bytes=$maxRequestBytes');
    final socket = await Socket.connect(u.host, u.port);
    socket.write(
      'GET ${u.path}?${u.query} HTTP/1.1\r\n'
      'Host: ${u.host}:${u.port}\r\n\r\n',
    );
    await socket.flush();
    // Reads nothing, then waits for the server to close.
    var got = 0;
    final sub = socket.listen((b) => got += b.length)..pause();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await _call(at('ping'))).status, 429);
    // Past the deadline while still not reading: the server cuts the
    // answer, so reading now ends early instead of getting all the bytes.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final closed = Completer<void>();
    sub
      ..onDone(closed.complete)
      ..onError((Object _) {
        if (!closed.isCompleted) closed.complete();
      })
      ..resume();
    await closed.future.timeout(const Duration(seconds: 5));
    expect(got, lessThan(maxRequestBytes));
    await sub.cancel();
    socket.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 1300));
    expect((await _call(at('ping'))).status, 200);
  });

  test('beyond 1 request per client, or 1 in all, gets 429', () async {
    await open(limits: const SpeedServerLimits(perIp: 1));
    var (s, _) = await stalledUpload('__up');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final r = await _call(at('ping'));
    expect(r.status, 429);
    expect(r.text, 'Trop de requêtes');
    s.destroy();
    await page.stop();

    await open(limits: const SpeedServerLimits(total: 1));
    (s, _) = await stalledUpload('__up');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await _call(at('ping'))).status, 429);
    s.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await _call(at('ping'))).status, 200);
  });

  test(
    'a body that trickles in is cut at the deadline (408 or closed)',
    () async {
      await open(
        limits: const SpeedServerLimits(
          perRequest: Duration(milliseconds: 300),
        ),
      );
      final u = at('__up');
      final socket = await Socket.connect(u.host, u.port);
      final got = BytesBuilder();
      var closed = false;
      final done = socket
          .forEach(got.add)
          .catchError((Object _) {})
          .whenComplete(() => closed = true);
      socket.write(
        'POST ${u.path} HTTP/1.1\r\n'
        'Host: ${u.host}:${u.port}\r\n'
        'Content-Length: 100000\r\n\r\n',
      );
      final t = Stopwatch()..start();
      // 10 bytes every 50 ms: never idle, never finished.
      while (!closed && t.elapsed < const Duration(seconds: 3)) {
        try {
          socket.add(List.filled(10, 1));
          await socket.flush();
        } on Object {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await done.timeout(const Duration(seconds: 3));
      expect(t.elapsed, lessThan(const Duration(seconds: 1)));
      socket.destroy();
      final text = utf8.decode(got.takeBytes(), allowMalformed: true);
      expect(text.isEmpty || text.startsWith('HTTP/1.1 408'), isTrue);
    },
  );
}
