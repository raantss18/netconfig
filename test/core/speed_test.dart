import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/net/speed_server.dart';
import 'package:netconfig/ui/common.dart';

String _fixture(String name) =>
    File('test/fixtures/speed/$name').readAsStringSync();

void main() {
  group('computeLinkStats', () {
    test('four answers', () {
      final s = computeLinkStats([10, 12, 11, 13]);
      expect(s.sent, 4);
      expect(s.received, 4);
      expect(s.lossPct, 0);
      expect(s.minMs, 10);
      expect(s.maxMs, 13);
      expect(s.avgMs, 11.5);
      expect(s.jitterMs, closeTo(5 / 3, 1e-9));
    });
    test('one lost out of four', () {
      final s = computeLinkStats([10, null, 12, 14]);
      expect(s.received, 3);
      expect(s.lossPct, 25);
      expect(s.avgMs, 12);
      expect(s.jitterMs, 2);
    });
    test('all lost', () {
      final s = computeLinkStats([null, null]);
      expect(s.lossPct, 100);
      expect(s.avgMs, isNull);
      expect(s.jitterMs, isNull);
    });
    test('nothing sent', () {
      final s = computeLinkStats([]);
      expect(s.sent, 0);
      expect(s.lossPct, isNull);
    });
    test('a single value has no jitter', () {
      final s = computeLinkStats([7]);
      expect(s.avgMs, 7);
      expect(s.jitterMs, isNull);
    });
  });

  group('parsePingSamples (iputils, captured on this machine)', () {
    test('no loss', () {
      final s = parsePingSamples(_fixture('ping_iputils.txt'));
      expect(s, hasLength(5));
      expect(s.every((x) => x != null), isTrue);
      expect(s.first, 0.034);
    });
    test('one packet lost keeps its place', () {
      final s = parsePingSamples(_fixture('ping_iputils_loss.txt'));
      expect(s, hasLength(10));
      expect(s.whereType<double>(), hasLength(9));
      expect(computeLinkStats(s).lossPct, 10);
    });
    test('everything lost', () {
      final s = parsePingSamples(_fixture('ping_iputils_total_loss.txt'));
      expect(s, [null, null, null, null]);
    });
    test('busybox seq= from 0 (not verified on a real sample)', () {
      const out =
          '64 bytes from 10.0.0.1: seq=0 ttl=64 time=1.500 ms\n'
          '64 bytes from 10.0.0.1: seq=2 ttl=64 time=2.000 ms\n'
          '3 packets transmitted, 2 packets received, 33% packet loss\n';
      expect(parsePingSamples(out), [1.5, null, 2.0]);
    });
    test('duplicates are ignored', () {
      const out =
          '64 bytes from 10.0.0.1: icmp_seq=1 ttl=64 time=1.0 ms\n'
          '64 bytes from 10.0.0.1: icmp_seq=1 ttl=64 time=9.0 ms (DUP!)\n'
          '1 packets transmitted, 1 received, 0% packet loss\n';
      expect(parsePingSamples(out), [1.0]);
    });
  });

  group('rates', () {
    test('rateKbps', () {
      expect(rateKbps(1250000, const Duration(seconds: 1)), 10000);
      expect(rateKbps(1000, Duration.zero), isNull);
    });
    test('rateFromSamples leaves out the slow start', () {
      final samples = [
        const RateSample(Duration(milliseconds: 100), 1000),
        const RateSample(Duration(milliseconds: 500), 101000),
        const RateSample(Duration(milliseconds: 1500), 351000),
      ];
      // 250000 bytes in 1 s after the first 20 %.
      expect(rateFromSamples(samples), 2000);
      expect(rateFromSamples([]), isNull);
      expect(
        rateFromSamples([const RateSample(Duration(seconds: 1), 125000)]),
        1000,
      );
    });
  });

  group('parseIperf3Json (captured on this machine)', () {
    test('tcp, 2 streams', () {
      final r = parseIperf3Json(_fixture('iperf3_tcp.json'));
      expect(r.error, isNull);
      expect(r.reverse, isFalse);
      expect(r.streams, 2);
      expect(r.receivedKbps, greaterThan(1000));
      expect(r.retransmits, 0);
    });
    test('tcp -R', () {
      final r = parseIperf3Json(_fixture('iperf3_tcp_reverse.json'));
      expect(r.reverse, isTrue);
      expect(r.receivedKbps, greaterThan(1000));
    });
    test('udp', () {
      final r = parseIperf3Json(_fixture('iperf3_udp.json'));
      expect(r.udp, isTrue);
      expect(r.jitterMs, isNotNull);
      expect(r.lossPct, 0);
      expect(r.receivedKbps, closeTo(9776, 2));
    });
    test('error', () {
      final r = parseIperf3Json(_fixture('iperf3_error.json'));
      expect(r.error, startsWith('iperf3 : unable to connect'));
    });
    test('truncated JSON', () {
      final text = _fixture('iperf3_tcp.json');
      final r = parseIperf3Json(text.substring(0, text.length ~/ 2));
      expect(r.error, 'Sortie d’iperf3 illisible.');
    });
  });

  group('isValidSpeedBase', () {
    test('https to a host name', () {
      expect(isValidSpeedBase('https://speed.example.org/test/'), isTrue);
    });
    test('http to an RFC 1918 address', () {
      expect(isValidSpeedBase('http://192.168.1.10:8080/'), isTrue);
      expect(isValidSpeedBase('http://10.1.2.3/a/b/'), isTrue);
      expect(isValidSpeedBase('http://172.20.0.5/'), isTrue);
    });
    test('the URL of a page server with a random token', () {
      final token = newPageToken();
      expect(isValidSpeedBase('http://192.168.20.5:41234/t/$token/'), isTrue);
    });
    test('http to a public address or a name is refused', () {
      expect(isValidSpeedBase('http://8.8.8.8/'), isFalse);
      expect(isValidSpeedBase('http://speed.example.org/'), isFalse);
    });
    test('http to CGNAT 100.64/10 is refused', () {
      expect(isValidSpeedBase('http://100.64.1.2/'), isFalse);
    });
    test('http to link-local 169.254/16 is refused', () {
      expect(isValidSpeedBase('http://169.254.10.1/'), isFalse);
    });
    test('other schemes are refused', () {
      expect(isValidSpeedBase('ftp://192.168.1.1/'), isFalse);
      expect(isValidSpeedBase('file:///etc/'), isFalse);
    });
    test('credentials are refused', () {
      expect(isValidSpeedBase('https://user:pw@example.org/'), isFalse);
    });
    test('query and fragment are refused', () {
      expect(isValidSpeedBase('https://example.org/?a=1'), isFalse);
      expect(isValidSpeedBase('https://example.org/#x'), isFalse);
    });
    test('path must end with a slash', () {
      expect(isValidSpeedBase('https://example.org/test'), isFalse);
      expect(isValidSpeedBase('https://example.org'), isFalse);
    });
    test('path characters are limited, no dot segments', () {
      expect(isValidSpeedBase('https://example.org/a b/'), isFalse);
      expect(isValidSpeedBase(r'https://example.org/a\b/'), isFalse);
      expect(isValidSpeedBase('https://example.org/a%2F/'), isFalse);
      expect(isValidSpeedBase('https://example.org/a/../'), isFalse);
      expect(isValidSpeedBase('https://example.org/./'), isFalse);
    });
    test('200 characters at most', () {
      final long = 'https://example.org/${'a' * 180}/';
      expect(long.length, greaterThan(200));
      expect(isValidSpeedBase(long), isFalse);
      expect(isValidSpeedBase(''), isFalse);
    });
  });

  test('isPrivateIpv4', () {
    for (final ip in [
      '10.0.0.1',
      '172.16.0.1',
      '172.31.255.254',
      '192.168.1.1',
    ]) {
      expect(isPrivateIpv4(ip), isTrue, reason: ip);
    }
    for (final ip in [
      '172.32.0.1',
      '100.64.0.1',
      '169.254.1.1',
      '127.0.0.1',
      '8.8.8.8',
      '192.168.1',
      '192.168.1.1 ',
      '-1.0.0.0',
    ]) {
      expect(isPrivateIpv4(ip), isFalse, reason: ip);
    }
  });

  test('isValidIperfPort', () {
    expect(isValidIperfPort(5201), isTrue);
    expect(isValidIperfPort(1024), isTrue);
    expect(isValidIperfPort(65535), isTrue);
    expect(isValidIperfPort(80), isFalse);
    expect(isValidIperfPort(1023), isFalse);
    expect(isValidIperfPort(65536), isFalse);
  });

  test('clampTestBytes', () {
    expect(clampTestBytes(0), 1);
    expect(clampTestBytes(-5), 1);
    expect(clampTestBytes(1000), 1000);
    expect(clampTestBytes(maxRequestBytes + 1), maxRequestBytes);
  });

  group('Measurement.tryFromJson', () {
    test('round trip', () {
      final m = Measurement(
        id: 'b0000001',
        at: DateTime.utc(2026, 12, 1, 10),
        kind: MeasureKind.lan,
        target: 'srv:5201',
        deviceId: 'srv',
        subnetId: 'bureau',
        downKbps: 900000,
        upKbps: 800000,
        details: {'Outil': 'iperf3'},
      );
      final back = Measurement.tryFromJson(m.toJson())!;
      expect(back.kind, MeasureKind.lan);
      expect(back.downKbps, 900000);
      expect(back.details, {'Outil': 'iperf3'});
      expect(back.at, m.at);
    });
    test('unknown kind becomes local', () {
      final m = Measurement.tryFromJson({
        'id': 'x1',
        'at': '2026-12-01T10:00:00Z',
        'kind': 'futur',
      });
      expect(m!.kind, MeasureKind.local);
    });
    test('unreadable date gives null', () {
      expect(Measurement.tryFromJson({'id': 'x1', 'at': 'hier'}), isNull);
      expect(Measurement.tryFromJson({'id': 'x1', 'at': 3}), isNull);
      expect(Measurement.tryFromJson('texte'), isNull);
    });
    test('the id must be 1 to 32 of A-Z a-z 0-9 _ -', () {
      final at = DateTime.utc(2026).toIso8601String();
      expect(Measurement.tryFromJson({'id': 'a' * 32, 'at': at}), isNotNull);
      expect(Measurement.tryFromJson({'id': 'a_b-C9', 'at': at}), isNotNull);
      expect(Measurement.tryFromJson({'id': 'a' * 33, 'at': at}), isNull);
      expect(Measurement.tryFromJson({'id': '', 'at': at}), isNull);
      expect(Measurement.tryFromJson({'id': 'a/b', 'at': at}), isNull);
      expect(Measurement.tryFromJson({'id': '../x', 'at': at}), isNull);
      expect(Measurement.tryFromJson({'id': 'é1', 'at': at}), isNull);
      expect(Measurement.tryFromJson({'id': 12, 'at': at}), isNull);
      expect(Measurement.tryFromJson({'at': at}), isNull);
    });
    test('wrong types and out-of-range values are ignored', () {
      final m = Measurement.tryFromJson({
        'id': 'x1',
        'at': '2026-12-01T10:00:00Z',
        'down': 'beaucoup',
        'up': -3,
        'lat': 1e9,
        'loss': 150,
        'details': 'pas une table',
        'device': '../x',
      })!;
      expect(m.downKbps, isNull);
      expect(m.upKbps, isNull);
      expect(m.latencyMs, isNull);
      expect(m.lossPct, isNull);
      expect(m.details, isEmpty);
      expect(m.deviceId, isNull);
    });
  });

  group('SpeedSettings.tryFromJson', () {
    test('valid values are kept', () {
      final s = SpeedSettings.tryFromJson({
        'base': 'http://192.168.1.5:8080/',
        'pingHost': '192.168.1.1',
        'profile': 'full',
        'streams': 2,
        'pageMinutes': 30,
        'iperfPort': 5202,
        'consented': true,
      });
      expect(s.base, 'http://192.168.1.5:8080/');
      expect(s.pingHost, '192.168.1.1');
      expect(s.profile, SpeedProfile.full);
      expect(s.streams, 2);
      expect(s.pageMinutes, 30);
      expect(s.iperfPort, 5202);
      expect(s.consented, isTrue);
    });
    test('an invalid base read back falls back to the default', () {
      final s = SpeedSettings.tryFromJson({
        'base': 'http://8.8.8.8/',
        'pingHost': '-c 1.1.1.1',
        'streams': 99,
        'pageMinutes': 7,
        'iperfPort': 22,
      });
      const d = SpeedSettings();
      expect(s.base, d.base);
      expect(s.pingHost, d.pingHost);
      expect(s.streams, d.streams);
      expect(s.pageMinutes, d.pageMinutes);
      expect(s.iperfPort, d.iperfPort);
      expect(s.consented, isFalse);
    });
    test('not a map gives the defaults', () {
      expect(SpeedSettings.tryFromJson('x').profile, SpeedProfile.standard);
    });
    test('empty base and ping host mean Cloudflare and 1.1.1.1', () {
      const d = SpeedSettings();
      expect(d.effectiveBase, 'https://speed.cloudflare.com/');
      expect(d.serverHost, 'speed.cloudflare.com');
      expect(d.effectivePingHost, '1.1.1.1');
      expect(d.consented, isFalse);
      final custom = SpeedSettings.tryFromJson({
        'base': 'https://speed.example.org/t/',
        'pingHost': '9.9.9.9',
      });
      expect(custom.serverHost, 'speed.example.org');
      expect(custom.effectivePingHost, '9.9.9.9');
    });
    test('a 0.1.1 section (no consent, private ping host) still loads', () {
      final s = SpeedSettings.tryFromJson({
        'base': '',
        'pingHost': '',
        'profile': 'standard',
        'streams': 4,
        'pageMinutes': 10,
        'iperfPort': 5201,
        'consented': false,
      });
      expect(s.consented, isFalse);
      expect(s.effectiveBase, defaultSpeedBase);
      expect(
        SpeedSettings.tryFromJson({'pingHost': '192.168.1.1'}).pingHost,
        '192.168.1.1',
      );
    });
    test('consent is true only for the boolean true', () {
      expect(SpeedSettings.tryFromJson({'consented': 'true'}).consented, false);
      expect(SpeedSettings.tryFromJson({'consented': 1}).consented, false);
    });
    test('copyWith keeps or replaces base, ping host and consent', () {
      const s = SpeedSettings(consented: true, pingHost: '9.9.9.9');
      expect(s.copyWith(streams: 2).consented, isTrue);
      expect(s.copyWith(consented: false).consented, isFalse);
      expect(s.copyWith(base: '').base, '');
      expect(s.copyWith().pingHost, '9.9.9.9');
      expect(SpeedSettings.tryFromJson(s.toJson()).toJson(), s.toJson());
    });
    test('internetBytesEstimate is twice the profile volume and a margin', () {
      expect(
        const SpeedSettings(profile: SpeedProfile.light).internetBytesEstimate,
        20100000,
      );
    });
  });

  group('isValidPingHost', () {
    test('public and private dotted IPv4 addresses', () {
      expect(isValidPingHost('1.1.1.1'), isTrue);
      expect(isValidPingHost('9.9.9.9'), isTrue);
      expect(isValidPingHost('192.168.1.1'), isTrue);
      expect(isValidPingHost('223.255.255.254'), isTrue);
    });
    test('names, options and malformed text', () {
      expect(isValidPingHost('one.one.one.one'), isFalse);
      expect(isValidPingHost('-c'), isFalse);
      expect(isValidPingHost('1.1.1.1 '), isFalse);
      expect(isValidPingHost('1.1.1'), isFalse);
      expect(isValidPingHost(''), isFalse);
      expect(isValidPingHost('1.1.1.1;id'), isFalse);
    });
    test('out of range or leading zeros', () {
      expect(isValidPingHost('1.1.1.256'), isFalse);
      expect(isValidPingHost('01.1.1.1'), isFalse);
    });
    test('this host, loopback, link-local, multicast and broadcast', () {
      expect(isValidPingHost('0.0.0.0'), isFalse);
      expect(isValidPingHost('127.0.0.1'), isFalse);
      expect(isValidPingHost('169.254.1.1'), isFalse);
      expect(isValidPingHost('224.0.0.1'), isFalse);
      expect(isValidPingHost('255.255.255.255'), isFalse);
    });
  });

  group('bufferbloatOf', () {
    test('thresholds at 30 and 100 ms of rise', () {
      expect(bufferbloatOf(10, 39.9), Bufferbloat.low);
      expect(bufferbloatOf(10, 40), Bufferbloat.moderate);
      expect(bufferbloatOf(10, 109.9), Bufferbloat.moderate);
      expect(bufferbloatOf(10, 110), Bufferbloat.high);
      expect(bufferbloatOf(20, 15), Bufferbloat.low);
    });
    test('null when a value is missing', () {
      expect(bufferbloatOf(null, 10), isNull);
      expect(bufferbloatOf(10, null), isNull);
    });
  });

  group('Measurement of a test towards Internet', () {
    test('server, bytes and latency under load round-trip', () {
      final m = Measurement(
        id: 'n1',
        at: DateTime.utc(2026, 12, 1),
        kind: MeasureKind.local,
        server: 'speed.cloudflare.com',
        bytesUsed: 8000000,
        loadedLatencyMs: 95.5,
      );
      final back = Measurement.tryFromJson(m.toJson())!;
      expect(back.server, 'speed.cloudflare.com');
      expect(back.bytesUsed, 8000000);
      expect(back.loadedLatencyMs, 95.5);
    });
    test('invalid values are dropped, the entry is kept', () {
      final m = Measurement.tryFromJson({
        'id': 'n2',
        'at': '2026-12-01T00:00:00Z',
        'server': '-x evil host',
        'bytes': -5,
        'latLoad': 1e9,
      })!;
      expect(m.server, isNull);
      expect(m.bytesUsed, isNull);
      expect(m.loadedLatencyMs, isNull);
      expect(
        Measurement.tryFromJson({
          'id': 'n3',
          'at': '2026-12-01T00:00:00Z',
          'bytes': 20000000000,
          'server': 3,
        })!.bytesUsed,
        isNull,
      );
    });
    test('an old entry without the new keys has none of them', () {
      final m = Measurement.tryFromJson({
        'id': 'n4',
        'at': '2026-12-01T00:00:00Z',
        'kind': 'local',
        'lat': 3.0,
      })!;
      expect(m.server, isNull);
      expect(m.bytesUsed, isNull);
      expect(m.toJson().containsKey('server'), isFalse);
    });
  });

  group('parseBrowserResult', () {
    test('valid', () {
      final r = parseBrowserResult({
        'down': 38200,
        'up': 12000.4,
        'ping': 9.8,
        'jitter': 3,
        'loss': 0,
        'ua': 'Mozilla/5.0 \u202Etest\u0007',
      })!;
      expect(r.downKbps, 38200);
      expect(r.upKbps, 12000);
      expect(r.userAgent, isNot(contains('\u202E')));
      expect(r.userAgent, isNot(contains('\u0007')));
    });
    test('out of bounds, wrong type, unknown key or empty is refused', () {
      expect(parseBrowserResult({'down': -1}), isNull);
      expect(parseBrowserResult({'down': maxKbps + 1}), isNull);
      expect(parseBrowserResult({'ping': 'vite'}), isNull);
      expect(parseBrowserResult({'loss': 101, 'down': 5}), isNull);
      expect(parseBrowserResult({'down': 5, 'cmd': 'x'}), isNull);
      expect(parseBrowserResult({'ua': 'x'}), isNull);
      expect(parseBrowserResult([1]), isNull);
    });
    test('ua: a string of at most 400 characters', () {
      expect(parseBrowserResult({'down': 1, 'ua': 'a' * 400}), isNotNull);
      expect(parseBrowserResult({'down': 1, 'ua': 'a' * 401}), isNull);
      expect(parseBrowserResult({'down': 1, 'ua': 7}), isNull);
      expect(parseBrowserResult({'down': 1, 'ua': null})!.userAgent, '');
    });
  });

  test('capMeasurements keeps 500 in all and 100 browser ones', () {
    final base = DateTime.utc(2026);
    final list = [
      for (var i = 0; i < 1200; i++)
        Measurement(
          id: 'm$i',
          at: base.add(Duration(minutes: i)),
          kind: i.isEven ? MeasureKind.browser : MeasureKind.local,
        ),
    ];
    capMeasurements(list);
    expect(list, hasLength(maxMeasurements));
    expect(
      list.where((m) => m.kind == MeasureKind.browser),
      hasLength(lessThanOrEqualTo(maxBrowserMeasurements)),
    );
    expect(list.last.id, 'm1199');
  });

  test('formatKbps and formatMs', () {
    expect(formatKbps(null), '—');
    expect(formatKbps(850), '850 kbit/s');
    expect(formatKbps(38200), '38,2 Mbit/s');
    expect(formatMs(null), '—');
    expect(formatMs(3.25), '3,3 ms');
  });
}
