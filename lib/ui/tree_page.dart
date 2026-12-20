import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/accounting.dart';
import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/ui/common.dart';
import 'package:netconfig/ui/device_sheet.dart';
import 'package:netconfig/ui/shell.dart';

class _Node {
  _Node(this.key, {this.device, this.subnet, this.internet = false});
  final String key;
  final Device? device;
  final Subnet? subnet;
  final bool internet;
  final children = <_Node>[];

  int get count =>
      children.fold(0, (n, c) => n + (c.device == null ? 0 : 1) + c.count);
}

/// Internet → routers → subnets → access points / antennas → devices.
_Node buildTree(NetState s) {
  final devices = [...s.data.devices]..sort((a, b) => compareIp(a.ip, b.ip));
  final byId = {for (final d in devices) d.id: d};
  final nodes = {for (final d in devices) d.id: _Node('d:${d.id}', device: d)};

  bool hasValidParent(Device d) {
    // Guard against cycles created by hand-edited parents.
    final seen = <String>{d.id};
    var p = d.parentId;
    while (p != null) {
      if (!byId.containsKey(p) || !seen.add(p)) return false;
      p = byId[p]!.parentId;
    }
    return d.parentId != null;
  }

  final root = _Node('internet', internet: true);
  final loose = <Device>[];
  for (final d in devices) {
    if (hasValidParent(d)) {
      nodes[d.parentId]!.children.add(nodes[d.id]!);
    } else {
      loose.add(d);
    }
  }
  final routers = loose.where((d) => d.kind == DeviceKind.router).toList()
    ..sort((a, b) => a.ip == s.gateway ? -1 : (b.ip == s.gateway ? 1 : 0));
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
    final owner = routers
        .where((r) => range?.contains(r.ip) ?? false)
        .firstOrNull;
    final parent = owner ?? routers.firstOrNull;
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

class TreePage extends StatefulWidget {
  const TreePage({super.key});

  @override
  State<TreePage> createState() => _TreePageState();
}

class _TreePageState extends State<TreePage> {
  final _collapsed = <String>{};
  String _filter = '';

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

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<NetCubit, NetState>(
      builder: (context, s) {
        final cubit = context.read<NetCubit>();
        final online = s.data.devices.where((d) => d.online).length;
        return PageFrame(
          title: 'Réseau',
          subtitle: s.data.devices.isEmpty
              ? null
              : '${s.data.devices.length} appareils · $online en ligne · '
                    '${s.data.subnets.length} sous-réseau(x)',
          actions: [
            if (s.data.devices.isNotEmpty)
              SizedBox(
                width: 200,
                child: TextField(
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
          child: s.data.devices.isEmpty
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
              : _tree(s),
        );
      },
    );
  }

  bool _matches(_Node n) {
    if (_filter.isEmpty) return true;
    final d = n.device;
    final text = d == null
        ? '${n.subnet?.name} ${n.subnet?.cidr}'
        : '${d.label} ${d.ip} ${d.mac} ${d.vendor} ${d.kind.label} '
              '${d.extra['Système'] ?? ''}';
    return text.toLowerCase().contains(_filter) || n.children.any(_matches);
  }

  Widget _tree(NetState s) {
    final rows = <(_Node, int)>[];
    void walk(_Node n, int depth) {
      if (!_matches(n)) return;
      rows.add((n, depth));
      if (_collapsed.contains(n.key) && _filter.isEmpty) return;
      for (final c in n.children) {
        walk(c, depth + 1);
      }
    }

    walk(buildTree(s), 0);
    final usage = s.usage;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final (n, depth) = rows[i];
        return _Row(
          node: n,
          depth: depth,
          collapsed: _collapsed.contains(n.key),
          usage: n.subnet == null ? null : usage[n.subnet!.id],
          color: n.subnet == null
              ? null
              : subnetColor(s.data.subnets.indexOf(n.subnet!)),
          onToggle: () => setState(() {
            if (!_collapsed.remove(n.key)) _collapsed.add(n.key);
          }),
          onOpen: n.device == null
              ? null
              : () => DeviceSheet.show(context, n.device!),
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
  });

  final _Node node;
  final int depth;
  final bool collapsed;
  final VoidCallback onToggle;
  final VoidCallback? onOpen;
  final Traffic? usage;
  final Color? color;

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
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onOpen ?? (hasKids ? onToggle : null),
      child: Padding(
        padding: EdgeInsets.only(left: 4.0 + depth * 22, right: 8),
        child: Row(
          children: [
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
            if (d != null) ...[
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
  }
}
