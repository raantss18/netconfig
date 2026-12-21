import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/accounting.dart';
import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/groups.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/placement.dart';
import 'package:netconfig/core/topology.dart';
import 'package:netconfig/ui/common.dart';
import 'package:netconfig/ui/device_sheet.dart';
import 'package:netconfig/ui/groups_ui.dart';
import 'package:netconfig/ui/map_view.dart';
import 'package:netconfig/ui/message_dialog.dart';
import 'package:netconfig/ui/shell.dart';

class _Node {
  _Node(
    this.key, {
    this.device,
    this.subnet,
    this.internet = false,
    this.group,
    this.ungrouped = false,
  });
  final String key;
  final Device? device;
  final Subnet? subnet;
  final bool internet;

  /// Header of a group section in the « Par groupe » view.
  final DeviceGroup? group;

  /// Header of the « Sans groupe » section.
  final bool ungrouped;
  final children = <_Node>[];

  int get count =>
      children.fold(0, (n, c) => n + (c.device == null ? 0 : 1) + c.count);
}

/// Internet → routers → subnets → access points / antennas → devices.
/// Explicit parents and subnet routers come from [effectiveParents], shared
/// with the other views.
_Node buildTree(NetState s) {
  final devices = sortedByIp(s.data.devices);
  final nodes = {for (final d in devices) d.id: _Node('d:${d.id}', device: d)};
  final parents = effectiveParents(
    devices,
    gateway: s.gateway,
    subnets: s.data.subnets,
  );

  final root = _Node('internet', internet: true);
  final loose = <Device>[];
  for (final d in devices) {
    final (parentId, source) = parents[d.id]!;
    if (source == ParentSource.explicit) {
      nodes[parentId]!.children.add(nodes[d.id]!);
    } else {
      loose.add(d);
    }
  }
  final routers = rootRouters(devices, gateway: s.gateway);
  for (final r in routers) {
    root.children.add(nodes[r.id]!);
  }
  final other = _Node('other');
  for (final sub in s.data.subnets) {
    final node = _Node('s:${sub.id}', subnet: sub);
    final range = sub.range;
    for (final d in loose) {
      if (d.kind != DeviceKind.router && (range?.contains(d.ip) ?? false)) {
        node.children.add(nodes[d.id]!);
      }
    }
    final parent = subnetRouterOf(sub, routers);
    (parent == null ? root : nodes[parent.id]!).children.insert(
      parent == null
          ? root.children.length
          : nodes[parent.id]!.children.where((c) => c.subnet != null).length,
      node,
    );
  }
  for (final d in loose) {
    if (d.kind != DeviceKind.router && s.subnetOf(d.ip) == null) {
      other.children.add(nodes[d.id]!);
    }
  }
  if (other.children.isNotEmpty) root.children.add(other);
  return root;
}

/// « Par groupe » view: one header per group (keys `g:<gid>`), then its
/// [devices] (keys `g:<gid>/d:<id>`); a device in two groups appears twice.
/// With [only] set, just those sections (and [noGroupKey] for « Sans
/// groupe »); with [hideEmpty], sections without a device are left out.
_Node _buildGroupView(
  NetState s,
  List<Device> devices, {
  Set<String> only = const {},
  bool hideEmpty = false,
}) {
  final root = _Node('groups');
  for (final (g, members) in groupSections(devices, s.data.groups)) {
    final key = g?.id ?? noGroupKey;
    if (only.isNotEmpty && !only.contains(key)) continue;
    if (hideEmpty && members.isEmpty) continue;
    final node = _Node('g:$key', group: g, ungrouped: g == null);
    for (final d in members) {
      node.children.add(_Node('g:$key/d:${d.id}', device: d));
    }
    root.children.add(node);
  }
  return root;
}

enum _View { tree, groups, map }

class TreePage extends StatefulWidget {
  const TreePage({super.key});

  @override
  State<TreePage> createState() => _TreePageState();
}

class _TreePageState extends State<TreePage> {
  final _collapsed = <String>{};
  final _search = TextEditingController();
  String _filter = '';
  _View _view = _View.tree;

  /// Group ids shown, and [noGroupKey]; empty shows everything.
  Set<String> _groupFilter = {};
  bool _selecting = false;
  final _selected = <String>{};

  bool get _filtering => _filter.isNotEmpty || _groupFilter.isNotEmpty;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _scan(NetState s) async {
    final cubit = context.read<NetCubit>();
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Scanner un réseau'),
        children: [
          for (final n in s.localNets)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, n.cidr.toString()),
              child: ListTile(
                leading: const Icon(Icons.wifi_tethering),
                title: Text(n.cidr.toString()),
                subtitle: Text('${n.iface} · ${n.address}'),
                contentPadding: EdgeInsets.zero,
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const ListTile(
              leading: Icon(Icons.edit_outlined),
              title: Text('Autre réseau…'),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    var text = choice;
    if (text.isEmpty) {
      final ctrl = TextEditingController();
      text =
          await showDialog<String>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Réseau à scanner'),
              content: TextField(
                controller: ctrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Plage CIDR',
                  hintText: '192.168.1.0/24',
                ),
                onSubmitted: (v) => Navigator.pop(ctx, v),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Annuler'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, ctrl.text),
                  child: const Text('Scanner'),
                ),
              ],
            ),
          ) ??
          '';
      if (text.isEmpty || !mounted) return;
    }
    final cidr = Cidr.tryParse(text);
    if (cidr == null || cidr.prefix < 20) {
      toast(context, 'Plage invalide (de /20 à /30, ex. 192.168.1.0/24).');
      return;
    }
    final ok = await confirm(
      context,
      title: 'Scanner $cidr ?',
      message:
          'netconfig va interroger les ${cidr.hostCount} adresses de ce '
          'réseau (ping, ports courants, bannières). Ne scannez que des '
          'réseaux que vous administrez.',
      action: 'Scanner',
    );
    if (ok) unawaited(cubit.scan(cidr));
  }

  void _reset() {
    _search.clear();
    _filter = '';
    _groupFilter = {};
    _selecting = false;
    _selected.clear();
  }

  void _endSelection() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  bool _textMatches(Device d) {
    if (_filter.isEmpty) return true;
    final text =
        '${d.label} ${d.ip} ${d.mac} ${d.vendor} ${d.kind.label} '
        '${d.extra['Système'] ?? ''}';
    return text.toLowerCase().contains(_filter);
  }

  /// The node itself passes the filters. A device must match the text AND
  /// the groups; another node only when no group is selected.
  bool _selfMatches(_Node n, NetState s) {
    final d = n.device;
    if (d != null) {
      return _textMatches(d) &&
          matchesGroupFilter(d, _groupFilter, s.data.groups);
    }
    if (_groupFilter.isNotEmpty) return false;
    if (_filter.isEmpty) return true;
    final sub = n.subnet;
    if (sub == null) return false;
    return '${sub.name} ${sub.cidr}'.toLowerCase().contains(_filter);
  }

  bool _matches(_Node n, NetState s) =>
      _selfMatches(n, s) || n.children.any((c) => _matches(c, s));

  /// Drops filters and selections that point to nothing anymore.
  void _prune(NetState s) {
    final ids = {for (final g in s.data.groups) g.id};
    if (ids.isEmpty) {
      _groupFilter = {};
      if (_view == _View.groups) _view = _View.tree;
    } else {
      _groupFilter = {
        for (final k in _groupFilter)
          if (k == noGroupKey || ids.contains(k)) k,
      };
    }
    final devices = {for (final d in s.data.devices) d.id};
    _selected.retainWhere(devices.contains);
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<NetCubit, NetState>(
      listenWhen: (a, b) => a.demo != b.demo,
      listener: (context, s) => setState(_reset),
      child: BlocBuilder<NetCubit, NetState>(
        builder: (context, s) {
          final cubit = context.read<NetCubit>();
          final online = s.data.devices.where((d) => d.online).length;
          _prune(s);
          final hasDevices = s.data.devices.isNotEmpty;
          final page = PageFrame(
            title: 'Réseau',
            subtitle: !hasDevices
                ? null
                : _view == _View.map
                ? _mapSubtitle(s)
                : '${s.data.devices.length} appareils · $online en ligne · '
                      '${s.data.subnets.length} sous-réseau(x)',
            actions: [
              if (hasDevices)
                SegmentedButton<_View>(
                  showSelectedIcon: false,
                  segments: [
                    const ButtonSegment(
                      value: _View.tree,
                      icon: Icon(Icons.account_tree_outlined),
                      tooltip: 'Arborescence',
                    ),
                    if (s.data.groups.isNotEmpty)
                      const ButtonSegment(
                        value: _View.groups,
                        icon: Icon(Icons.workspaces_outline),
                        tooltip: 'Par groupe',
                      ),
                    const ButtonSegment(
                      value: _View.map,
                      icon: Icon(Icons.map_outlined),
                      tooltip: 'Carte',
                    ),
                  ],
                  selected: {_view},
                  onSelectionChanged: (v) => setState(() {
                    _view = v.first;
                    // No selection on the map.
                    if (_view == _View.map) {
                      _selecting = false;
                      _selected.clear();
                    }
                  }),
                ),
              if (hasDevices)
                SizedBox(
                  width: 200,
                  child: TextField(
                    controller: _search,
                    decoration: const InputDecoration(
                      hintText: 'Rechercher',
                      prefixIcon: Icon(Icons.search, size: 20),
                    ),
                    onChanged: (v) => setState(() => _filter = v.toLowerCase()),
                  ),
                ),
              FilledButton.icon(
                onPressed: s.busy != null || s.demo ? null : () => _scan(s),
                icon: const Icon(Icons.radar),
                label: const Text('Scanner'),
              ),
            ],
            child: !hasDevices
                ? EmptyState(
                    icon: Icons.account_tree,
                    title: 'Découvrez votre réseau',
                    message:
                        'Lancez un scan : netconfig détecte les appareils, '
                        'reconnaît routeurs, antennes et points d’accès, et '
                        'les range en arborescence par sous-réseau.',
                    actions: [
                      FilledButton.icon(
                        onPressed: s.busy != null ? null : () => _scan(s),
                        icon: const Icon(Icons.radar),
                        label: const Text('Scanner mon réseau'),
                      ),
                      OutlinedButton(
                        onPressed: cubit.enterDemo,
                        child: const Text('Voir la démo'),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_selecting)
                        _selectionBar(s)
                      else
                        GroupFilterBar(
                          filter: _groupFilter,
                          onChanged: (f) => setState(() => _groupFilter = f),
                          onSelect: _view == _View.map
                              ? null
                              : () => setState(() => _selecting = true),
                        ),
                      Expanded(
                        child: _view == _View.map
                            ? NetMapView(
                                filter: _filter,
                                groupFilter: _groupFilter,
                              )
                            : _list(s),
                      ),
                    ],
                  ),
          );
          return PopScope(
            canPop: !_selecting,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop && _selecting) _endSelection();
            },
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  if (_selecting) _endSelection();
                },
              },
              child: Focus(autofocus: true, child: page),
            ),
          );
        },
      ),
    );
  }

  /// « n appareils · p placés · e estimés ».
  String _mapSubtitle(NetState s) {
    final placed = placeDevices(
      s.data.devices,
      gateway: s.gateway,
      subnets: s.data.subnets,
    );
    final estimated = placed.values.where((p) => p.estimated).length;
    return '${s.data.devices.length} appareils · '
        '${placed.length - estimated} placés · $estimated estimés';
  }

  Widget _selectionBar(NetState s) {
    final cubit = context.read<NetCubit>();
    final selectedGroups = {
      for (final g in s.data.groups)
        if (_selected.any(g.contains)) g.id,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('${_selected.length} sélectionné(s)'),
          TextButton(
            onPressed: () => setState(() {
              _selected.addAll([
                for (final d in s.data.devices)
                  if (_selfMatches(_Node('', device: d), s)) d.id,
              ]);
            }),
            child: const Text('Tout sélectionner'),
          ),
          TextButton.icon(
            onPressed: _selected.isEmpty
                ? null
                : () async {
                    final gid = await GroupPickerDialog.show(
                      context,
                      title: 'Ajouter à un groupe',
                    );
                    if (gid == null || !mounted) return;
                    await cubit.addToGroup(gid, {..._selected});
                    if (!mounted) return;
                    _endSelection();
                  },
            icon: const Icon(Icons.group_add_outlined),
            label: const Text('Ajouter à un groupe'),
          ),
          TextButton.icon(
            onPressed: selectedGroups.isEmpty
                ? null
                : () async {
                    final gid = await GroupPickerDialog.show(
                      context,
                      title: 'Retirer d’un groupe',
                      only: selectedGroups,
                      allowNew: false,
                    );
                    if (gid == null || !mounted) return;
                    await cubit.removeFromGroup(gid, {..._selected});
                    if (!mounted) return;
                    _endSelection();
                  },
            icon: const Icon(Icons.group_remove_outlined),
            label: const Text('Retirer d’un groupe'),
          ),
          FilledButton.tonal(
            onPressed: _endSelection,
            child: const Text('Terminer'),
          ),
        ],
      ),
    );
  }

  Widget _list(NetState s) {
    final rows = <(_Node, int)>[];
    void walk(_Node n, int depth) {
      if (!_matches(n, s)) return;
      rows.add((n, depth));
      if (_collapsed.contains(n.key) && !_filtering) return;
      for (final c in n.children) {
        walk(c, depth + 1);
      }
    }

    if (_view == _View.groups) {
      final devices = s.data.devices
          .where((d) => _selfMatches(_Node('', device: d), s))
          .toList();
      final root = _buildGroupView(
        s,
        devices,
        only: _groupFilter,
        hideEmpty: _filtering,
      );
      for (final c in root.children) {
        rows.add((c, 0));
        if (_collapsed.contains(c.key) && !_filtering) continue;
        for (final d in c.children) {
          rows.add((d, 1));
        }
      }
    } else {
      walk(buildTree(s), 0);
    }
    // A row that passes the filters itself (a device, or a subnet found by
    // name or CIDR) is a result; ancestors listed only for context are not.
    if (_filtering && !rows.any((r) => _selfMatches(r.$1, s))) {
      return EmptyState(
        icon: Icons.filter_alt_off_outlined,
        title: 'Aucun appareil ne correspond au filtre',
        message: 'Changez la recherche ou les groupes choisis.',
        actions: [
          FilledButton(
            onPressed: () => setState(() {
              _search.clear();
              _filter = '';
              _groupFilter = {};
            }),
            child: const Text('Tout afficher'),
          ),
        ],
      );
    }
    final usage = s.usage;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final (n, depth) = rows[i];
        final d = n.device;
        final self = _selfMatches(n, s);
        final selectable = d != null && self;
        return _Row(
          key: ValueKey(n.key),
          node: n,
          depth: depth,
          collapsed: _collapsed.contains(n.key),
          usage: n.subnet == null ? null : usage[n.subnet!.id],
          color: n.subnet != null
              ? subnetColor(s.data.subnets.indexOf(n.subnet!))
              : n.group == null
              ? null
              : groupColor(n.group!),
          groups: d == null ? const [] : s.groupsOf(d),
          dimmed: _filtering && !self,
          selecting: _selecting,
          selected: d != null && _selected.contains(d.id),
          onSelect: !selectable
              ? null
              : () => setState(() {
                  if (!_selected.remove(d.id)) _selected.add(d.id);
                }),
          onLongPress: !selectable || _selecting
              ? null
              : () => setState(() {
                  _selecting = true;
                  _selected.add(d.id);
                }),
          onToggle: () => setState(() {
            if (!_collapsed.remove(n.key)) _collapsed.add(n.key);
          }),
          onOpen: d == null ? null : () => DeviceSheet.show(context, d),
          onMessage: n.group == null || s.busy != null
              ? null
              : () =>
                    MessageDialog.show(context, MessageTarget.group(n.group!)),
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.node,
    required this.depth,
    required this.collapsed,
    required this.onToggle,
    this.onOpen,
    this.usage,
    this.color,
    this.groups = const [],
    this.dimmed = false,
    this.selecting = false,
    this.selected = false,
    this.onSelect,
    this.onLongPress,
    this.onMessage,
    super.key,
  });

  final _Node node;
  final int depth;
  final bool collapsed;
  final VoidCallback onToggle;
  final VoidCallback? onOpen;
  final Traffic? usage;
  final Color? color;
  final List<DeviceGroup> groups;

  /// Shown only as context for a matching child.
  final bool dimmed;
  final bool selecting;
  final bool selected;

  /// Toggles the selection; null when this row cannot be selected.
  final VoidCallback? onSelect;
  final VoidCallback? onLongPress;

  /// « Message au groupe », on a group header; null when not offered.
  final VoidCallback? onMessage;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final d = node.device;
    final sub = node.subnet;
    final hasKids = node.children.isNotEmpty;
    final muted = t.colorScheme.onSurfaceVariant;

    final IconData icon;
    final String title;
    String subtitle;
    if (d != null) {
      icon = kindIcon(d.kind);
      title = d.label;
      subtitle = [
        d.ip,
        if (d.extra['Système'] != null)
          d.extra['Système']!
        else if (d.vendor.isNotEmpty)
          d.vendor
        else
          d.kind.label,
        if (d.extra['Signal'] != null) d.extra['Signal']!,
      ].join(' · ');
    } else if (sub != null) {
      icon = Icons.lan;
      title = sub.name;
      subtitle = [
        sub.cidr,
        if (sub.vlan != null) 'VLAN ${sub.vlan}',
        '${node.count} appareil(s)',
        if (usage != null && usage!.total > 0) formatBytes(usage!.total),
      ].join(' · ');
    } else if (node.group != null) {
      final g = node.group!;
      icon = groupIcon(g.kind);
      title = g.name;
      subtitle = '${g.kind.label} · ${node.children.length} appareil(s)';
    } else if (node.ungrouped) {
      icon = Icons.label_off_outlined;
      title = 'Sans groupe';
      subtitle = '${node.children.length} appareil(s)';
    } else if (node.internet) {
      icon = Icons.public;
      title = 'Internet';
      subtitle = 'Accès extérieur';
    } else {
      icon = Icons.help_outline;
      title = 'Hors sous-réseau';
      subtitle = '${node.count} appareil(s) sans sous-réseau défini';
    }

    final infra = d == null || d.kind.isInfra;
    final row = InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: selecting && d != null
          ? onSelect
          : onOpen ?? (hasKids ? onToggle : null),
      onLongPress: onLongPress,
      child: Padding(
        padding: EdgeInsets.only(left: 4.0 + depth * 22, right: 8),
        child: Row(
          children: [
            if (selecting && d != null)
              SizedBox(
                width: 32,
                child: onSelect == null
                    ? null
                    : Checkbox(value: selected, onChanged: (_) => onSelect!()),
              ),
            SizedBox(
              width: 32,
              child: hasKids
                  ? IconButton(
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      tooltip: collapsed ? 'Déplier' : 'Replier',
                      icon: Icon(
                        collapsed ? Icons.chevron_right : Icons.expand_more,
                        size: 20,
                      ),
                      onPressed: onToggle,
                    )
                  : null,
            ),
            Container(
              width: 36,
              height: 36,
              margin: const EdgeInsets.symmetric(vertical: 5),
              decoration: BoxDecoration(
                color:
                    (color ??
                            (infra
                                ? t.colorScheme.primary
                                : t.colorScheme.secondary))
                        .withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                size: 20,
                color:
                    color ??
                    (infra ? t.colorScheme.primary : t.colorScheme.secondary),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.bodyLarge?.copyWith(
                      fontWeight: infra ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                ],
              ),
            ),
            if (node.group != null)
              IconButton(
                key: ValueKey('group-message-${node.group!.id}'),
                tooltip: 'Message au groupe',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.message_outlined, size: 20),
                onPressed: onMessage,
              ),
            if (d != null) ...[
              GroupDots(groups: groups),
              if (d.latencyMs != null && d.online)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    '${d.latencyMs!.toStringAsFixed(0)} ms',
                    style: t.textTheme.labelSmall?.copyWith(color: muted),
                  ),
                ),
              Tooltip(
                message: d.online ? 'En ligne' : 'Hors ligne',
                child: Icon(
                  Icons.circle,
                  size: 10,
                  color: d.online ? const Color(0xFF2E9E5B) : t.disabledColor,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return dimmed ? Opacity(opacity: 0.45, child: row) : row;
  }
}
