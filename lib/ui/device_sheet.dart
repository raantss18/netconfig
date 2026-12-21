import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/geo.dart';
import 'package:netconfig/core/groups.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/net/net_tools.dart';
import 'package:netconfig/ui/common.dart';
import 'package:netconfig/ui/connectors_page.dart';
import 'package:netconfig/ui/groups_ui.dart';
import 'package:netconfig/ui/map_view.dart';
import 'package:netconfig/ui/message_dialog.dart';
import 'package:netconfig/ui/speed_page.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the device's own web interface in the browser.
Future<void> openWeb(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) return;
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) toast(context, "Impossible d'ouvrir $url");
}

class DeviceSheet extends StatefulWidget {
  const DeviceSheet({required this.device, super.key});
  final Device device;

  static Future<void> show(BuildContext context, Device d) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 640),
        builder: (_) => BlocProvider.value(
          value: context.read<NetCubit>(),
          child: DeviceSheet(device: d),
        ),
      );

  @override
  State<DeviceSheet> createState() => _DeviceSheetState();
}

class _DeviceSheetState extends State<DeviceSheet> {
  late final _name = TextEditingController(text: widget.device.name);
  late final _notes = TextEditingController(text: widget.device.notes);

  Device get d => widget.device;

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    d
      ..name = _name.text.trim()
      ..notes = _notes.text.trim();
    await context.read<NetCubit>().saveDevice(d);
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<NetCubit, NetState>(
      builder: (context, s) {
        final cubit = context.read<NetCubit>();
        final t = Theme.of(context);
        final subnet = s.subnetOf(d.ip);
        final suggested = ConnectorType.values
            .where((c) => c.name == d.extra[NetCubit.suggestedKey])
            .firstOrNull;
        final connector = s.data.connectors
            .where((c) => c.host == d.ip)
            .firstOrNull;
        final hasWeb = d.ports.contains(80) || d.ports.contains(443);
        final parents = s.data.devices
            .where((o) => o.id != d.id && o.kind.isInfra)
            .toList();
        final details = <(String, String)>[
          ('Adresse IP', d.ip),
          if (d.mac.isNotEmpty) ('Adresse MAC', d.mac),
          if (d.vendor.isNotEmpty) ('Constructeur', d.vendor),
          if (d.hostname.isNotEmpty) ('Nom d’hôte', d.hostname),
          ('Sous-réseau', subnet == null ? '—' : subnet.name),
          ('État', d.online ? 'En ligne' : 'Hors ligne'),
          if (d.latencyMs != null)
            ('Latence', '${d.latencyMs!.toStringAsFixed(1)} ms'),
          if (d.ports.isNotEmpty)
            (
              'Ports ouverts',
              d.ports
                  .map(
                    (p) => commonPorts[p] == null
                        ? '$p'
                        : '$p (${commonPorts[p]})',
                  )
                  .join(', '),
            ),
          for (final e in d.extra.entries)
            if (!e.key.startsWith('_')) (e.key, e.value),
        ];
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            20 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    kindIcon(d.kind),
                    size: 30,
                    color: t.colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(d.label, style: t.textTheme.titleLarge)),
                  IconButton(
                    tooltip: 'Supprimer',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      final ok = await confirm(
                        context,
                        title: 'Supprimer ${d.label} ?',
                        message:
                            'L’appareil sera retiré de l’arborescence. Il '
                            'réapparaîtra au prochain scan s’il est en ligne.',
                        action: 'Supprimer',
                        danger: true,
                      );
                      if (!ok || !context.mounted) return;
                      await cubit.deleteDevice(d);
                      if (context.mounted) Navigator.pop(context);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.network_ping, size: 18),
                    label: const Text('Ping'),
                    onPressed: () => ConsoleDialog.show(
                      context,
                      'Ping ${d.ip}',
                      pingStream(d.ip),
                    ),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.route, size: 18),
                    label: const Text('Tracer la route'),
                    onPressed: () => ConsoleDialog.show(
                      context,
                      'Route vers ${d.ip}',
                      traceroute(d.ip).map(formatHop),
                    ),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.fingerprint, size: 18),
                    label: const Text('Reconnaître'),
                    onPressed: s.busy != null || s.demo
                        ? null
                        : () => unawaited(cubit.identify(d)),
                  ),
                  if (hasWeb)
                    ActionChip(
                      avatar: const Icon(Icons.open_in_new, size: 18),
                      label: const Text('Configuration web'),
                      onPressed: () => openWeb(
                        context,
                        '${d.ports.contains(80) ? 'http' : 'https'}://${d.ip}',
                      ),
                    ),
                  ActionChip(
                    key: const ValueKey('device-speed'),
                    avatar: const Icon(Icons.speed, size: 18),
                    label: const Text('Tester le débit'),
                    onPressed: () => SpeedTestDialog.show(context, d),
                  ),
                  ActionChip(
                    key: const ValueKey('device-message'),
                    avatar: const Icon(Icons.message_outlined, size: 18),
                    label: const Text('Envoyer un message'),
                    onPressed: s.busy != null
                        ? null
                        : () => MessageDialog.show(
                            context,
                            MessageTarget.device(d),
                          ),
                  ),
                ],
              ),
              if (suggested != null && connector == null && !s.demo) ...[
                const SizedBox(height: 14),
                Card(
                  color: t.colorScheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Gérable par netconfig — ${suggested.label}',
                          style: t.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        Text(suggested.hint),
                        const SizedBox(height: 8),
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.cable),
                          label: const Text('Configurer le connecteur'),
                          onPressed: () => ConnectorDialog.show(
                            context,
                            preset: Connector(
                              id: newId(),
                              name: d.label,
                              type: suggested,
                              host: d.ip,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              for (final (k, v) in details)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 130,
                        child: Text(
                          k,
                          style: t.textTheme.bodySmall?.copyWith(
                            color: t.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Expanded(child: SelectableText(v)),
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              _position(context, cubit),
              const SizedBox(height: 14),
              LatestMeasurements(device: d),
              const Divider(height: 28),
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Nom'),
                onSubmitted: (_) => _save(),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<DeviceKind>(
                initialValue: d.kind,
                decoration: const InputDecoration(labelText: 'Type'),
                items: [
                  for (final k in DeviceKind.values)
                    DropdownMenuItem(value: k, child: Text(k.label)),
                ],
                onChanged: (k) {
                  if (k == null) return;
                  d
                    ..kind = k
                    ..autoKind = false;
                  unawaited(_save());
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: parents.any((p) => p.id == d.parentId)
                    ? d.parentId
                    : null,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Relié à (routeur, antenne, point d’accès)',
                ),
                items: [
                  const DropdownMenuItem(child: Text('Automatique')),
                  for (final p in parents)
                    DropdownMenuItem(
                      value: p.id,
                      child: Text('${p.label} · ${p.ip}'),
                    ),
                ],
                onChanged: (id) {
                  d.parentId = id;
                  unawaited(_save());
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _notes,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Notes'),
              ),
              const SizedBox(height: 18),
              Text('Groupes', style: t.textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in sortedGroups(s.data.groups))
                    FilterChip(
                      key: ValueKey('sheet-group-${g.id}'),
                      avatar: Icon(
                        groupIcon(g.kind),
                        size: 18,
                        color: groupColor(g),
                      ),
                      label: Text(g.name),
                      selected: g.contains(d.id),
                      onSelected: (on) {
                        final ids = {for (final o in s.groupsOf(d)) o.id};
                        if (on) {
                          ids.add(g.id);
                        } else {
                          ids.remove(g.id);
                        }
                        unawaited(cubit.setGroupsOf(d, ids));
                      },
                    ),
                  if (validateGroupCount(s.data.groups.length) == null)
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 18),
                      label: const Text('Nouveau groupe…'),
                      onPressed: () =>
                          GroupDialog.show(context, members: {d.id}),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Un groupe sert à trier et filtrer : il ne change ni la '
                'configuration ni l’adresse IP de l’appareil.',
                style: t.textTheme.bodySmall?.copyWith(
                  color: t.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () async {
                    await _save();
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: const Text('Enregistrer'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

extension on _DeviceSheetState {
  /// « Position » section: where the device stands, and how it is known.
  Widget _position(BuildContext context, NetCubit cubit) {
    final t = Theme.of(context);
    final p = d.position;
    final muted = t.textTheme.bodySmall?.copyWith(
      color: t.colorScheme.onSurfaceVariant,
    );
    final coords = p == null
        ? ''
        : '${p.at.lat.toStringAsFixed(6)}, ${p.at.lon.toStringAsFixed(6)}';
    final rows = <(String, String)>[
      if (p != null) ...[
        (
          'Source',
          p.sketch
              ? 'Placée à la main sur le fond schématique'
              : p.source.label,
        ),
        ('Coordonnées', coords),
        if (p.altM != null) ('Altitude', '${formatAltitudeInput(p.altM)} m'),
        (
          'Précision',
          p.sketch
              ? 'approximative (fond schématique)'
              : p.accuracyM == null
              ? 'non indiquée'
              : '± ${formatDistance(p.accuracyM!)}',
        ),
        if (p.updated != null) ('Date', _date(p.updated!)),
      ],
    ];
    return Column(
      key: const ValueKey('sheet-position'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Position', style: t.textTheme.titleSmall),
        const SizedBox(height: 6),
        if (p == null)
          Text('Non placé sur la carte.', style: muted)
        else
          for (final (k, v) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 130, child: Text(k, style: muted)),
                  Expanded(child: SelectableText(v)),
                ],
              ),
            ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ActionChip(
              avatar: const Icon(Icons.edit_location_alt_outlined, size: 18),
              label: const Text('Saisir des coordonnées'),
              onPressed: () => CoordinatesDialog.show(context, d),
            ),
            if (p != null) ...[
              ActionChip(
                avatar: const Icon(Icons.copy, size: 18),
                label: const Text('Copier'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: coords));
                  if (context.mounted) toast(context, 'Coordonnées copiées');
                },
              ),
              ActionChip(
                avatar: const Icon(Icons.location_off_outlined, size: 18),
                label: const Text('Retirer la position'),
                onPressed: () async {
                  final ok = await confirm(
                    context,
                    title: 'Retirer la position de ${d.label} ?',
                    message:
                        'L’appareil ne sera plus placé sur la carte (il peut '
                        'y rester en position estimée).',
                    action: 'Retirer',
                  );
                  if (ok) await cubit.clearPosition(d);
                },
              ),
            ],
          ],
        ),
      ],
    );
  }

  static String _date(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    final l = t.toLocal();
    return '${two(l.day)}/${two(l.month)}/${l.year} ${two(l.hour)}:'
        '${two(l.minute)}';
  }
}

String formatHop(Hop h) {
  final n = h.ttl.toString().padLeft(2);
  if (h.ip == null) return '$n  *';
  final ms = h.ms == null ? '' : '  ${h.ms!.toStringAsFixed(1)} ms';
  return '$n  ${h.ip}$ms${h.reached ? '  ✓ destination' : ''}';
}
