import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/app/app.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/ui/shell.dart';

void main() {
  testWidgets('demo network renders on every page', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Real async: the app starts processes (ip, nmap lookup) and timers.
    await tester.runAsync(() async {
      Future<void> settle() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await tester.pump();
      }

      await tester.pumpWidget(const App());
      final cubit = tester.element(find.byType(Shell)).read<NetCubit>();
      while (!cubit.state.ready) {
        await settle();
      }
      cubit.enterDemo();
      await settle();
      expect(find.text('Routeur principal'), findsOneWidget);
      expect(find.text('Antenne émettrice'), findsOneWidget);
      expect(find.byKey(const ValueKey('group-chip-a1000001')), findsOneWidget);
      for (final tab in [
        'Sous-réseaux',
        'Consommation',
        'Outils',
        'Connecteurs',
        'Réseau',
      ]) {
        await tester.tap(find.text(tab).first);
        await settle();
        expect(tester.takeException(), isNull, reason: tab);
      }
      // Through the map view and back.
      await tester.tap(find.byTooltip('Carte'));
      await settle();
      expect(find.byKey(const ValueKey('marker-ant1')), findsOneWidget);
      expect(find.byKey(const ValueKey('link-ant1-ant2')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Carte');
      await tester.tap(find.byTooltip('Arborescence'));
      await settle();
      expect(find.text('Routeur principal'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await settle();
    });
  });
}
