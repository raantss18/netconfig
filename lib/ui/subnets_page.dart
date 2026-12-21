import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/accounting.dart';
import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/ui/common.dart';
import 'package:netconfig/ui/message_dialog.dart';
import 'package:netconfig/ui/shell.dart';
import 'package:netconfig/ui/speed_page.dart';

class SubnetsPage extends StatelessWidget {
  const SubnetsPage({required this.openConnectors, super.key});
  final VoidCallback openConnectors;

  Future<void> _apply(BuildContext context, NetState s) async {
    final cubit = context.read<NetCubit>();
    final shapers = s.data.connectors.where((c) => c.type.canShape).toList();
    if (shapers.isEmpty) {
      final go = await confirm(
        context,
        title: 'Aucun équipement pour appliquer',
        message:
            'Les limites et priorités sont appliquées par un routeur '
            'MikroTik ou une passerelle Linux / OpenWrt. Ajoutez d’abord '
            'le connecteur correspondant.',
        action: 'Ouvrir les connecteurs',
      );
      if (go) openConnectors();
      return;
    }
    var target = shapers.first;
    if (shapers.length > 1) {
      final picked = await showDialog<Connector>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Appliquer sur…'),
          children: [
            for (final c in shapers)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, c),
                child: ListTile(
                  leading: Icon(connectorIcon(c.type)),
                  title: Text(c.name),
                  subtitle: Text(c.type.label),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
          ],
        ),
      );
      if (picked == null || !context.mounted) return;
      target = picked;
    }
    final String preview;
    try {
      preview = cubit.previewLimits(target);
    } on Object catch (e) {
      await showText(context, title: 'Impossible d’appliquer', text: '$e');
      return;
    }
    if (!context.mounted) return;
    final ok = await showText(
      context,
      title: 'Vérifiez avant d’appliquer — ${target.name}',
      text: preview,
      action: 'Appliquer',
    );
    if (!ok || !context.mounted) return;
    await runWithProgress(
      context,
      'Application sur ${target.name}…',
      () => cubit.applyLimits(target),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<NetCubit, NetState>(
      builder: (context, s) {
        final subs = s.data.subnets;
        final usage = s.usage;
        final costs = splitCost(s.data.plan, subs, usage);
        return PageFrame(
          title: 'Sous-réseaux',
          subtitle: 'Quotas, débits et priorités par sous-réseau',
          actions: [
            if (subs.isNotEmpty)
              OutlinedButton.icon(
                onPressed: s.demo ? null : () => _apply(context, s),
                icon: const Icon(Icons.publish),
                label: const Text('Appliquer les limites'),
              ),
            FilledButton.icon(
              onPressed: s.demo ? null : () => SubnetDialog.show(context),
              icon: const Icon(Icons.add),
              label: const Text('Ajouter'),
            ),
          ],
          child: subs.isEmpty
              ? const EmptyState(
                  icon: Icons.lan,
                  title: 'Aucun sous-réseau',
                  message:
                      'Créez un sous-réseau par zone (bureau, famille, '
                      'invités, antenne…) pour lui fixer un quota mensuel, '
                      'une limite de débit et une priorité.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: subs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final sub = subs[i];
                    return _SubnetCard(
                      sub: sub,
                      color: subnetColor(i),
                      used: usage[sub.id] ?? const Traffic(),
                      cost: costs[sub.id],
                      currency: s.data.plan.currency,
                      devices: s.data.devices
                          .where((d) => sub.range?.contains(d.ip) ?? false)
                          .length,
                      readOnly: s.demo,
                      busy: s.busy != null,
                      measured:
                          s.lastFor(subnetId: sub.id) ??
                          s.lastFor(subnetId: sub.id, includeBrowser: true),
                    );
                  },
                ),
        );
      },
    );
  }
}

class _SubnetCard extends StatelessWidget {
  const _SubnetCard({
    required this.sub,
    required this.color,
    required this.used,
    required this.currency,
    required this.devices,
    required this.readOnly,
    this.busy = false,
    this.cost,
    this.measured,
  });

  /// Latest measured rate in this subnet (a browser one only when no
  /// other exists).
  final Measurement? measured;

  final Subnet sub;
  final Color color;
  final Traffic used;
  final double? cost;
  final String currency;
  final int devices;
  final bool readOnly;

  /// A long task is running: no message can be sent (shown in the demo
  /// too, where sending is simulated).
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.colorScheme.onSurfaceVariant;
    final quota = sub.quotaGb == null ? null : sub.quotaGb! * gigabyte;
    final ratio = quota == null || quota == 0 ? null : used.total / quota;
    final over = overQuota(sub, used);
    Widget chip(IconData icon, String text) => Chip(
      avatar: Icon(icon, size: 16),
      label: Text(text),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: readOnly
            ? null
            : () => SubnetDialog.show(context, existing: sub),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 38,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(sub.name, style: t.textTheme.titleMedium),
                        Text(
                          [
                            sub.cidr,
                            if (sub.vlan != null) 'VLAN ${sub.vlan}',
                            '$devices appareil(s)',
                          ].join(' · '),
                          style: t.textTheme.bodySmall?.copyWith(color: muted),
                        ),
                      ],
                    ),
                  ),
                  if (cost != null)
                    Text(
                      formatMoney(cost!, currency),
                      style: t.textTheme.titleMedium,
                    ),
                  if (!busy)
                    IconButton(
                      key: ValueKey('subnet-message-${sub.id}'),
                      tooltip: 'Message au sous-réseau',
                      icon: const Icon(Icons.message_outlined),
                      onPressed: () => MessageDialog.show(
                        context,
                        MessageTarget.subnet(sub),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: (ratio ?? 0).clamp(0, 1).toDouble(),
                        minHeight: 8,
                        color: over ? t.colorScheme.error : color,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    quota == null
                        ? '${formatBytes(used.total)} · sans quota'
                        : '${formatBytes(used.total)} / '
                              '${formatBytes(quota)}',
                    style: t.textTheme.labelLarge?.copyWith(
                      color: over ? t.colorScheme.error : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  chip(Icons.south, formatRate(sub.downKbps)),
                  chip(Icons.north, formatRate(sub.upKbps)),
                  chip(Icons.low_priority, 'Priorité ${sub.priority}'),
                  Tooltip(
                    message: measured == null
                        ? 'Aucune mesure de débit'
                        : 'Dernière mesure : ${measured!.target}'
                              '${measured!.kind == MeasureKind.browser ? ' (déclaré par l’appareil)' : ''}',
                    child: Chip(
                      key: ValueKey('subnet-speed-${sub.id}'),
                      avatar: const Icon(Icons.speed, size: 16),
                      label: Text(formatKbps(measured?.downKbps)),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                    ),
                  ),
                  ActionChip(
                    key: ValueKey('subnet-measures-${sub.id}'),
                    avatar: const Icon(Icons.query_stats, size: 16),
                    label: const Text('Mesures'),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    onPressed: () => MeasurementsDialog.show(context, sub),
                  ),
                  if (sub.quotaGb != null)
                    chip(Icons.rule, sub.quotaAction.label),
                  if (over)
                    Chip(
                      label: const Text('Quota dépassé'),
                      backgroundColor: t.colorScheme.errorContainer,
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SubnetDialog extends StatefulWidget {
  const SubnetDialog({this.existing, super.key});
  final Subnet? existing;

  static Future<void> show(BuildContext context, {Subnet? existing}) =>
      showDialog<void>(
        context: context,
        builder: (_) => BlocProvider.value(
          value: context.read<NetCubit>(),
          child: SubnetDialog(existing: existing),
        ),
      );

  @override
  State<SubnetDialog> createState() => _SubnetDialogState();
}

class _SubnetDialogState extends State<SubnetDialog> {
  late final Subnet? _e = widget.existing;
  late final _name = TextEditingController(text: _e?.name ?? '');
  late final _cidr = TextEditingController(text: _e?.cidr ?? '');
  late final _vlan = TextEditingController(text: _e?.vlan?.toString() ?? '');
  late final _quota = TextEditingController(text: _num(_e?.quotaGb));
  late final _down = TextEditingController(text: _mbit(_e?.downKbps));
  late final _up = TextEditingController(text: _mbit(_e?.upKbps));
  late final _share = TextEditingController(text: _num(_e?.sharePct));
  late int _priority = _e?.priority ?? 4;
  late QuotaAction _action = _e?.quotaAction ?? QuotaAction.notify;
  String? _error;

  static String _num(double? v) => v == null
      ? ''
      : (v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString());
  static String _mbit(int? kbps) => kbps == null ? '' : _num(kbps / 1000);

  @override
  void dispose() {
    for (final c in [_name, _cidr, _vlan, _quota, _down, _up, _share]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final cubit = context.read<NetCubit>();
    final cidr = Cidr.tryParse(_cidr.text);
    final vlan = parseInt(_vlan.text);
    final quota = parseDouble(_quota.text);
    final down = parseDouble(_down.text);
    final up = parseDouble(_up.text);
    final share = parseDouble(_share.text);
    bool bad(TextEditingController c, num? v, {num max = 1e7}) =>
        c.text.trim().isNotEmpty && (v == null || v <= 0 || v > max);
    String? error;
    if (_name.text.trim().isEmpty) {
      error = 'Donnez un nom au sous-réseau.';
    } else if (cidr == null) {
      error = 'Plage invalide. Exemple : 192.168.10.0/24';
    } else if (cubit.state.data.subnets.any(
      (o) => o != _e && (o.range?.overlaps(cidr) ?? false),
    )) {
      error = 'Cette plage chevauche un autre sous-réseau.';
    } else if (bad(_vlan, vlan, max: 4094)) {
      error = 'VLAN invalide (1 à 4094).';
    } else if (bad(_quota, quota) || bad(_down, down) || bad(_up, up)) {
      error = 'Quota et débits doivent être des nombres positifs.';
    } else if (bad(_share, share, max: 100)) {
      error = 'La part doit être comprise entre 0 et 100 %.';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final s = _e ?? Subnet(id: newId(), name: '', cidr: '');
    s
      ..name = _name.text.trim()
      ..cidr = cidr.toString()
      ..vlan = vlan
      ..quotaGb = quota
      ..downKbps = down == null ? null : (down * 1000).round()
      ..upKbps = up == null ? null : (up * 1000).round()
      ..priority = _priority
      ..quotaAction = _action
      ..sharePct = share;
    await cubit.saveSubnet(s);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cidr = Cidr.tryParse(_cidr.text);
    Widget gap() => const SizedBox(height: 12);
    return AlertDialog(
      title: Text(_e == null ? 'Nouveau sous-réseau' : 'Modifier ${_e.name}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Nom'),
              ),
              gap(),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _cidr,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: 'Plage (CIDR)',
                        hintText: '192.168.10.0/24',
                        helperText: cidr == null
                            ? null
                            : '${cidr.hostCount} adresses · masque '
                                  '${cidr.netmask}',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _vlan,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'VLAN',
                        helperText: ' ',
                      ),
                    ),
                  ),
                ],
              ),
              gap(),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _down,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Débit ↓ max (Mbit/s)',
                        hintText: 'illimité',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _up,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Débit ↑ max (Mbit/s)',
                        hintText: 'illimité',
                      ),
                    ),
                  ),
                ],
              ),
              gap(),
              Text('Priorité : $_priority', style: t.textTheme.labelLarge),
              Slider(
                value: _priority.toDouble(),
                min: 1,
                max: 8,
                divisions: 7,
                label: '$_priority',
                onChanged: (v) => setState(() => _priority = v.round()),
              ),
              Text(
                '1 = servi en premier, 8 = servi en dernier',
                style: t.textTheme.bodySmall,
              ),
              gap(),
              TextField(
                controller: _quota,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Quota mensuel (Go)',
                  hintText: 'sans quota',
                ),
              ),
              gap(),
              DropdownButtonFormField<QuotaAction>(
                initialValue: _action,
                decoration: const InputDecoration(
                  labelText: 'Quand le quota est dépassé',
                ),
                items: [
                  for (final a in QuotaAction.values)
                    DropdownMenuItem(value: a, child: Text(a.label)),
                ],
                onChanged: (v) => setState(() => _action = v ?? _action),
              ),
              gap(),
              TextField(
                controller: _share,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Part fixe de l’abonnement (%)',
                  helperText: 'Utilisée si la répartition est « parts fixes »',
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(color: t.colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (_e != null)
          TextButton(
            onPressed: () async {
              final cubit = context.read<NetCubit>();
              final ok = await confirm(
                context,
                title: 'Supprimer ${_e.name} ?',
                message:
                    'Le sous-réseau et ses réglages seront supprimés. '
                    'L’historique de consommation est conservé.',
                action: 'Supprimer',
                danger: true,
              );
              if (!ok) return;
              await cubit.deleteSubnet(_e);
              if (context.mounted) Navigator.pop(context);
            },
            child: Text(
              'Supprimer',
              style: TextStyle(color: t.colorScheme.error),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Enregistrer')),
      ],
    );
  }
}
