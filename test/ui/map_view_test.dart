import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/geo.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/placement.dart';
import 'package:netconfig/ui/device_sheet.dart';
import 'package:netconfig/ui/map_view.dart';
import 'package:netconfig/ui/tree_page.dart';
import 'package:netconfig/update/updater.dart';

void main() {
  late NetCubit cubit;

  Future<void> pumpPage(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(1200, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    cubit = NetCubit(null)..enterDemo();
    addTearDown(cubit.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider.value(value: cubit),
          BlocProvider(
            create: (_) => UpdateCubit(dataDir: null, cacheDir: null),
          ),
        ],
        child: MaterialApp(home: Scaffold(body: page)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openMap(WidgetTester tester) async {
    await pumpPage(tester, const TreePage());
    await tester.tap(find.byTooltip('Carte'));
    await tester.pumpAndSettle();
  }

  Device dev(String id) =>
      cubit.state.data.devices.firstWhere((d) => d.id == id);

  final markers = find.byWidgetPredicate((w) {
    final k = w.key;
    return k is ValueKey<String> && k.value.startsWith('marker-');
  });

  NetMapViewState mapState(WidgetTester tester) =>
      tester.state<NetMapViewState>(find.byType(NetMapView));

  testWidgets('the map shows every placed or estimated device', (tester) async {
    await openMap(tester);
    final s = cubit.state;
    final placed = placeDevices(
      s.data.devices,
      gateway: s.gateway,
      subnets: s.data.subnets,
    );
    expect(markers, findsNWidgets(placed.length));
    expect(find.byKey(const ValueKey('marker-tel1')), findsOneWidget);
    expect(find.textContaining('Fond schématique hors ligne'), findsOneWidget);
    expect(find.text('12 appareils · 4 placés · 8 estimés'), findsOneWidget);
    // No selection on the map.
    expect(find.byTooltip('Sélectionner'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the ant1 – ant2 link is labelled 3,2 km and opens', (
    tester,
  ) async {
    await openMap(tester);
    final label = find.byKey(const ValueKey('link-ant1-ant2'));
    expect(
      find.descendant(of: label, matching: find.textContaining('3,2 km')),
      findsOneWidget,
    );
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(
      find.text('Liaison Antenne émettrice ↔ Antenne réceptrice'),
      findsOneWidget,
    );
    expect(find.textContaining('Azimuts vrais'), findsOneWidget);
    expect(find.textContaining('6,4 m'), findsOneWidget);
  });

  testWidgets('a group filter dims the other markers', (tester) async {
    await openMap(tester);
    await tester.tap(find.byKey(const ValueKey('group-chip-a1000002')));
    await tester.pumpAndSettle();
    double opacity(String id) => tester
        .widget<Opacity>(
          find.descendant(
            of: find.byKey(ValueKey('marker-$id')),
            matching: find.byType(Opacity),
          ),
        )
        .opacity;
    expect(opacity('tel1'), lessThan(1));
    expect(opacity('pc1'), 1);
    expect(markers, findsNWidgets(12));
  });

  testWidgets('a long press places a device at the point pressed', (
    tester,
  ) async {
    await openMap(tester);
    final map = find.byType(NetMapView);
    final topLeft = tester.getTopLeft(map);
    final size = tester.getSize(map);
    final local = Offset(60, size.height - 90);
    final st = mapState(tester);
    final scale = 256 * math.pow(2, st.zoom);
    final lon = lonFromX(st.centerX + (local.dx - size.width / 2) / scale);
    final lat = latFromY(st.centerY + (local.dy - size.height / 2) / scale);
    final mpp = metersPerPixel(latFromY(st.centerY), st.zoom);

    await tester.longPressAt(topLeft + local);
    await tester.pumpAndSettle();
    expect(find.text('Placer un appareil ici'), findsOneWidget);
    // Typed positions (gw, ant1, ant2, ap3) are not offered.
    expect(find.byKey(const ValueKey('place-ant1')), findsNothing);
    expect(find.byKey(const ValueKey('place-gw')), findsNothing);
    expect(find.textContaining('4 appareil(s) à position saisie'), findsOne);
    await tester.tap(find.byKey(const ValueKey('place-sw')));
    await tester.pumpAndSettle();

    final p = dev('sw').position!;
    expect(p.sketch, isTrue);
    expect(p.at.lat, closeTo(lat, 1e-6));
    expect(p.at.lon, closeTo(lon, 1e-6));
    expect(p.accuracyM, closeTo(mpp * sketchPickPx, 1e-6));
    expect(find.text('12 appareils · 5 placés · 7 estimés'), findsOneWidget);
    expect(dev('ant1').position!.sketch, isFalse);
    expect(dev('ant1').position!.altM, isNotNull);
  });

  testWidgets('the mouse wheel zooms in', (tester) async {
    await openMap(tester);
    final before = mapState(tester).zoom;
    final center = tester.getCenter(find.byType(NetMapView));
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -240)));
    await tester.pump();
    expect(mapState(tester).zoom, greaterThan(before));
    await tester.tap(find.byTooltip('Zoom arrière'));
    await tester.pump();
    expect(mapState(tester).zoom, closeTo(before, 1e-9));
  });

  testWidgets('back to the tree without exception', (tester) async {
    await openMap(tester);
    await tester.tap(find.byTooltip('Arborescence'));
    await tester.pumpAndSettle();
    expect(find.text('Routeur principal'), findsOneWidget);
    expect(markers, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the map fits a 375 px screen', (tester) async {
    await pumpPage(tester, const TreePage(), size: const Size(375, 812));
    await tester.tap(find.byTooltip('Carte'));
    await tester.pumpAndSettle();
    expect(markers, findsWidgets);
    expect(tester.takeException(), isNull);
  });

  group('CoordinatesDialog', () {
    Future<void> open(WidgetTester tester, String id) async {
      await pumpPage(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => CoordinatesDialog.show(context, dev(id)),
            child: const Text('ouvrir'),
          ),
        ),
      );
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
    }

    Future<void> submit(WidgetTester tester, String coords, String alt) async {
      await tester.enterText(
        find.byKey(const ValueKey('coords-field')),
        coords,
      );
      await tester.enterText(find.byKey(const ValueKey('alt-field')), alt);
      await tester.tap(find.text('Enregistrer'));
      await tester.pumpAndSettle();
    }

    testWidgets('a double submission closes the dialog only', (tester) async {
      await pumpPage(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (inner) => Scaffold(
                  body: TextButton(
                    onPressed: () => CoordinatesDialog.show(inner, dev('imp')),
                    child: const Text('ouvrir'),
                  ),
                ),
              ),
            ),
            child: const Text('page'),
          ),
        ),
      );
      await tester.tap(find.text('page'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('coords-field')),
        '-18.9137, 47.5361',
      );
      // Two submissions before the first save ends (Enter + click).
      final save = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Enregistrer'),
          )
          .onPressed!;
      save();
      save();
      await tester.pumpAndSettle();
      expect(find.byType(CoordinatesDialog), findsNothing);
      // The page below the dialog is still there.
      expect(find.text('ouvrir'), findsOneWidget);
      expect(dev('imp').position, isNotNull);
    });

    testWidgets('saving unchanged keeps altitude, source and accuracy', (
      tester,
    ) async {
      await pumpPage(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => CoordinatesDialog.show(context, dev('ant1')),
            child: const Text('ouvrir'),
          ),
        ),
      );
      final gps = GeoPos.tryCreate(
        -18.91234567,
        47.53765432,
        source: PositionSource.gps,
        altM: 1270.5,
        accuracyM: 4,
      )!;
      expect(await cubit.setPosition(dev('ant1'), gps), isTrue);
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('alt-field')))
            .controller!
            .text,
        '1270,5',
      );
      await tester.tap(find.text('Enregistrer'));
      await tester.pumpAndSettle();
      expect(find.byType(CoordinatesDialog), findsNothing);
      final p = dev('ant1').position!;
      expect(p.altM, 1270.5);
      expect(p.source, PositionSource.gps);
      expect(p.accuracyM, 4);
      expect(p.at.lat, -18.91234567);
      expect(p.at.lon, 47.53765432);
    });

    testWidgets('new coordinates make the position typed', (tester) async {
      await open(tester, 'ant1');
      await tester.enterText(
        find.byKey(const ValueKey('coords-field')),
        '-18.95, 47.55',
      );
      await tester.tap(find.text('Enregistrer'));
      await tester.pumpAndSettle();
      final p = dev('ant1').position!;
      expect(p.source, PositionSource.manual);
      expect(p.accuracyM, isNull);
      expect(p.at.lat, -18.95);
      expect(p.altM, 1300);
    });

    testWidgets('invalid text: Format non reconnu', (tester) async {
      await open(tester, 'imp');
      await submit(tester, '-18.9; rm -rf /', '');
      expect(find.text('Format non reconnu'), findsOneWidget);
      expect(dev('imp').position, isNull);
    });

    testWidgets('NaN and Infinity altitudes are refused', (tester) async {
      await open(tester, 'imp');
      for (final alt in ['NaN', 'Infinity', '-Infinity', '10000']) {
        await submit(tester, '-18.9137, 47.5361', alt);
        expect(find.textContaining('Altitude invalide'), findsOneWidget);
        expect(dev('imp').position, isNull, reason: alt);
      }
      await submit(tester, "18°54'49\" S 47°32'10\" E", '1 290');
      expect(find.byType(CoordinatesDialog), findsNothing);
      final p = dev('imp').position!;
      expect(p.altM, 1290);
      expect(p.sketch, isFalse);
      expect(p.source, PositionSource.manual);
      expect(p.at.lat, closeTo(-18.913611, 1e-6));
    });
  });

  testWidgets('a sketched position reads « Placée à la main »', (tester) async {
    await pumpPage(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => DeviceSheet.show(context, dev('sw')),
          child: const Text('ouvrir'),
        ),
      ),
    );
    final at = LatLon.tryCreate(-18.91, 47.53)!;
    expect(await cubit.placeDevice(dev('sw'), at, sketchAccuracyM: 30), isTrue);
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    expect(
      find.text('Placée à la main sur le fond schématique'),
      findsOneWidget,
    );
    expect(find.textContaining('Saisie sur le fond'), findsNothing);
  });

  testWidgets('the device sheet shows the position section', (tester) async {
    await pumpPage(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => DeviceSheet.show(context, dev('ant1')),
          child: const Text('ouvrir'),
        ),
      ),
    );
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    expect(find.text('Position'), findsOneWidget);
    expect(find.text('-18.912000, 47.537000'), findsOneWidget);
    expect(find.text('1300 m'), findsOneWidget);
    expect(find.text('Saisir des coordonnées'), findsOneWidget);
    await tester.ensureVisible(find.text('Retirer la position'));
    await tester.tap(find.text('Retirer la position'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    expect(dev('ant1').position, isNull);
    expect(find.text('Non placé sur la carte.'), findsOneWidget);
  });
}
