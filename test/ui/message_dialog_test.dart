import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/ui/device_sheet.dart';
import 'package:netconfig/ui/subnets_page.dart';
import 'package:netconfig/ui/tools_page.dart';
import 'package:netconfig/update/updater.dart';

void main() {
  late NetCubit cubit;

  Future<void> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    cubit = NetCubit(null, localNotify: true)..enterDemo();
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

  FilledButton sendButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const ValueKey('message-send')));

  testWidgets('from a subnet card: compose, confirm, simulated', (
    tester,
  ) async {
    await pump(tester, SubnetsPage(openConnectors: () {}));
    await tester.tap(find.byKey(const ValueKey('subnet-message-bureau')));
    await tester.pumpAndSettle();

    expect(find.text('Démo : l’envoi sera simulé.'), findsOneWidget);
    expect(sendButton(tester).onPressed, isNull);
    // Devices without a channel are listed, greyed, with the reason.
    expect(find.text('Aucun canal'), findsOneWidget);
    expect(find.textContaining('Aucun connecteur'), findsWidgets);
    expect(find.textContaining('Cette machine'), findsNothing);
    expect(
      find.textContaining('Notification sur cet ordinateur'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('message-title')),
      'Coupure à 22 h',
    );
    await tester.pumpAndSettle();
    expect(sendButton(tester).onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('message-send')));
    await tester.pumpAndSettle();
    expect(find.text('Envoyer le message ?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer').last);
    await tester.pumpAndSettle();

    expect(find.text('Poste comptabilité — Simulé (démo)'), findsOneWidget);
    expect(find.textContaining('1 simulé(s)'), findsOneWidget);
    expect(cubit.state.data.messages.last.title, 'Coupure à 22 h');
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('message-title')), findsNothing);
  });

  testWidgets('a subnet with nobody reachable cannot be sent to', (
    tester,
  ) async {
    await pump(tester, SubnetsPage(openConnectors: () {}));
    await tester.tap(find.byKey(const ValueKey('subnet-message-invites')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('message-title')),
      'Bonjour',
    );
    await tester.pumpAndSettle();
    expect(find.text('Aucun canal'), findsOneWidget);
    expect(sendButton(tester).onPressed, isNull);
  });

  testWidgets('a title too long shows the error', (tester) async {
    await pump(tester, SubnetsPage(openConnectors: () {}));
    await tester.tap(find.byKey(const ValueKey('subnet-message-bureau')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('message-title')),
      'x' * 61,
    );
    await tester.pumpAndSettle();
    expect(find.text('61 / 60'), findsOneWidget);
    expect(find.textContaining('Titre trop long'), findsOneWidget);
    expect(sendButton(tester).onPressed, isNull);
  });

  testWidgets('from the device sheet', (tester) async {
    await pump(tester, const SizedBox(key: ValueKey('host')));
    final pc1 = cubit.state.data.devices.firstWhere(
      (d) => d.id == 'pc1',
    );
    final context = tester.element(find.byKey(const ValueKey('host')));
    // Not awaited: the sheet stays open.
    // ignore: unawaited_futures
    DeviceSheet.show(context, pc1);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('device-message')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Appareil « Poste comptabilité »'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('message-title')),
      'Réunion',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('message-send')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer').last);
    await tester.pumpAndSettle();
    expect(find.text('Poste comptabilité — Simulé (démo)'), findsOneWidget);
  });

  testWidgets('the Messages segment lists the demo messages', (tester) async {
    await pump(tester, const ToolsPage());
    await tester.tap(find.text('Messages'));
    await tester.pumpAndSettle();
    expect(find.text('Coupure prévue ce soir'), findsOneWidget);
    expect(find.text('Sauvegarde terminée'), findsOneWidget);
    expect(find.textContaining('1 échec(s) · 1 ignoré(s)'), findsOneWidget);

    await tester.tap(find.text('Coupure prévue ce soir'));
    await tester.pumpAndSettle();
    expect(find.text('Wi-Fi invités — Échec'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Supprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer'));
    await tester.pumpAndSettle();
    expect(find.text('Coupure prévue ce soir'), findsNothing);

    await tester.tap(find.text('Vider le journal'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Vider'));
    await tester.pumpAndSettle();
    expect(find.text('Aucun message envoyé'), findsOneWidget);
    expect(cubit.state.data.messages, isEmpty);
  });
}
