import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/app/speed_page_cubit.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/net/speed_tools.dart';
import 'package:netconfig/ui/device_sheet.dart';
import 'package:netconfig/ui/speed_page.dart';
import 'package:netconfig/ui/subnets_page.dart';
import 'package:netconfig/ui/tools_page.dart';
import 'package:netconfig/update/updater.dart';

class _Engine implements SpeedEngine {
  final calls = <String>[];

  /// When set, the download waits for it or for the cancel.
  Completer<void>? downloadGate;

  @override
  Future<List<double?>> pingSamples(
    String host, {
    int count = 20,
    SpeedCancel? cancel,
  }) async {
    calls.add('ping $host');
    return [10, 12];
  }

  @override
  Future<bool> hasIperf3() async => false;

  @override
  Future<bool> probePort(String host, int port) async {
    calls.add('probe');
    return false;
  }

  @override
  Future<IperfResult> iperf(
    String host,
    int port, {
    int seconds = 10,
    int streams = 1,
    bool reverse = false,
  }) async {
    calls.add('iperf');
    return const IperfResult();
  }

  @override
  Future<HttpTransfer> download(
    Uri base, {
    required int bytes,
    int streams = 4,
    Duration maxDuration = const Duration(seconds: 10),
    SpeedCancel? cancel,
  }) async {
    calls.add('download ${base.host}');
    final gate = downloadGate;
    if (gate != null) {
      await Future.any([gate.future, ?cancel?.whenCancelled]);
    }
    return const HttpTransfer(bytes: 1000000, elapsed: Duration(seconds: 1));
  }

  @override
  Future<HttpTransfer> upload(
    Uri base, {
    required int bytes,
    int streams = 4,
    Duration maxDuration = const Duration(seconds: 10),
    SpeedCancel? cancel,
  }) async {
    calls.add('upload ${base.host}');
    return const HttpTransfer(bytes: 500000, elapsed: Duration(seconds: 1));
  }

  @override
  Future<List<double?>> httpLatency(
    Uri base, {
    int count = 10,
    SpeedCancel? cancel,
  }) async {
    calls.add('http ${base.host}');
    return [20];
  }
}

void main() {
  late NetCubit cubit;

  Future<void> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1300, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    cubit = NetCubit(null)..enterDemo();
    addTearDown(cubit.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider.value(value: cubit),
          BlocProvider(create: (_) => SpeedPageCubit(cubit)),
          BlocProvider(
            create: (_) => UpdateCubit(dataDir: null, cacheDir: null),
          ),
        ],
        child: MaterialApp(home: Scaffold(body: page)),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Cette machine → Internet', () {
    late _Engine engine;

    Future<void> pumpLive(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1300, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      engine = _Engine();
      // Not the demo: Lancer is enabled.
      cubit = NetCubit(null);
      addTearDown(cubit.close);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider.value(value: cubit),
            BlocProvider(create: (_) => SpeedPageCubit(cubit)),
          ],
          child: MaterialApp(
            home: Scaffold(body: SpeedTestPanel(engine: engine)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cette machine → Internet'));
      await tester.pumpAndSettle();
    }

    testWidgets('the notice names both hosts and the volume', (tester) async {
      await pumpLive(tester);
      final notice = find.byKey(const ValueKey('speed-internet-notice'));
      expect(
        find.descendant(
          of: notice,
          matching: find.textContaining('speed.cloudflare.com'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: notice, matching: find.textContaining('1.1.1.1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: notice, matching: find.textContaining('50 Mo')),
        findsOneWidget,
      );
    });

    testWidgets('first run asks for consent; refusing sends nothing', (
      tester,
    ) async {
      await pumpLive(tester);
      await tester.tap(find.byKey(const ValueKey('speed-run')));
      await tester.pumpAndSettle();
      final dialog = find.byKey(const ValueKey('speed-consent'));
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('speed.cloudflare.com'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.textContaining('1.1.1.1')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('adresse IP publique'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('speed-consent-refuse')));
      await tester.pumpAndSettle();
      expect(engine.calls, isEmpty);
      expect(cubit.state.data.speed.consented, isFalse);
      expect(cubit.state.data.measurements, isEmpty);
    });

    testWidgets('accepting records the consent and runs the test', (
      tester,
    ) async {
      await pumpLive(tester);
      await tester.tap(find.byKey(const ValueKey('speed-run')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('speed-consent-accept')));
      await tester.pumpAndSettle();
      expect(cubit.state.data.speed.consented, isTrue);
      expect(engine.calls, [
        'ping 1.1.1.1',
        'ping 1.1.1.1',
        'download speed.cloudflare.com',
        'upload speed.cloudflare.com',
      ]);
      expect(
        cubit.state.data.measurements.single.server,
        'speed.cloudflare.com',
      );
      // The second run does not ask again.
      engine.calls.clear();
      await tester.tap(find.byKey(const ValueKey('speed-run')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('speed-consent')), findsNothing);
      expect(engine.calls, hasLength(4));
    });

    testWidgets('settings: invalid input blocks saving; a new host revokes', (
      tester,
    ) async {
      await pumpLive(tester);
      await cubit.saveSpeedSettings(const SpeedSettings(consented: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('speed-internet-settings')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('speed-settings-revoke')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('speed-settings-base')),
        'http://8.8.8.8/',
      );
      await tester.enterText(
        find.byKey(const ValueKey('speed-settings-ping')),
        '-c 3',
      );
      await tester.pump();
      FilledButton save() => tester.widget<FilledButton>(
        find.byKey(const ValueKey('speed-settings-save')),
      );
      expect(save().onPressed, isNull);
      await tester.enterText(
        find.byKey(const ValueKey('speed-settings-base')),
        'https://speed.example.org/t/',
      );
      await tester.enterText(
        find.byKey(const ValueKey('speed-settings-ping')),
        '9.9.9.9',
      );
      await tester.pump();
      expect(save().onPressed, isNotNull);
      await tester.tap(find.byKey(const ValueKey('speed-settings-save')));
      await tester.pumpAndSettle();
      final s = cubit.state.data.speed;
      expect(s.base, 'https://speed.example.org/t/');
      expect(s.pingHost, '9.9.9.9');
      expect(s.consented, isFalse);

      // « Rétablir Cloudflare » empties both fields.
      await tester.tap(find.byKey(const ValueKey('speed-internet-settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('speed-settings-reset')));
      await tester.tap(find.byKey(const ValueKey('speed-settings-save')));
      await tester.pumpAndSettle();
      expect(cubit.state.data.speed.effectiveBase, defaultSpeedBase);
      expect(cubit.state.data.speed.effectivePingHost, defaultPingHost);
      expect(engine.calls, isEmpty);
    });

    testWidgets('Retirer l’accord: the next Lancer asks again', (tester) async {
      await pumpLive(tester);
      await cubit.saveSpeedSettings(const SpeedSettings(consented: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('speed-internet-settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('speed-settings-revoke')));
      await tester.pump();
      expect(find.byKey(const ValueKey('speed-settings-revoke')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('speed-settings-save')));
      await tester.pumpAndSettle();
      expect(cubit.state.data.speed.consented, isFalse);
      await tester.tap(find.byKey(const ValueKey('speed-run')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('speed-consent')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('speed-consent-refuse')));
      await tester.pumpAndSettle();
      expect(engine.calls, isEmpty);
    });

    testWidgets('Arrêter stops the test and keeps what was measured', (
      tester,
    ) async {
      await pumpLive(tester);
      await cubit.saveSpeedSettings(const SpeedSettings(consented: true));
      engine.downloadGate = Completer<void>();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('speed-run')));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('speed-run')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('speed-internet-stop')));
      await tester.pumpAndSettle();
      final m = cubit.state.data.measurements.single;
      expect(m.error, 'Test arrêté.');
      expect(m.latencyMs, 11);
      expect(engine.calls.where((c) => c.startsWith('upload')), isEmpty);
      expect(find.byKey(const ValueKey('speed-internet-stop')), findsNothing);
      final values = tester.widget<Text>(
        find.byKey(const ValueKey('speed-internet-values')),
      );
      expect(values.data, contains('latence 11'));
    });

    testWidgets('a partial result shows its values and its error', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InternetResult(
              m: Measurement(
                id: 'r2',
                at: DateTime.now(),
                kind: MeasureKind.local,
                server: 'speed.cloudflare.com',
                latencyMs: 20,
                downKbps: 50000,
                bytesUsed: 5000000,
                error: 'Coupure.',
              ),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('speed-internet-values')),
        findsOneWidget,
      );
      expect(find.textContaining('↓ 50'), findsOneWidget);
      expect(find.textContaining('latence 20'), findsOneWidget);
      expect(find.textContaining('5.0 Mo'), findsOneWidget);
    });

    test('measurementSummary keeps the values of a partial result', () {
      final m = Measurement(
        id: 'r3',
        at: DateTime.now(),
        kind: MeasureKind.local,
        latencyMs: 20,
        error: 'Test arrêté.',
      );
      expect(measurementSummary(m), startsWith('latence 20'));
      expect(measurementSummary(m), endsWith('Échec : Test arrêté.'));
      final none = Measurement(
        id: 'r4',
        at: DateTime.now(),
        kind: MeasureKind.local,
        error: 'Coupure.',
      );
      expect(measurementSummary(none), 'Échec : Coupure.');
    });

    testWidgets('a strong rise under load shows the bufferbloat alert', (
      tester,
    ) async {
      await pumpLive(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InternetResult(
              m: Measurement(
                id: 'r1',
                at: DateTime.now(),
                kind: MeasureKind.local,
                server: 'speed.cloudflare.com',
                latencyMs: 20,
                loadedLatencyMs: 180,
                downKbps: 50000,
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('speed-bufferbloat')), findsOneWidget);
      expect(find.textContaining('bufferbloat'), findsOneWidget);
    });
  });

  group('settings validation messages', () {
    test('speedBaseError', () {
      expect(speedBaseError(''), isNull);
      expect(speedBaseError('https://speed.cloudflare.com/'), isNull);
      expect(speedBaseError('http://8.8.8.8/'), isNotNull);
      expect(speedBaseError('https://x.org/a?b=1'), isNotNull);
    });
    test('pingHostError', () {
      expect(pingHostError(''), isNull);
      expect(pingHostError('1.1.1.1'), isNull);
      expect(pingHostError('one.one.one.one'), isNotNull);
      expect(pingHostError('-c'), isNotNull);
    });
  });

  testWidgets('demo: Outils → Débit shows the history, Lancer is disabled', (
    tester,
  ) async {
    await pump(tester, const ToolsPage());
    await tester.tap(find.text('Débit'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('speed-history-chart')), findsOneWidget);
    expect(find.text('Historique'), findsOneWidget);
    expect(find.byKey(const ValueKey('measure-b0000020')), findsOneWidget);
    final run = tester.widget<FilledButton>(
      find.byKey(const ValueKey('speed-run')),
    );
    expect(run.onPressed, isNull);
    expect(find.text('Indisponible en démonstration'), findsOneWidget);
    // No clearing nor deleting in the demo.
    expect(find.text('Tout effacer'), findsNothing);

    await tester.tap(find.text('Autre appareil (navigateur)'));
    await tester.pumpAndSettle();
    final open = tester.widget<FilledButton>(
      find.byKey(const ValueKey('speed-page-open')),
    );
    expect(open.onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the sheet of tel1 shows its latest measurements', (
    tester,
  ) async {
    await pump(tester, const SizedBox());
    final tel1 = cubit.state.data.devices.firstWhere((d) => d.id == 'tel1');
    await pump(tester, DeviceSheet(device: tel1));
    expect(find.text('Dernières mesures'), findsOneWidget);
    expect(find.byKey(const ValueKey('measure-b0000019')), findsOneWidget);
    expect(find.textContaining('déclaré par l’appareil'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('device-speed')));
    await tester.pumpAndSettle();
    expect(find.text('Tester le débit'), findsWidgets);
    final latency = tester.widget<FilledButton>(
      find.byKey(const ValueKey('speed-dialog-latency')),
    );
    expect(latency.onPressed, isNull);
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();
  });

  testWidgets('the Famille card shows a measured rate, never « illimité »', (
    tester,
  ) async {
    await pump(tester, SubnetsPage(openConnectors: () {}));
    final chip = find.byKey(const ValueKey('subnet-speed-famille'));
    expect(chip, findsOneWidget);
    final label = find.descendant(of: chip, matching: find.byType(Text));
    final text = tester.widget<Text>(label).data!;
    expect(text, contains('Mbit/s'));
    expect(text, isNot(contains('illimité')));
    final bureau = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('subnet-speed-bureau')),
        matching: find.byType(Text),
      ),
    );
    expect(bureau.data, contains('Mbit/s'));

    await tester.tap(find.byKey(const ValueKey('subnet-measures-famille')));
    await tester.pumpAndSettle();
    expect(find.text('Mesures — Famille'), findsOneWidget);
    expect(find.byKey(const ValueKey('measure-b0000019')), findsOneWidget);
  });
}
