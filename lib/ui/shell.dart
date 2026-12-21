import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/ui/common.dart';
import 'package:netconfig/ui/connectors_page.dart';
import 'package:netconfig/ui/speed_page.dart';
import 'package:netconfig/ui/subnets_page.dart';
import 'package:netconfig/ui/tools_page.dart';
import 'package:netconfig/ui/tree_page.dart';
import 'package:netconfig/ui/update_ui.dart';
import 'package:netconfig/ui/usage_page.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;

  static const _tabs = [
    (Icons.account_tree_outlined, Icons.account_tree, 'Réseau'),
    (Icons.lan_outlined, Icons.lan, 'Sous-réseaux'),
    (Icons.data_usage_outlined, Icons.data_usage, 'Consommation'),
    (Icons.build_outlined, Icons.build, 'Outils'),
    (Icons.cable_outlined, Icons.cable, 'Connecteurs'),
  ];

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final page = switch (_index) {
      0 => const TreePage(),
      1 => SubnetsPage(openConnectors: () => setState(() => _index = 4)),
      2 => const UsagePage(),
      3 => const ToolsPage(),
      _ => const ConnectorsPage(),
    };
    final body = BlocConsumer<NetCubit, NetState>(
      listenWhen: (a, b) => b.alert != null && a.rev != b.rev,
      listener: (context, s) => toast(context, s.alert!),
      builder: (context, s) {
        if (!s.ready) return const Center(child: CircularProgressIndicator());
        return Column(
          children: [
            if (s.demo)
              MaterialBanner(
                content: const Text(
                  'Mode démonstration : réseau fictif, rien n’est enregistré.',
                ),
                leading: const Icon(Icons.science_outlined),
                actions: [
                  TextButton(
                    onPressed: () =>
                        unawaited(context.read<NetCubit>().leaveDemo()),
                    child: const Text('Quitter la démo'),
                  ),
                ],
              ),
            const UpdateBanner(),
            const SpeedPageBanner(),
            if (s.busy != null) ...[
              LinearProgressIndicator(value: s.progress),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  s.busy!,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ],
            Expanded(child: page),
          ],
        );
      },
    );
    if (wide) {
      return Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              NavigationRail(
                selectedIndex: _index,
                onDestinationSelected: (i) => setState(() => _index = i),
                labelType: NavigationRailLabelType.all,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Icon(
                    Icons.hub,
                    size: 30,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                trailing: Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: IconButton(
                        tooltip: 'À propos et mises à jour',
                        icon: const Icon(Icons.info_outline),
                        onPressed: () => AboutSheet.show(context),
                      ),
                    ),
                  ),
                ),
                destinations: [
                  for (final t in _tabs)
                    NavigationRailDestination(
                      icon: Icon(t.$1),
                      selectedIcon: Icon(t.$2),
                      label: Text(t.$3),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      body: SafeArea(child: body),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
        destinations: [
          for (final t in _tabs)
            NavigationDestination(
              icon: Icon(t.$1),
              selectedIcon: Icon(t.$2),
              label: t.$3,
            ),
        ],
      ),
    );
  }
}

/// Common page frame: title, actions and scrollable content.
class PageFrame extends StatelessWidget {
  const PageFrame({
    required this.title,
    required this.child,
    this.subtitle,
    this.actions = const [],
    super.key,
  });
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            spacing: 12,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: t.textTheme.headlineSmall),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: t.textTheme.bodySmall?.copyWith(
                        color: t.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ...actions,
                  // The navigation rail carries this button on wide screens.
                  if (MediaQuery.sizeOf(context).width < 760)
                    IconButton(
                      tooltip: 'À propos et mises à jour',
                      icon: const Icon(Icons.info_outline),
                      onPressed: () => AboutSheet.show(context),
                    ),
                ],
              ),
            ],
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}
