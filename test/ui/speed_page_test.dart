import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/app/speed_page_cubit.dart';
import 'package:netconfig/ui/device_sheet.dart';
import 'package:netconfig/ui/subnets_page.dart';
import 'package:netconfig/ui/tools_page.dart';
import 'package:netconfig/update/updater.dart';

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
