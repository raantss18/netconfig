// Renders the demo network to docs/img/*.png for the README and website.
// Skipped unless run with --dart-define=SHOTS=true (needs the Flutter SDK
// fonts, found through the FLUTTER_ROOT environment variable).
import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/app/speed_page_cubit.dart';
import 'package:netconfig/ui/shell.dart';
import 'package:netconfig/update/updater.dart';

const _enabled = bool.fromEnvironment('SHOTS');

Future<void> _loadFonts() async {
  final root =
      Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final dir = '$root/bin/cache/artifacts/material_fonts';
  Future<ByteData> read(String f) async =>
      ByteData.sublistView(await File('$dir/$f').readAsBytes());
  final roboto = FontLoader('Roboto');
  for (final f in ['Regular', 'Medium', 'Bold']) {
    roboto.addFont(read('Roboto-$f.ttf'));
  }
  await roboto.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(read('MaterialIcons-Regular.otf'));
  await icons.load();
  // Roboto has no arrows (↓ ↑ ↔): fall back on DejaVu Sans, so the captures
  // show what the desktop app shows. Without it the arrows would render as
  // empty boxes, so stop rather than write broken captures.
  final override = Platform.environment['SHOTS_FALLBACK_FONT'];
  final candidates = [
    ?override,
    '/usr/share/fonts/TTF/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
  ];
  final found = candidates.map(File.new).where((f) => f.existsSync());
  if (found.isEmpty) {
    throw StateError(
      'DejaVu Sans not found (tried ${candidates.join(', ')}). Install it '
      '(Arch: ttf-dejavu, Debian/Ubuntu: fonts-dejavu-core) or set '
      'SHOTS_FALLBACK_FONT to the path of DejaVuSans.ttf.',
    );
  }
  final fallback = FontLoader(
    'Fallback',
  )..addFont(Future.value(ByteData.sublistView(found.first.readAsBytesSync())));
  await fallback.load();
}

void main() {
  Future<void> shoot(
    WidgetTester tester,
    String name, {
    Size size = const Size(1280, 800),
    Brightness brightness = Brightness.light,
    String? tab,
    Future<void> Function(WidgetTester tester)? then,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final cubit = NetCubit(null)..enterDemo();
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
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF0E7C7B),
              brightness: brightness,
            ),
            fontFamily: 'Roboto',
            fontFamilyFallback: const ['Fallback'],
            cardTheme: const CardThemeData(elevation: 0),
          ),
          home: const Shell(),
        ),
      ),
    );
    await tester.pump();
    if (tab != null) {
      await tester.tap(find.text(tab).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
    if (then != null) {
      await then(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../docs/img/$name.png'),
    );
  }

  group('screenshots', skip: !_enabled, () {
    setUpAll(_loadFonts);
    testWidgets('tree', (t) => shoot(t, 'arborescence'));
    testWidgets(
      'subnets',
      (t) => shoot(t, 'sous-reseaux', tab: 'Sous-réseaux'),
    );
    testWidgets('usage', (t) => shoot(t, 'consommation', tab: 'Consommation'));
    testWidgets(
      'groups',
      (t) =>
          shoot(t, 'groupes', then: (t) => t.tap(find.byTooltip('Par groupe'))),
    );
    testWidgets(
      'map',
      (t) => shoot(t, 'carte', then: (t) => t.tap(find.byTooltip('Carte'))),
    );
    testWidgets(
      'speed',
      (t) => shoot(
        t,
        'debit',
        tab: 'Outils',
        then: (t) => t.tap(find.text('Débit').first),
      ),
    );
    testWidgets(
      'message',
      (t) => shoot(
        t,
        'message',
        tab: 'Sous-réseaux',
        then: (t) => t.tap(find.byTooltip('Message au sous-réseau').first),
      ),
    );
    testWidgets(
      'mobile',
      (t) => shoot(
        t,
        'mobile',
        size: const Size(390, 800),
        brightness: Brightness.dark,
      ),
    );
  });
}
