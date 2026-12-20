import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/shaper.dart';
import 'package:netconfig/net/net_tools.dart';
import 'package:netconfig/ui/common.dart';
import 'package:netconfig/ui/device_sheet.dart';
import 'package:netconfig/ui/shell.dart';

class ConnectorsPage extends StatelessWidget {
  const ConnectorsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<NetCubit, NetState>(
      builder: (context, s) {
        final list = s.data.connectors;
        return PageFrame(
          title: 'Connecteurs',
          subtitle: 'Accès aux routeurs, passerelles et antennes',
          actions: [
            FilledButton.icon(
              onPressed: s.demo ? null : () => ConnectorDialog.show(context),
              icon: const Icon(Icons.add),
              label: const Text('Ajouter'),
            ),
          ],
          child: list.isEmpty
              ? const EmptyState(
                  icon: Icons.cable,
                  title: 'Aucun connecteur',
                  message:
                      'Un connecteur donne à netconfig l’accès à un '
                      'équipement : lecture de la configuration et de la '
                      'consommation, limites de débit et priorités. Après un '
                      'scan, la fiche de chaque routeur ou antenne reconnu '
                      'propose le connecteur adapté.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) =>
                      _ConnectorCard(c: list[i], error: s.status[list[i].id]),
                ),
        );
      },
    );
  }
}

class _ConnectorCard extends StatelessWidget {
  const _ConnectorCard({required this.c, this.error});
  final Connector c;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<NetCubit>();
    final t = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(connectorIcon(c.type), color: t.colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.name, style: t.textTheme.titleMedium),
                      Text(
                        [
                          c.type.label,
                          if (c.host.isNotEmpty) c.host,
                        ].join(' · '),
                        style: t.textTheme.bodySmall?.copyWith(
                          color: t.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Modifier',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => ConnectorDialog.show(context, existing: c),
                ),
                IconButton(
                  tooltip: 'Supprimer',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final ok = await confirm(
                      context,
                      title: 'Supprimer ${c.name} ?',
                      message:
                          'Les identifiants enregistrés seront effacés. Les '
                          'limites déjà appliquées sur l’équipement y '
                          'restent : retirez-les d’abord si nécessaire.',
                      action: 'Supprimer',
                      danger: true,
                    );
                    if (ok) await cubit.deleteConnector(c);
                  },
                ),
              ],
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  error!.split('\n').first,
                  style: TextStyle(color: t.colorScheme.error),
                ),
              ),
            if (c.type == ConnectorType.mikrotik && !c.tls)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'HTTP sans chiffrement : le mot de passe circule en clair '
                  'sur le réseau.',
                  style: TextStyle(color: t.colorScheme.error),
                ),
              ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.check_circle_outline, size: 18),
                  label: const Text('Tester'),
                  onPressed: () async {
                    final info = await runWithProgress(
                      context,
                      'Connexion à ${c.name}…',
                      () => cubit.test(c),
                    );
                    if (info == null || !context.mounted) return;
                    await showText(
                      context,
                      title: c.name,
                      text: info.entries
                          .map((e) => '${e.key.padRight(14)} ${e.value}')
                          .join('\n'),
                    );
                  },
                ),
                if (c.type != ConnectorType.web)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.group_add_outlined, size: 18),
                    label: const Text('Importer les clients'),
                    onPressed: () async {
                      final n = await runWithProgress(
                        context,
                        'Lecture des clients de ${c.name}…',
                        () => cubit.importClients(c),
                      );
                      if (n != null && context.mounted) {
                        toast(context, '$n nouvel(s) appareil(s) ajouté(s)');
                      }
                    },
                  ),
                if (c.type == ConnectorType.mikrotik || c.type.usesInterfaces)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.description_outlined, size: 18),
                    label: const Text('Configuration'),
                    onPressed: () async {
                      final text = await runWithProgress(
                        context,
                        'Lecture de la configuration…',
                        () => cubit.configOf(c),
                      );
                      if (text != null && context.mounted) {
                        await showText(
                          context,
                          title: 'Configuration de ${c.name}',
                          text: text,
                        );
                      }
                    },
                  ),
                if (c.webUrl != null)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('Interface web'),
                    onPressed: () => openWeb(context, c.webUrl!),
                  ),
                if (c.type.canShape && c.applied.isNotEmpty)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.layers_clear_outlined, size: 18),
                    label: const Text('Retirer les limites'),
                    onPressed: () async {
                      final ok = await confirm(
                        context,
                        title: 'Retirer les limites ?',
                        message:
                            'Les règles installées par netconfig sur '
                            '${c.name} seront supprimées. La mesure de '
                            'consommation s’arrêtera aussi.',
                        action: 'Retirer',
                      );
                      if (!ok || !context.mounted) return;
                      await runWithProgress(
                        context,
                        'Retrait des limites…',
                        () => cubit.removeLimits(c),
                      );
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class ConnectorDialog extends StatefulWidget {
  const ConnectorDialog({this.existing, this.preset, super.key});
  final Connector? existing;
  final Connector? preset;

  static Future<void> show(
    BuildContext context, {
    Connector? existing,
    Connector? preset,
  }) => showDialog<void>(
    context: context,
    builder: (_) => BlocProvider.value(
      value: context.read<NetCubit>(),
      child: ConnectorDialog(existing: existing, preset: preset),
    ),
  );

  @override
  State<ConnectorDialog> createState() => _ConnectorDialogState();
}

class _ConnectorDialogState extends State<ConnectorDialog> {
  late final Connector _src =
      widget.existing ??
      widget.preset ??
      Connector(id: newId(), name: '', type: ConnectorType.mikrotik);
  late ConnectorType _type = _src.type;
  late bool _tls = _src.tls;
  late bool _selfSigned = _src.allowSelfSigned;
  late bool _forgetKey = false;
  late final _name = TextEditingController(text: _src.name);
  late final _host = TextEditingController(text: _src.host);
  late final _port = TextEditingController(text: _src.port?.toString() ?? '');
  late final _user = TextEditingController(text: _src.username);
  late final _pass = TextEditingController(text: _src.password);
  late final _lan = TextEditingController(text: _src.lanIf);
  late final _wan = TextEditingController(text: _src.wanIf);
  late final _down = TextEditingController(
    text: _src.linkDownKbps?.toString() ?? '',
  );
  late final _up = TextEditingController(
    text: _src.linkUpKbps?.toString() ?? '',
  );
  String? _error;

  @override
  void dispose() {
    for (final c in [
      _name,
      _host,
      _port,
      _user,
      _pass,
      _lan,
      _wan,
      _down,
      _up,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final host = _host.text.trim();
    final port = parseInt(_port.text);
    String? error;
    if (_name.text.trim().isEmpty) {
      error = 'Donnez un nom au connecteur.';
    } else if (_type != ConnectorType.linuxLocal && !isValidTarget(host)) {
      error = 'Adresse de l’équipement invalide.';
    } else if (_port.text.trim().isNotEmpty &&
        (port == null || port < 1 || port > 65535)) {
      error = 'Port invalide.';
    } else if (_type.usesInterfaces) {
      final ifs = [
        ..._lan.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty),
        if (_wan.text.trim().isNotEmpty) _wan.text.trim(),
      ];
      final bad = ifs.where((i) => !ShaperPlan.isValidIface(i)).firstOrNull;
      if (bad != null) error = 'Nom d’interface invalide : $bad';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    _src
      ..name = _name.text.trim()
      ..type = _type
      ..host = host
      ..port = port
      ..username = _user.text.trim()
      ..password = _pass.text
      ..tls = _tls
      ..allowSelfSigned = _selfSigned
      ..lanIf = _lan.text.trim()
      ..wanIf = _wan.text.trim()
      ..linkDownKbps = parseInt(_down.text)
      ..linkUpKbps = parseInt(_up.text);
    if (_forgetKey) _src.hostKey = null;
    await context.read<NetCubit>().saveConnector(_src);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final ssh = _type == ConnectorType.linuxSsh || _type == ConnectorType.airos;
    final https =
        _type == ConnectorType.omada ||
        (_type == ConnectorType.mikrotik && _tls);
    Widget gap() => const SizedBox(height: 12);
    return AlertDialog(
      title: Text(widget.existing == null ? 'Nouveau connecteur' : 'Modifier'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<ConnectorType>(
                initialValue: _type,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Type'),
                items: [
                  for (final ty in ConnectorType.values)
                    if (ty != ConnectorType.linuxLocal || Platform.isLinux)
                      DropdownMenuItem(value: ty, child: Text(ty.label)),
                ],
                onChanged: (v) => setState(() => _type = v ?? _type),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text(_type.hint, style: t.textTheme.bodySmall),
              ),
              gap(),
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Nom'),
              ),
              if (_type != ConnectorType.linuxLocal) ...[
                gap(),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _host,
                        decoration: const InputDecoration(
                          labelText: 'Adresse',
                          hintText: '192.168.1.1',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _port,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Port'),
                      ),
                    ),
                  ],
                ),
              ],
              if (_type.needsLogin) ...[
                gap(),
                TextField(
                  controller: _user,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Utilisateur',
                    hintText: _type == ConnectorType.linuxSsh ? 'root' : null,
                  ),
                ),
                gap(),
                TextField(
                  controller: _pass,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'Mot de passe'),
                ),
              ],
              if (_type == ConnectorType.mikrotik)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Connexion chiffrée (HTTPS)'),
                  subtitle: _tls
                      ? null
                      : Text(
                          'Sans HTTPS, le mot de passe circule en clair.',
                          style: TextStyle(color: t.colorScheme.error),
                        ),
                  value: _tls,
                  onChanged: (v) => setState(() => _tls = v),
                ),
              if (https)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Accepter un certificat auto-signé'),
                  subtitle: const Text(
                    'À n’activer que sur un réseau de confiance : '
                    'l’identité de l’équipement n’est alors plus vérifiée.',
                  ),
                  value: _selfSigned,
                  onChanged: (v) => setState(() => _selfSigned = v),
                ),
              if (ssh && _src.hostKey != null)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Oublier la clé SSH mémorisée'),
                  subtitle: Text(_src.hostKey!),
                  value: _forgetKey,
                  onChanged: (v) => setState(() => _forgetKey = v ?? false),
                ),
              if (_type.usesInterfaces) ...[
                gap(),
                TextField(
                  controller: _lan,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Interface(s) LAN',
                    hintText: 'br-lan ou eth1, eth1.20',
                  ),
                ),
                gap(),
                TextField(
                  controller: _wan,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Interface WAN',
                    hintText: 'eth0',
                  ),
                ),
                gap(),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _down,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Débit ↓ du lien (kbit/s)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _up,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Débit ↑ du lien (kbit/s)',
                        ),
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6, left: 4),
                  child: Text(
                    'Le débit réel du lien est nécessaire pour que les '
                    'priorités entre sous-réseaux aient un effet.',
                    style: t.textTheme.bodySmall,
                  ),
                ),
              ],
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
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Enregistrer')),
      ],
    );
  }
}
