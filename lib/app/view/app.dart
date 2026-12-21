import 'dart:async';
import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/app/speed_page_cubit.dart';
import 'package:netconfig/core/store.dart';
import 'package:netconfig/ui/shell.dart';
import 'package:netconfig/update/updater.dart';

class App extends StatelessWidget {
  const App({this.store, this.cacheDir, super.key});

  /// Null in tests: nothing is read from or written to disk.
  final Store? store;

  /// Where a downloaded update is kept before installation.
  final Directory? cacheDir;

  static const _seed = Color(0xFF0E7C7B);

  ThemeData _theme(Brightness b) {
    final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: b);
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      visualDensity: VisualDensity.standard,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
        isDense: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) {
            final cubit = NetCubit(store);
            unawaited(cubit.init());
            return cubit;
          },
        ),
        // The local test page: closed when the demo is entered or left.
        BlocProvider(
          create: (context) => SpeedPageCubit(context.read<NetCubit>()),
        ),
        BlocProvider(
          create: (_) {
            final cubit = UpdateCubit(dataDir: store?.dir, cacheDir: cacheDir);
            // Tests run without a store and never reach the network.
            if (store != null) unawaited(cubit.start());
            return cubit;
          },
        ),
      ],
      child: MaterialApp(
        title: 'netconfig',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        locale: const Locale('fr'),
        supportedLocales: const [Locale('fr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Shell(),
      ),
    );
  }
}
