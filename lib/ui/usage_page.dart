import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/accounting.dart';
import 'package:netconfig/core/groups.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/ui/common.dart';
import 'package:netconfig/ui/groups_ui.dart';
import 'package:netconfig/ui/shell.dart';

String _date(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

class UsagePage extends StatelessWidget {
  const UsagePage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<NetCubit, NetState>(
      builder: (context, s) {
        final t = Theme.of(context);
        final plan = s.data.plan;
        final subs = s.data.subnets;
        final period = s.period;
        final usage = s.usage;
        final prev = s.data.ledger.between(
          period.previous.start,
          period.previous.end,
        );
        final total = subs.fold<int>(
          0,
          (n, x) => n + (usage[x.id]?.total ?? 0),
        );
        final prevTotal = subs.fold<int>(
          0,
          (n, x) => n + (prev[x.id]?.total ?? 0),
        );
        final costs = splitCost(plan, subs, usage);
        final measured = s.data.ledger.days.isNotEmpty;
        final muted = t.colorScheme.onSurfaceVariant;

        Widget stat(String label, String value, [String? sub]) => Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: t.textTheme.labelMedium),
                const SizedBox(height: 4),
                Text(value, style: t.textTheme.headlineSmall),
                if (sub != null)
                  Text(
                    sub,
                    style: t.textTheme.bodySmall?.copyWith(color: muted),
                  ),
              ],
            ),
          ),
        );

        return PageFrame(
          title: 'Consommation',
          subtitle:
              'Période du ${_date(period.start)} au '
              '${_date(period.end.subtract(const Duration(days: 1)))}',
          actions: [
            OutlinedButton.icon(
              onPressed: s.demo ? null : () => PlanDialog.show(context),
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('Abonnement'),
            ),
          ],
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              LayoutBuilder(
                builder: (context, c) {
                  final cols = c.maxWidth > 620 ? 3 : 1;
                  final w = (c.maxWidth - (cols - 1) * 10) / cols;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      SizedBox(
                        width: w,
                        child: stat(
                          'Consommé sur la période',
                          formatBytes(total),
                          plan.capGb == null
                              ? 'Période précédente : ${formatBytes(prevTotal)}'
                              : 'sur ${formatBytes(plan.capGb! * gigabyte)} '
                                    'inclus',
                        ),
                      ),
                      SizedBox(
                        width: w,
                        child: stat(
                          'Abonnement mensuel',
                          formatMoney(plan.monthlyCost, plan.currency),
                          plan.split.label,
                        ),
                      ),
                      SizedBox(
                        width: w,
                        child: stat(
                          'Coût par Go consommé',
                          total == 0
                              ? '—'
                              : formatMoney(
                                  plan.monthlyCost / (total / gigabyte),
                                  plan.currency,
                                ),
                          '${period.days} jours dans la période',
                        ),
                      ),
                    ],
                  );
                },
              ),
              if (!measured)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Card(
                    color: t.colorScheme.secondaryContainer,
                    child: const Padding(
                      padding: EdgeInsets.all(14),
                      child: Text(
                        'Aucune mesure pour l’instant. La consommation est '
                        'relevée auprès d’un connecteur (MikroTik, passerelle '
                        'Linux / OpenWrt ou Omada) pendant que netconfig est '
                        'ouvert, après application des limites.',
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 18),
              Text('Par sous-réseau', style: t.textTheme.titleMedium),
              const SizedBox(height: 8),
              if (subs.isEmpty)
                Text(
                  'Aucun sous-réseau défini.',
                  style: TextStyle(color: muted),
                )
              else
                Card(
                  child: Column(
                    children: [
                      for (var i = 0; i < subs.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        _SubnetLine(
                          sub: subs[i],
                          color: subnetColor(i),
                          used: usage[subs[i].id] ?? const Traffic(),
                          before: prev[subs[i].id] ?? const Traffic(),
                          share: total == 0
                              ? 0
                              : (usage[subs[i].id]?.total ?? 0) / total,
                          cost: costs[subs[i].id] ?? 0,
                          currency: plan.currency,
                        ),
                      ],
                      if (costs[''] != null) ...[
                        const Divider(height: 1),
                        ListTile(
                          dense: true,
                          title: const Text('Part non attribuée'),
                          trailing: Text(
                            formatMoney(costs['']!, plan.currency),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              if (s.data.groups.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text('Groupes', style: t.textTheme.titleMedium),
                const SizedBox(height: 8),
                _GroupsCard(state: s),
              ],
              const SizedBox(height: 18),
              Text(
                'Historique — 30 derniers jours',
                style: t.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
                  child: Column(
                    children: [
                      SizedBox(
                        height: 180,
                        child: CustomPaint(
                          size: Size.infinite,
                          painter: _HistoryPainter(
                            ledger: s.data.ledger,
                            subnets: subs,
                            axis: muted,
                            grid: t.colorScheme.outlineVariant,
                            textStyle: t.textTheme.labelSmall!,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 14,
                        runSpacing: 4,
                        children: [
                          for (var i = 0; i < subs.length; i++)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: subnetColor(i),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  subs[i].name,
                                  style: t.textTheme.labelMedium,
                                ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Groups with their members and subnets. No byte count: the counters are
/// per subnet, so nothing here enters the totals or the cost split.
class _GroupsCard extends StatelessWidget {
  const _GroupsCard({required this.state});
  final NetState state;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.colorScheme.onSurfaceVariant;
    final devices = state.data.devices;
    final groups = sortedGroups(state.data.groups);
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < groups.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            Builder(
              builder: (context) {
                final g = groups[i];
                final members = devices.where((d) => g.contains(d.id));
                final online = members.where((d) => d.online).length;
                final subs = subnetsOfGroup(g, devices, state.data.subnets);
                return ListTile(
                  dense: true,
                  leading: Icon(groupIcon(g.kind), color: groupColor(g)),
                  title: Text(g.name),
                  subtitle: Text(
                    [
                      '${members.length} appareil(s) · $online en ligne',
                      if (subs.isNotEmpty)
                        'Sous-réseaux : ${subs.map((x) => x.name).join(', ')}',
                    ].join(' · '),
                  ),
                );
              },
            ),
          ],
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              'Consommation par appareil pas encore mesurée : les compteurs '
              'actuels sont par sous-réseau.',
              style: t.textTheme.bodySmall?.copyWith(color: muted),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubnetLine extends StatelessWidget {
  const _SubnetLine({
    required this.sub,
    required this.color,
    required this.used,
    required this.before,
    required this.share,
    required this.cost,
    required this.currency,
  });
  final Subnet sub;
  final Color color;
  final Traffic used;
  final Traffic before;
  final double share;
  final double cost;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: Text(sub.name, style: t.textTheme.titleSmall)),
              Text(
                '${formatBytes(used.total)} · ${(share * 100).round()} %',
                style: t.textTheme.bodyMedium,
              ),
              const SizedBox(width: 14),
              SizedBox(
                width: 110,
                child: Text(
                  formatMoney(cost, currency),
                  textAlign: TextAlign.end,
                  style: t.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: share.clamp(0, 1).toDouble(),
              minHeight: 6,
              color: color,
            ),
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Reçu ${formatBytes(used.down)} · envoyé ${formatBytes(used.up)} '
              '· période précédente : ${formatBytes(before.total)}',
              style: t.textTheme.bodySmall?.copyWith(color: muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// Stacked daily bars, one colour per subnet.
class _HistoryPainter extends CustomPainter {
  _HistoryPainter({
    required this.ledger,
    required this.subnets,
    required this.axis,
    required this.grid,
    required this.textStyle,
  });
  final TextStyle textStyle;
  final UsageLedger ledger;
  final List<Subnet> subnets;
  final Color axis;
  final Color grid;

  static const _days = 30;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 52.0;
    const bottom = 18.0;
    final h = size.height - bottom;
    final w = size.width - left;
    final today = DateTime.now();
    final days = [
      for (var i = _days - 1; i >= 0; i--) today.subtract(Duration(days: i)),
    ];
    var max = 0;
    for (final d in days) {
      final sum = subnets.fold<int>(
        0,
        (n, s) => n + ledger.onDay(s.id, d).total,
      );
      if (sum > max) max = sum;
    }
    void label(String text, Offset at, {bool right = false}) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: textStyle.copyWith(color: axis, fontSize: 10.5),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, right ? at - Offset(tp.width, tp.height / 2) : at);
    }

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 2; i++) {
      final y = h - h * i / 2;
      canvas.drawLine(Offset(left, y), Offset(size.width, y), gridPaint);
      if (max > 0) {
        label(formatBytes(max * i / 2), Offset(left - 6, y), right: true);
      }
    }
    final slot = w / _days;
    final bar = (slot * 0.68).clamp(2.0, 22.0);
    for (var i = 0; i < days.length; i++) {
      final x = left + i * slot + (slot - bar) / 2;
      var y = h;
      for (var k = 0; k < subnets.length; k++) {
        final v = ledger.onDay(subnets[k].id, days[i]).total;
        if (v == 0 || max == 0) continue;
        final bh = h * v / max;
        canvas.drawRect(
          Rect.fromLTWH(x, y - bh, bar, bh),
          Paint()..color = subnetColor(k),
        );
        y -= bh;
      }
      if (i % 7 == 0 || i == days.length - 1) {
        label(_date(days[i]), Offset(x - 8, h + 4));
      }
    }
  }

  @override
  bool shouldRepaint(_HistoryPainter old) => true;
}

class PlanDialog extends StatefulWidget {
  const PlanDialog({super.key});

  static Future<void> show(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => BlocProvider.value(
      value: context.read<NetCubit>(),
      child: const PlanDialog(),
    ),
  );

  @override
  State<PlanDialog> createState() => _PlanDialogState();
}

class _PlanDialogState extends State<PlanDialog> {
  late final Plan _p = context.read<NetCubit>().state.data.plan;
  late final _cost = TextEditingController(
    text: _p.monthlyCost == 0 ? '' : _p.monthlyCost.toStringAsFixed(0),
  );
  late final _cur = TextEditingController(text: _p.currency);
  late final _cap = TextEditingController(
    text: _p.capGb?.toStringAsFixed(0) ?? '',
  );
  late final _day = TextEditingController(text: '${_p.billingDay}');
  late final _throttle = TextEditingController(text: '${_p.throttleKbps}');
  late CostSplit _split = _p.split;
  String? _error;

  @override
  void dispose() {
    for (final c in [_cost, _cur, _cap, _day, _throttle]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final cost = parseDouble(_cost.text) ?? 0;
    final cap = parseDouble(_cap.text);
    final day = parseInt(_day.text);
    final throttle = parseInt(_throttle.text);
    String? error;
    if (cost < 0 || (cap != null && cap <= 0)) {
      error = 'Montant ou volume invalide.';
    } else if (day == null || day < 1 || day > 28) {
      error = 'Le jour de facturation doit être entre 1 et 28.';
    } else if (throttle == null || throttle < 8 || throttle > 1000000) {
      error = 'Débit bridé invalide (8 kbit/s minimum).';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final cur = _cur.text.trim();
    _p
      ..monthlyCost = cost
      ..currency = cur.isEmpty ? 'Ar' : cur
      ..capGb = cap
      ..billingDay = day!
      ..throttleKbps = throttle!
      ..split = _split;
    await context.read<NetCubit>().savePlan();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    Widget gap() => const SizedBox(height: 12);
    return AlertDialog(
      title: const Text('Abonnement Internet'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _cost,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Coût mensuel',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _cur,
                      decoration: const InputDecoration(labelText: 'Devise'),
                    ),
                  ),
                ],
              ),
              gap(),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _cap,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Volume inclus (Go)',
                        hintText: 'illimité',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _day,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Jour de facturation',
                      ),
                    ),
                  ),
                ],
              ),
              gap(),
              DropdownButtonFormField<CostSplit>(
                initialValue: _split,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Répartition du coût entre sous-réseaux',
                ),
                items: [
                  for (final c in CostSplit.values)
                    DropdownMenuItem(value: c, child: Text(c.label)),
                ],
                onChanged: (v) => setState(() => _split = v ?? _split),
              ),
              gap(),
              TextField(
                controller: _throttle,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Débit après dépassement de quota (kbit/s)',
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Enregistrer')),
      ],
    );
  }
}
