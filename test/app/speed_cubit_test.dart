import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/app/speed_cubit.dart';
import 'package:netconfig/app/speed_page_cubit.dart';
import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/demo.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/core/store.dart';
import 'package:netconfig/net/net_tools.dart';
import 'package:netconfig/net/speed_server.dart';
import 'package:netconfig/net/speed_tools.dart';

class _Host implements MeasurementHost {
  _Host(this.state);
  @override
  NetState state;
  final added = <Measurement>[];
  final _ctrl = StreamController<NetState>.broadcast();
  @override
  Stream<NetState> get stream => _ctrl.stream;
  @override
  Future<Measurement> addMeasurement(Measurement m) async {
    added.add(m);
    return m;
  }
}

class _Engine implements SpeedEngine {
  _Engine({this.iperf3 = true, this.portOpen = true});
  final bool iperf3;
  final bool portOpen;
  final calls = <String>[];

  /// Answers of the successive pingSamples calls (the last one repeats).
  List<List<double?>> pings = [
    [1.0, 2.0, null, 3.0],
  ];
  int _ping = 0;
  List<double?> http = [20.0, 22.0];
  SpeedTestException? uploadError;

  /// When set, the matching call waits for it.
  Completer<void>? probeGate;
  Completer<void>? iperfGate;

  /// When set, the download waits for it or for the cancel.
  Completer<void>? downloadGate;

  /// Pings after the first one never answer unless cancelled (a slow
  /// ping under load).
  bool loadedPingHangs = false;

  @override
  Future<List<double?>> pingSamples(
    String host, {
    int count = 20,
    SpeedCancel? cancel,
  }) async {
    calls.add('ping $host');
    if (loadedPingHangs && _ping > 0) {
      await Completer<void>().future;
    }
    return pings[_ping++ < pings.length ? _ping - 1 : pings.length - 1];
  }

  @override
  Future<bool> hasIperf3() async {
    calls.add('has');
    return iperf3;
  }

  @override
  Future<bool> probePort(String host, int port) async {
    calls.add('probe $host:$port');
    await probeGate?.future;
    return portOpen;
  }

  @override
  Future<IperfResult> iperf(
    String host,
    int port, {
    int seconds = 10,
    int streams = 1,
    bool reverse = false,
  }) async {
    calls.add('iperf $host:$port${reverse ? ' -R' : ''}');
    if (!reverse) await iperfGate?.future;
    return IperfResult(reverse: reverse, receivedKbps: reverse ? 900 : 800);
  }

  @override
  Future<HttpTransfer> download(
    Uri base, {
    required int bytes,
    int streams = 4,
    Duration maxDuration = const Duration(seconds: 10),
    SpeedCancel? cancel,
  }) async {
    calls.add('download $base');
    final gate = downloadGate;
    if (gate != null) {
      await Future.any([gate.future, ?cancel?.whenCancelled]);
      if (cancel?.isCancelled ?? false) {
        return const HttpTransfer(
          bytes: 2000000,
          elapsed: Duration(seconds: 1),
          cancelled: true,
        );
      }
    }
    return const HttpTransfer(bytes: 5000000, elapsed: Duration(seconds: 1));
  }

  @override
  Future<HttpTransfer> upload(
    Uri base, {
    required int bytes,
    int streams = 4,
    Duration maxDuration = const Duration(seconds: 10),
    SpeedCancel? cancel,
  }) async {
    calls.add('upload $base');
    if (uploadError != null) throw uploadError!;
    return const HttpTransfer(bytes: 3000000, elapsed: Duration(seconds: 1));
  }

  @override
  Future<List<double?>> httpLatency(
    Uri base, {
    int count = 10,
    SpeedCancel? cancel,
  }) async {
    calls.add('http $base');
    return http;
  }
}

class _FakePage implements SpeedPageHandle {
  _FakePage(this.allowed);
  @override
  final List<Cidr> allowed;
  final _done = Completer<void>();
  final ctrl = StreamController<SpeedPageResult>.broadcast();
  bool stopped = false;
  @override
  Uri get url => Uri.parse('http://192.168.10.21:4000/t/abc/');
  @override
  DateTime get expiresAt => DateTime.now().add(const Duration(minutes: 5));
  @override
  Stream<SpeedPageResult> get results => ctrl.stream;
  @override
  Future<void> get done => _done.future;
  @override
  Future<void> stop() async {
    stopped = true;
    if (!_done.isCompleted) _done.complete();
  }
}

NetState _live({String? busy}) => NetState(
  data: demoData(),
  ready: true,
  gateway: '192.168.10.1',
  busy: busy,
  localNets: [
    LocalNet('eth0', '192.168.10.21', Cidr.tryParse('192.168.10.0/24')!),
  ],
);

void main() {
  group('SpeedTestCubit', () {
    test('runGateway records a measurement', () async {
      final host = _Host(_live());
      final engine = _Engine();
      final c = SpeedTestCubit(host, engine: engine);
      final m = await c.runGateway();
      expect(engine.calls, ['ping 192.168.10.1']);
      expect(host.added, [m]);
      expect(m!.kind, MeasureKind.local);
      expect(m.deviceId, 'gw');
      expect(m.latencyMs, 2);
      expect(m.lossPct, 25);
      expect(c.state.running, isFalse);
      await c.close();
    });

    test('refused in the demo or while busy', () async {
      final engine = _Engine();
      final demo = SpeedTestCubit(
        _Host(NetState(data: NetData(), demo: true, gateway: '10.0.0.1')),
        engine: engine,
      );
      expect(await demo.runGateway(), isNull);
      expect(demo.state.message, SpeedTestCubit.demoRefusal);
      expect(await demo.runIperf('192.168.1.2', 5201), isNull);
      final busy = SpeedTestCubit(_Host(_live(busy: 'Scan')), engine: engine);
      expect(await busy.runGateway(), isNull);
      expect(busy.state.message, contains('Une autre tâche'));
      expect(engine.calls, isEmpty);
      await demo.close();
      await busy.close();
    });

    test('runIperf without iperf3', () async {
      final engine = _Engine(iperf3: false);
      final c = SpeedTestCubit(_Host(_live()), engine: engine);
      expect(await c.runIperf('192.168.10.10', 5201), isNull);
      expect(c.state.message, 'iperf3 n’est pas installé sur cette machine.');
      expect(engine.calls, ['has']);
      await c.close();
    });

    test('port 80 or an invalid address: the engine is not called', () async {
      final engine = _Engine();
      final c = SpeedTestCubit(_Host(_live()), engine: engine);
      expect(await c.runIperf('192.168.10.10', 80), isNull);
      expect(await c.runIperf('-c', 5201), isNull);
      expect(await c.runIperf('exemple.mg', 5201), isNull);
      expect(await c.runIperf('192.168.10.300', 5201), isNull);
      expect(engine.calls, isEmpty);
      await c.close();
    });

    test('runIperf probes the port, then measures both ways', () async {
      final host = _Host(_live());
      final engine = _Engine();
      final c = SpeedTestCubit(host, engine: engine);
      final m = await c.runIperf('192.168.10.10', 5201);
      expect(engine.calls, [
        'has',
        'probe 192.168.10.10:5201',
        'iperf 192.168.10.10:5201',
        'iperf 192.168.10.10:5201 -R',
      ]);
      expect(m!.downKbps, 900);
      expect(m.upKbps, 800);
      expect(m.deviceId, 'srv');
      await c.close();
    });

    for (final gate in ['probe', 'iperf']) {
      test('closing the screen during $gate records the real result', () async {
        final host = _Host(_live());
        final engine = _Engine();
        final pending = Completer<void>();
        if (gate == 'probe') {
          engine.probeGate = pending;
        } else {
          engine.iperfGate = pending;
        }
        final c = SpeedTestCubit(host, engine: engine);
        final run = c.runIperf('192.168.10.10', 5201);
        await Future<void>.delayed(Duration.zero);
        expect(c.state.running, isTrue);
        await c.close();
        pending.complete();
        final m = await run;
        expect(m, isNotNull);
        expect(m!.failed, isFalse);
        expect(m.downKbps, 900);
        expect(m.upKbps, 800);
        expect(host.added, [m]);
        expect(engine.calls.last, 'iperf 192.168.10.10:5201 -R');
      });
    }

    test('a closed port is reported without running iperf3', () async {
      final engine = _Engine(portOpen: false);
      final c = SpeedTestCubit(_Host(_live()), engine: engine);
      expect(await c.runIperf('192.168.10.10', 5201), isNull);
      expect(c.state.message, contains('iperf3 -s'));
      expect(engine.calls.where((x) => x.startsWith('iperf')), isEmpty);
      await c.close();
    });
  });

  group('SpeedTestCubit.runInternet', () {
    _Host consented() {
      final h = _Host(_live());
      h.state.data.speed = const SpeedSettings(consented: true);
      return h;
    }

    test('without consent the engine is never called', () async {
      final host = _Host(_live());
      final engine = _Engine();
      final c = SpeedTestCubit(host, engine: engine);
      expect(await c.runInternet(), isNull);
      expect(c.state.message, SpeedTestCubit.consentRefusal);
      expect(engine.calls, isEmpty);
      expect(host.added, isEmpty);
      await c.close();
    });

    test('refused in the demo even with consent', () async {
      final engine = _Engine();
      final data = NetData()..speed = const SpeedSettings(consented: true);
      final c = SpeedTestCubit(
        _Host(NetState(data: data, demo: true)),
        engine: engine,
      );
      expect(await c.runInternet(), isNull);
      expect(c.state.message, SpeedTestCubit.demoRefusal);
      expect(engine.calls, isEmpty);
      await c.close();
    });

    test('latency → download → upload → done, then recorded', () async {
      final host = consented();
      final engine = _Engine()
        ..pings = [
          [10.0, 12.0],
          [150.0, 170.0],
        ];
      final c = SpeedTestCubit(host, engine: engine);
      final phases = <String>[];
      final sub = c.stream.listen((s) {
        if (s.running && phases.lastOrNull != s.phase) phases.add(s.phase!);
      });
      final m = await c.runInternet();
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(phases, [
        'Latence vers Internet (1.1.1.1)…',
        'Réception depuis speed.cloudflare.com…',
        'Envoi vers speed.cloudflare.com…',
      ]);
      expect(c.state.running, isFalse);
      expect(c.state.last, m);
      expect(engine.calls, [
        'ping 1.1.1.1',
        'ping 1.1.1.1',
        'download https://speed.cloudflare.com/',
        'upload https://speed.cloudflare.com/',
      ]);
      expect(host.added, [m]);
      expect(m!.kind, MeasureKind.local);
      expect(m.server, 'speed.cloudflare.com');
      expect(m.bytesUsed, 5000000 + 3000000);
      expect(m.downKbps, 40000);
      expect(m.upKbps, 24000);
      expect(m.latencyMs, 11);
      expect(m.loadedLatencyMs, 160);
      expect(m.error, isNull);
      expect(m.details['Hausse sous charge'], Bufferbloat.high.label);
      await c.close();
    });

    test('every ping lost: the latency falls back to HTTP', () async {
      final host = consented();
      final engine = _Engine()
        ..pings = [
          [null, null, null],
        ];
      final c = SpeedTestCubit(host, engine: engine);
      final m = await c.runInternet();
      expect(engine.calls, [
        'ping 1.1.1.1',
        'http https://speed.cloudflare.com/',
        'http https://speed.cloudflare.com/',
        'download https://speed.cloudflare.com/',
        'upload https://speed.cloudflare.com/',
      ]);
      expect(m!.latencyMs, 21);
      expect(m.lossPct, isNull);
      expect(m.details['Latence'], 'HTTP (speed.cloudflare.com)');
      expect(m.bytesUsed, greaterThan(8000000));
      await c.close();
    });

    test('an error during the upload keeps a partial measurement', () async {
      final host = consented();
      final engine = _Engine()
        ..uploadError = const SpeedTestException('Coupure.');
      final c = SpeedTestCubit(host, engine: engine);
      final m = await c.runInternet();
      expect(m!.error, 'Coupure.');
      expect(m.downKbps, 40000);
      expect(m.upKbps, isNull);
      expect(m.latencyMs, 2);
      expect(m.bytesUsed, 5000000);
      expect(host.added, [m]);
      expect(c.state.message, 'Coupure.');
      await c.close();
    });

    test('bytes moved before a transfer error count in the volume', () async {
      final host = consented();
      final engine = _Engine()
        ..uploadError = const SpeedTestException('Coupure.', bytes: 1234567);
      final c = SpeedTestCubit(host, engine: engine);
      final m = await c.runInternet();
      expect(m!.bytesUsed, 5000000 + 1234567);
      expect(m.details['Volume'], '6.2 Mo');
      await c.close();
    });

    test('Arrêter during the download ends the test at once', () async {
      final host = consented();
      final engine = _Engine()
        ..downloadGate = Completer<void>()
        ..loadedPingHangs = true;
      final c = SpeedTestCubit(host, engine: engine);
      final run = c.runInternet();
      await Future<void>.delayed(Duration.zero);
      expect(c.state.running, isTrue);
      expect(c.state.phase, 'Réception depuis speed.cloudflare.com…');
      c.cancel();
      final m = await run.timeout(const Duration(seconds: 2));
      expect(m!.error, 'Test arrêté.');
      expect(m.downKbps, 16000);
      expect(m.latencyMs, 2);
      expect(m.loadedLatencyMs, isNull);
      expect(m.bytesUsed, 2000000);
      expect(engine.calls.where((x) => x.startsWith('upload')), isEmpty);
      expect(host.added, [m]);
      expect(c.state.running, isFalse);
      expect(c.state.message, 'Test arrêté.');
      await c.close();
    });

    test('one test per host: a new screen follows it, refuses a second '
        'one and can stop it', () async {
      final host = consented();
      final engine = _Engine()..downloadGate = Completer<void>();
      final first = SpeedTestCubit(host, engine: engine);
      final run = first.runInternet();
      await Future<void>.delayed(Duration.zero);
      // The screen is left, then opened again.
      await first.close();
      final second = SpeedTestCubit(host, engine: engine);
      expect(second.state.running, isTrue);
      expect(second.state.phase, 'Réception depuis speed.cloudflare.com…');
      expect(second.hostRunning, isTrue);
      expect(await second.runInternet(), isNull);
      expect(second.state.message, 'Une autre tâche est en cours.');
      expect(await second.runGateway(), isNull);
      expect(engine.calls.where((x) => x.startsWith('download')), hasLength(1));
      // « Arrêter » on the new screen stops the first test.
      second.cancel();
      final m = await run.timeout(const Duration(seconds: 2));
      expect(m!.error, 'Test arrêté.');
      await Future<void>.delayed(Duration.zero);
      expect(second.state.running, isFalse);
      expect(second.state.last, m);
      expect(second.hostRunning, isFalse);
      // The host is free again.
      engine.downloadGate = null;
      final again = await second.runInternet();
      expect(again!.error, isNull);
      await second.close();
    });

    test('a test on another host does not block this one', () async {
      final engine = _Engine()..downloadGate = Completer<void>();
      final a = SpeedTestCubit(consented(), engine: engine);
      final b = SpeedTestCubit(consented(), engine: _Engine());
      final run = a.runInternet();
      await Future<void>.delayed(Duration.zero);
      expect(b.hostRunning, isFalse);
      expect((await b.runInternet())!.error, isNull);
      a.cancel();
      await run;
      await a.close();
      await b.close();
    });

    test('a custom server and ping host are used as set', () async {
      final host = _Host(_live());
      host.state.data.speed = const SpeedSettings(
        base: 'https://speed.example.org/t/',
        pingHost: '9.9.9.9',
        consented: true,
      );
      final engine = _Engine();
      final c = SpeedTestCubit(host, engine: engine);
      final m = await c.runInternet();
      expect(engine.calls.first, 'ping 9.9.9.9');
      expect(engine.calls, contains('download https://speed.example.org/t/'));
      expect(m!.server, 'speed.example.org');
      await c.close();
    });
  });

  group('NetCubit.addMeasurement', () {
    test('fills the subnet from the local address', () async {
      final net = NetCubit(null)..enterDemo();
      final m = await net.addMeasurement(
        Measurement(id: 'x1', at: DateTime.now(), kind: MeasureKind.local),
      );
      expect(m.subnetId, 'bureau');
      expect(m.details['Adresse locale'], demoLocalIp);
      final b = await net.addMeasurement(
        Measurement(
          id: 'x2',
          at: DateTime.now(),
          kind: MeasureKind.browser,
          sourceIp: '192.168.30.50',
        ),
      );
      expect(b.subnetId, 'invites');
      expect(net.state.measurementsOf().first.id, 'x2');
      await net.deleteMeasurement('x2');
      expect(net.state.measurementsOf().first.id, 'x1');
      await net.clearMeasurements();
      expect(net.state.data.measurements, isEmpty);
      await net.close();
    });

    test('lastFor leaves browser results out by default', () {
      final s = NetState(data: demoData(), demo: true);
      expect(s.lastFor(subnetId: 'famille'), isNull);
      expect(
        s.lastFor(subnetId: 'famille', includeBrowser: true)?.deviceId,
        'tel1',
      );
      expect(s.lastFor(subnetId: 'bureau')?.deviceId, 'srv');
      expect(s.thisMachine?.id, 'pc1');
    });

    test('speed settings are saved validated', () async {
      final dir = Directory.systemTemp.createTempSync('netconfig_sp_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final net = NetCubit(Store(dir));
      await net.saveSpeedSettings(
        const SpeedSettings().copyWith(pageMinutes: 30, iperfPort: 80),
      );
      expect(net.state.data.speed.pageMinutes, 30);
      expect(net.state.data.speed.iperfPort, 5201);
      final back = await Store(dir).load();
      expect(back.speed.pageMinutes, 30);
      await net.close();
    });
  });

  group('SpeedPageCubit', () {
    test('a client of 192.168.20.31 is attached to tel1 / famille', () async {
      final host = _Host(_live());
      final c = SpeedPageCubit(host);
      final m = await c.handleResult(
        SpeedPageResult(
          '192.168.20.31',
          const BrowserResult(downKbps: 30000, userAgent: 'Firefox'),
          DateTime.now(),
        ),
      );
      expect(m!.deviceId, 'tel1');
      expect(m.subnetId, 'famille');
      expect(m.kind, MeasureKind.browser);
      expect(m.details['Source'], 'déclaré par l’appareil');
      expect(m.details['Navigateur'], 'Firefox');
      await c.close();
    });

    test('an unknown address gives no device', () async {
      final host = _Host(_live());
      final c = SpeedPageCubit(host);
      final m = await c.handleResult(
        SpeedPageResult(
          '192.168.10.99',
          const BrowserResult(latencyMs: 4),
          DateTime.now(),
        ),
      );
      expect(m!.deviceId, isNull);
      expect(m.subnetId, 'bureau');
      await c.close();
    });

    test('opens on a candidate, closes when the demo is entered', () async {
      final net = NetCubit(null);
      // Not in the demo, with one LAN address (as after init()).
      _FakePage? page;
      final c = SpeedPageCubit(
        _HostOf(net, _live()),
        starter:
            ({
              required address,
              required allowed,
              required lifetime,
              required profile,
            }) async {
              expect(address.address, '192.168.10.21');
              expect(lifetime, const Duration(minutes: 10));
              return page = _FakePage(allowed);
            },
      );
      final lan = c.candidates().single;
      expect(c.allowedFor(lan).map((x) => '$x'), [
        '192.168.10.0/24',
        '192.168.20.0/24',
        '192.168.30.0/24',
      ]);
      await c.open(lan, 7);
      expect(c.state.error, 'Durée invalide.');
      await c.open(lan, 10);
      expect(c.state.isOpen, isTrue);
      net.enterDemo();
      await Future<void>.delayed(Duration.zero);
      expect(page!.stopped, isTrue);
      expect(c.state.isOpen, isFalse);
      await c.close();
      await net.close();
    });

    for (final twice in [false, true]) {
      test(
        'a page that opens after the demo was ${twice ? 'entered and left' : 'entered'} is closed',
        () async {
          final net = NetCubit(null);
          final started = Completer<void>();
          final release = Completer<void>();
          late _FakePage page;
          final c = SpeedPageCubit(
            _HostOf(net, _live()),
            starter:
                ({
                  required address,
                  required allowed,
                  required lifetime,
                  required profile,
                }) async {
                  started.complete();
                  await release.future;
                  return page = _FakePage(allowed);
                },
          );
          final opening = c.open(c.candidates().single, 10);
          await started.future;
          expect(c.state.opening, isTrue);
          net.enterDemo();
          await Future<void>.delayed(Duration.zero);
          if (twice) {
            await net.leaveDemo();
            await Future<void>.delayed(Duration.zero);
          }
          release.complete();
          await opening;
          expect(page.stopped, isTrue);
          expect(c.state.isOpen, isFalse);
          expect(c.state.opening, isFalse);
          await c.close();
          await net.close();
        },
      );
    }
  });
}

/// Real NetCubit stream (demo changes) with an injected live state.
class _HostOf implements MeasurementHost {
  _HostOf(this.net, this._initial);
  final NetCubit net;
  final NetState _initial;
  @override
  NetState get state => net.state.demo ? net.state : _initial;
  @override
  Stream<NetState> get stream => net.stream;
  @override
  Future<Measurement> addMeasurement(Measurement m) => net.addMeasurement(m);
}
