import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/ui/groups_ui.dart';
import 'package:netconfig/ui/tree_page.dart';
import 'package:netconfig/ui/usage_page.dart';
import 'package:netconfig/update/updater.dart';

void main() {
  late NetCubit cubit;

  Future<void> pumpPage(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(1200, 1600),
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

  Finder chip(String id) => find.byKey(ValueKey('group-chip-$id'));

  Future<void> tapChip(WidgetTester tester, String id) async {
    await tester.ensureVisible(chip(id));
    await tester.pumpAndSettle();
    await tester.tap(chip(id));
    await tester.pumpAndSettle();
  }

  testWidgets('a group filter hides other devices and empty subnets', (
    tester,
  ) async {
    await pumpPage(tester, const TreePage());
    expect(find.text('Téléphone Miora'), findsOneWidget);
    expect(find.text('Invités'), findsOneWidget);
    await tapChip(tester, 'a1000002');
    expect(find.text('Téléphone Miora'), findsNothing);
    expect(find.text('Invités'), findsNothing);
    expect(find.text('Poste comptabilité'), findsOneWidget);
    expect(find.text('Imprimante'), findsOneWidget);
  });

  testWidgets('a collapsed node still shows its matching children', (
    tester,
  ) async {
    await pumpPage(tester, const TreePage());
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('d:sw')),
        matching: find.byTooltip('Replier'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Poste comptabilité'), findsNothing);
    await tapChip(tester, 'a1000002');
    expect(find.text('Switch bureau'), findsOneWidget);
    expect(find.text('Poste comptabilité'), findsOneWidget);
  });

  testWidgets('deleting the filtered group shows the whole tree again', (
    tester,
  ) async {
    await pumpPage(tester, const TreePage());
    await tapChip(tester, 'a1000002');
    expect(find.text('Téléphone Miora'), findsNothing);
    await cubit.deleteGroup('a1000002');
    await tester.pumpAndSettle();
    expect(find.text('Téléphone Miora'), findsOneWidget);
    expect(find.text('Invités'), findsOneWidget);
  });

  testWidgets('a filter without result offers « Tout afficher »', (
    tester,
  ) async {
    await pumpPage(tester, const TreePage());
    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pumpAndSettle();
    expect(find.text('Aucun appareil ne correspond au filtre'), findsOneWidget);
    await tester.tap(find.text('Tout afficher'));
    await tester.pumpAndSettle();
    expect(find.text('Téléphone Miora'), findsOneWidget);
  });

  testWidgets('searching a subnet CIDR shows the subnet, not « aucun »', (
    tester,
  ) async {
    await pumpPage(tester, const TreePage());
    // Without the router, the subnet hangs from Internet with no device
    // above it: the subnet row is then the only result.
    await cubit.deleteDevice(
      cubit.state.data.devices.firstWhere((d) => d.kind == DeviceKind.router),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '192.168.30.0/24');
    await tester.pumpAndSettle();
    expect(find.text('Aucun appareil ne correspond au filtre'), findsNothing);
    expect(find.text('Invités'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'invités');
    await tester.pumpAndSettle();
    expect(find.text('Aucun appareil ne correspond au filtre'), findsNothing);
    expect(find.text('Invités'), findsOneWidget);
  });

  testWidgets('select all takes only the filtered devices', (tester) async {
    await pumpPage(tester, const TreePage());
    await tapChip(tester, 'a1000001');
    await tester.tap(find.byTooltip('Sélectionner'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tout sélectionner'));
    await tester.pumpAndSettle();
    expect(find.text('2 sélectionné(s)'), findsOneWidget);
    await tester.tap(find.text('Ajouter à un groupe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Client invité').last);
    await tester.pumpAndSettle();
    expect(cubit.state.groupById('a1000004')!.memberIds, {
      'tel2',
      'tel1',
      'tv',
    });
    expect(find.text('Tout sélectionner'), findsNothing);
  });

  testWidgets('back closes the selection and keeps the page', (tester) async {
    await pumpPage(tester, const TreePage());
    await tester.longPress(find.text('Imprimante'));
    await tester.pumpAndSettle();
    expect(find.text('1 sélectionné(s)'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Tout sélectionner'), findsNothing);
    expect(find.text('Réseau'), findsOneWidget);
    expect(find.text('Imprimante'), findsOneWidget);
  });

  testWidgets('group view lists a device once per group', (tester) async {
    await pumpPage(tester, const TreePage());
    await tester.tap(find.byTooltip('Par groupe'));
    await tester.pumpAndSettle();
    expect(find.text('Serveur de fichiers'), findsNWidgets(2));
    expect(find.text('Famille Rakoto'), findsOneWidget);
  });

  testWidgets('no overflow on a phone', (tester) async {
    await pumpPage(tester, const TreePage(), size: const Size(375, 812));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Par groupe'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Sélectionner'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('device sheet chips add to and remove from a group', (
    tester,
  ) async {
    await pumpPage(tester, const TreePage());
    await tester.tap(find.text('Imprimante'));
    await tester.pumpAndSettle();
    final sheetChip = find.byKey(const ValueKey('sheet-group-a1000001'));
    await tester.ensureVisible(sheetChip);
    await tester.pumpAndSettle();
    await tester.tap(sheetChip);
    await tester.pumpAndSettle();
    expect(cubit.state.groupById('a1000001')!.contains('imp'), isTrue);
    await tester.tap(sheetChip);
    await tester.pumpAndSettle();
    expect(cubit.state.groupById('a1000001')!.contains('imp'), isFalse);
  });

  testWidgets('GroupDialog disables Enregistrer for an invalid name', (
    tester,
  ) async {
    await pumpPage(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => GroupDialog.show(context),
          child: const Text('ouvrir'),
        ),
      ),
    );
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    FilledButton save() => tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Enregistrer'),
    );
    expect(save().onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('group-name')),
      'comptabilité',
    );
    await tester.pumpAndSettle();
    expect(save().onPressed, isNull);
    expect(find.text('Un groupe porte déjà ce nom.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('group-name')), 'x' * 41);
    await tester.pumpAndSettle();
    expect(save().onPressed, isNull);
    expect(find.text('41/40'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('group-name')), 'Atelier');
    await tester.pumpAndSettle();
    expect(save().onPressed, isNotNull);
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(cubit.state.data.groups.map((g) => g.name), contains('Atelier'));
  });

  testWidgets('usage page shows groups without byte counts', (tester) async {
    await pumpPage(tester, const UsagePage());
    final note = find.textContaining('pas encore mesurée');
    await tester.ensureVisible(note);
    expect(note, findsOneWidget);
    final card = find.ancestor(of: note, matching: find.byType(Card)).first;
    expect(
      find.descendant(of: card, matching: find.text('Comptabilité')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining(RegExp(r'\d (o|ko|Mo|Go|To)\b')),
      ),
      findsNothing,
    );
  });

  testWidgets('a double tap on Enregistrer pops only the dialog', (
    tester,
  ) async {
    await pumpPage(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => GroupDialog.show(context),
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
    await tester.enterText(find.byKey(const ValueKey('group-name')), 'Atelier');
    await tester.pumpAndSettle();
    // Two presses before the save completes (a slow disk in real use).
    final onPressed = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer'))
        .onPressed!;
    onPressed();
    onPressed();
    await tester.pumpAndSettle();
    expect(find.text('Enregistrer'), findsNothing);
    expect(find.text('ouvrir'), findsOneWidget);
    expect(
      cubit.state.data.groups.where((g) => g.name == 'Atelier'),
      hasLength(1),
    );
  });
}
