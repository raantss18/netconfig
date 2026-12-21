@Tags(['skip_very_good_optimization'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/net/speed_tools.dart';

/// A test server on the loopback address; [handler] answers everything.
Future<HttpServer> _serve(Future<void> Function(HttpRequest r) handler) async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((r) => unawaited(handler(r)));
  addTearDown(() => s.close(force: true));
  return s;
}

Uri _base(HttpServer s) => Uri.parse('http://127.0.0.1:${s.port}/t/x/');

IoSpeedEngine _engine() => IoSpeedEngine(
  baseCheck: (b) => b.startsWith('http://127.0.0.1:') && b.endsWith('/'),
);

Future<void> _sendZeros(HttpRequest r, int n, {Duration? pause}) async {
  final res = r.response..contentLength = n;
  final buf = Uint8List(64 * 1024);
  var left = n;
  while (left > 0) {
    final len = left < buf.length ? left : buf.length;
    res.add(Uint8List.sublistView(buf, 0, len));
    left -= len;
    await res.flush();
    if (pause != null) await Future<void>.delayed(pause);
  }
  await res.close();
}

void main() {
  test('httpLatency: one warm-up request, then count, UA netconfig', () async {
    final seen = <String>[];
    final s = await _serve((r) async {
      seen.add('${r.uri.path}?${r.uri.query} ${r.headers.value('user-agent')}');
      r.response.contentLength = 0;
      await r.response.close();
    });
    final t = await _engine().httpLatency(_base(s), count: 3);
    expect(t, hasLength(3));
    expect(t.every((x) => x != null && x >= 0), isTrue);
    expect(seen, hasLength(4));
    expect(seen.toSet(), {'/t/x/__down?bytes=0 netconfig'});
  });

  test('httpLatency refuses an invalid base without any request', () async {
    var hits = 0;
    final s = await _serve((r) async {
      hits++;
      await r.response.close();
    });
    await expectLater(
      IoSpeedEngine().httpLatency(_base(s)),
      throwsA(isA<SpeedTestException>()),
    );
    expect(hits, 0);
  });

  test('the transfers send User-Agent netconfig', () async {
    String? ua;
    final s = await _serve((r) async {
      ua = r.headers.value('user-agent');
      await _sendZeros(r, int.parse(r.uri.queryParameters['bytes']!));
    });
    await _engine().download(_base(s), bytes: 1000, streams: 1);
    expect(ua, 'netconfig');
  });

  test('downloads 5e6 bytes over 2 streams', () async {
    final asked = <int>[];
    final s = await _serve((r) async {
      expect(r.uri.path, '/t/x/__down');
      expect(r.headers.value('accept-encoding'), 'identity');
      final n = int.parse(r.uri.queryParameters['bytes']!);
      asked.add(n);
      await _sendZeros(r, n);
    });
    final t = await _engine().download(_base(s), bytes: 5000000, streams: 2);
    expect(t.bytes, 5000000);
    expect(asked, [2500000, 2500000]);
    expect(t.kbps, greaterThan(0));
    expect(t.stoppedByTime, isFalse);
  });

  test('stops on the duration', () async {
    final s = await _serve(
      (r) => _sendZeros(
        r,
        int.parse(r.uri.queryParameters['bytes']!),
        pause: const Duration(milliseconds: 20),
      ),
    );
    final sw = Stopwatch()..start();
    final t = await _engine().download(
      _base(s),
      bytes: 40000000,
      streams: 1,
      maxDuration: const Duration(milliseconds: 400),
    );
    expect(t.stoppedByTime, isTrue);
    expect(t.bytes, lessThan(40000000));
    expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('can be cancelled', () async {
    final s = await _serve(
      (r) => _sendZeros(
        r,
        int.parse(r.uri.queryParameters['bytes']!),
        pause: const Duration(milliseconds: 20),
      ),
    );
    final cancel = SpeedCancel();
    Timer(const Duration(milliseconds: 200), cancel.cancel);
    final t = await _engine().download(
      _base(s),
      bytes: 40000000,
      streams: 2,
      maxDuration: const Duration(seconds: 20),
      cancel: cancel,
    );
    expect(t.cancelled, isTrue);
    expect(t.bytes, lessThan(40000000));
  });

  test('a gzip answer is counted as the bytes sent', () async {
    final payload = gzip.encode(Uint8List(300000));
    final s = await _serve((r) async {
      r.response.headers.set('content-encoding', 'gzip');
      r.response.contentLength = payload.length;
      r.response.add(payload);
      await r.response.close();
    });
    final t = await _engine().download(_base(s), bytes: 300000, streams: 1);
    expect(t.bytes, payload.length);
  });

  test('429 gives a clear message', () async {
    final s = await _serve((r) async {
      r.response.statusCode = 429;
      await r.response.close();
    });
    await expectLater(
      _engine().download(_base(s), bytes: 1000, streams: 1),
      throwsA(
        isA<SpeedTestException>().having(
          (e) => e.message,
          'message',
          contains('limite le nombre de tests'),
        ),
      ),
    );
  });

  test('a 302 is not followed', () async {
    var calls = 0;
    final s = await _serve((r) async {
      calls++;
      r.response
        ..statusCode = 302
        ..headers.set('location', 'http://127.0.0.1:1/');
      await r.response.close();
    });
    await expectLater(
      _engine().download(_base(s), bytes: 1000, streams: 1),
      throwsA(
        isA<SpeedTestException>().having(
          (e) => e.message,
          'message',
          contains('redirection non suivie'),
        ),
      ),
    );
    expect(calls, 1);
  });

  test('uploads in chunks of 8 MB at most', () async {
    final sizes = <int>[];
    final s = await _serve((r) async {
      expect(r.uri.path, '/t/x/__up');
      var n = 0;
      await r.forEach((b) => n += b.length);
      sizes.add(n);
      r.response.write('{"bytes":$n}');
      await r.response.close();
    });
    final t = await _engine().upload(_base(s), bytes: 10000000, streams: 1);
    expect(t.bytes, 10000000);
    expect(sizes, [chunkBytes, 2000000]);
  });

  test('an invalid base is refused before any connection', () async {
    await expectLater(
      IoSpeedEngine().download(Uri.parse('http://8.8.8.8/'), bytes: 10),
      throwsA(isA<SpeedTestException>()),
    );
  });

  test('ping and iperf3 arguments are lists of validated values', () {
    expect(IoSpeedEngine.pingArgs('192.168.1.1', 20, '0.2'), [
      '-n',
      '-c',
      '20',
      '-i',
      '0.2',
      '-W',
      '1',
      '192.168.1.1',
    ]);
    expect(
      IoSpeedEngine.iperfArgs(
        '192.168.1.2',
        5201,
        seconds: 10,
        streams: 4,
        reverse: true,
      ),
      ['-c', '192.168.1.2', '-p', '5201', '-t', '10', '-P', '4', '-J', '-R'],
    );
    expect(isValidSpeedHost('192.168.1.2'), isTrue);
    expect(isValidSpeedHost('-c'), isFalse);
    expect(isValidSpeedHost('exemple.mg'), isFalse);
    expect(isValidSpeedHost('192.168.1.256'), isFalse);
  });

  test('iperf3 on the loopback address', tags: 'iperf3', () async {
    final engine = IoSpeedEngine();
    if (!await engine.hasIperf3()) {
      markTestSkipped('iperf3 absent');
      return;
    }
    final server = await Process.start('iperf3', [
      '-s',
      '-p',
      '5299',
      '-B',
      '127.0.0.1',
    ]);
    addTearDown(server.kill);
    unawaited(server.stdout.drain<void>());
    unawaited(server.stderr.drain<void>());
    // No probe before: a connection that sends nothing would hold the
    // server. Retry while it starts.
    var r = const IperfResult(error: 'pas lancé');
    for (var i = 0; i < 20 && r.error != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      r = await engine.iperf('127.0.0.1', 5299, seconds: 1);
    }
    expect(r.error, isNull);
    expect(r.receivedKbps, greaterThan(0));
  }, timeout: const Timeout(Duration(seconds: 30)));
}
