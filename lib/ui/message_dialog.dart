import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/text.dart';
import 'package:netconfig/ui/common.dart';

IconData deliveryIcon(DeliveryStatus s) => switch (s) {
  DeliveryStatus.sent => Icons.check_circle_outline,
  DeliveryStatus.failed => Icons.error_outline,
  DeliveryStatus.skipped => Icons.remove_circle_outline,
  DeliveryStatus.simulated => Icons.science_outlined,
};

IconData channelIcon(MessageChannel c) => switch (c) {
  MessageChannel.local => Icons.laptop,
  MessageChannel.sshDesktop => Icons.terminal,
  MessageChannel.peer => Icons.devices,
  MessageChannel.portal => Icons.web,
  MessageChannel.none => Icons.block,
};

/// Writes and sends a message to a device, a subnet or a group.
class MessageDialog extends StatefulWidget {
  const MessageDialog({required this.target, super.key});
  final MessageTarget target;

  static Future<void> show(BuildContext context, MessageTarget target) =>
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => BlocProvider.value(
          value: context.read<NetCubit>(),
          child: MessageDialog(target: target),
        ),
      );

  @override
  State<MessageDialog> createState() => _MessageDialogState();
}

class _MessageDialogState extends State<MessageDialog> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  MessageUrgency _urgency = MessageUrgency.normal;
  bool _sending = false;
  NetMessage? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    _title.addListener(_changed);
    _body.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  String get _cleanTitle => MessageText.cleanTitle(_title.text);
  String get _cleanBody => MessageText.cleanBody(_body.text);

  Future<void> _send(List<PlannedDelivery> plan) async {
    final cubit = context.read<NetCubit>();
    final n = plan.where((p) => p.reachable).length;
    final ok = await confirm(
      context,
      title: 'Envoyer le message ?',
      message:
          '« $_cleanTitle » sera envoyé à $n appareil(s) joignable(s)'
          '${cubit.state.demo ? ' (simulation)' : ''}.',
      action: 'Envoyer',
    );
    if (!ok || !mounted) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final m = await cubit.sendMessage(
        target: widget.target,
        title: _title.text,
        body: _body.text,
        urgency: _urgency,
      );
      if (!mounted) return;
      setState(() {
        _sending = false;
        _result = m;
        if (m == null) _error = 'Une autre tâche est en cours.';
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e is ArgumentError ? '${e.message}' : '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<NetCubit, NetState>(
      builder: (context, s) {
        final cubit = context.read<NetCubit>();
        final t = Theme.of(context);
        final result = _result;
        final Widget content;
        final List<Widget> actions;
        if (result != null) {
          content = _Results(message: result);
          actions = [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Fermer'),
            ),
          ];
        } else if (_sending) {
          content = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.busy ?? 'Envoi du message…'),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: s.progress),
            ],
          );
          actions = [
            TextButton.icon(
              onPressed: cubit.cancelMessage,
              icon: const Icon(Icons.stop),
              label: const Text('Arrêter'),
            ),
          ];
        } else {
          final plan = cubit.planDelivery(widget.target);
          final titleError = _title.text.isEmpty
              ? null
              : MessageText.validateTitle(_cleanTitle);
          final bodyError = MessageText.validateBody(_cleanBody);
          final valid = MessageText.validate(_cleanTitle, _cleanBody) == null;
          final reachable = plan.any((p) => p.reachable);
          content = SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (s.demo)
                  Card(
                    color: t.colorScheme.tertiaryContainer,
                    child: const Padding(
                      padding: EdgeInsets.all(10),
                      child: Text('Démo : l’envoi sera simulé.'),
                    ),
                  ),
                if (s.demo) const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('message-title'),
                  controller: _title,
                  maxLengthEnforcement: MaxLengthEnforcement.none,
                  decoration: InputDecoration(
                    labelText: 'Titre',
                    counterText:
                        '${runeLength(_cleanTitle)} / ${MessageText.titleMax}',
                    errorText: titleError,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('message-body'),
                  controller: _body,
                  minLines: 3,
                  maxLines: 8,
                  maxLengthEnforcement: MaxLengthEnforcement.none,
                  decoration: InputDecoration(
                    labelText: 'Message',
                    alignLabelWithHint: true,
                    counterText:
                        '${runeLength(_cleanBody)} / ${MessageText.bodyMax}',
                    errorText: bodyError,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Text('Urgence'),
                    const SizedBox(width: 12),
                    Flexible(
                      child: SegmentedButton<MessageUrgency>(
                        showSelectedIcon: false,
                        segments: [
                          for (final u in MessageUrgency.values)
                            ButtonSegment(value: u, label: Text(u.label)),
                        ],
                        selected: {_urgency},
                        onSelectionChanged: (v) =>
                            setState(() => _urgency = v.first),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text('Destinataires', style: t.textTheme.titleSmall),
                const SizedBox(height: 4),
                _Recipients(plan: plan),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, style: TextStyle(color: t.colorScheme.error)),
                ],
              ],
            ),
          );
          actions = [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler'),
            ),
            FilledButton.icon(
              key: const ValueKey('message-send'),
              onPressed: valid && reachable && s.busy == null
                  ? () => _send(plan)
                  : null,
              icon: const Icon(Icons.send),
              label: const Text('Envoyer'),
            ),
          ];
        }
        return AlertDialog(
          title: Text('Message — ${widget.target.description}'),
          content: SizedBox(width: 520, child: content),
          actions: actions,
        );
      },
    );
  }
}

/// Recipients grouped by channel; « Aucun canal » is shown greyed with
/// the reason for each device.
class _Recipients extends StatelessWidget {
  const _Recipients({required this.plan});
  final List<PlannedDelivery> plan;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.colorScheme.onSurfaceVariant;
    if (plan.isEmpty) {
      return Text(
        'Aucun appareil dans cette cible.',
        style: TextStyle(color: muted),
      );
    }
    final children = <Widget>[];
    for (final ch in MessageChannel.values) {
      final items = plan.where((p) => p.choice.channel == ch).toList();
      if (items.isEmpty) continue;
      final none = ch == MessageChannel.none;
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 2),
          child: Row(
            children: [
              Icon(channelIcon(ch), size: 18, color: none ? muted : null),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  none ? ch.label : ch.description,
                  style: t.textTheme.labelLarge?.copyWith(
                    color: none ? muted : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      for (final p in items) {
        final note = none
            ? p.choice.reason
            : p.sameHostAs != null
            ? 'Même hôte que ${p.sameHostAs} : un seul envoi'
            : p.device.ip;
        children.add(
          Padding(
            padding: const EdgeInsets.only(left: 26, bottom: 2),
            child: Text(
              '${p.device.label} — $note',
              style: t.textTheme.bodySmall?.copyWith(
                color: none ? muted : null,
              ),
            ),
          ),
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

class _Results extends StatelessWidget {
  const _Results({required this.message});
  final NetMessage message;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message.summary, style: t.textTheme.titleSmall),
          const SizedBox(height: 8),
          for (final d in message.deliveries) DeliveryTile(delivery: d),
        ],
      ),
    );
  }
}

/// One delivery: device, channel, status and detail.
class DeliveryTile extends StatelessWidget {
  const DeliveryTile({required this.delivery, super.key});
  final Delivery delivery;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final d = delivery;
    final color = switch (d.status) {
      DeliveryStatus.sent => const Color(0xFF2E9E5B),
      DeliveryStatus.failed => t.colorScheme.error,
      DeliveryStatus.skipped => t.colorScheme.onSurfaceVariant,
      DeliveryStatus.simulated => t.colorScheme.tertiary,
    };
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(deliveryIcon(d.status), color: color),
      title: Text('${d.deviceLabel} — ${d.status.label}'),
      subtitle: Text(
        [d.channel.label, if (d.detail.isNotEmpty) d.detail].join(' · '),
      ),
    );
  }
}

/// Journal of the messages sent, newest first (Outils → Messages).
class MessageJournal extends StatelessWidget {
  const MessageJournal({super.key});

  static String _date(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} '
        '${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<NetCubit, NetState>(
      builder: (context, s) {
        final cubit = context.read<NetCubit>();
        final t = Theme.of(context);
        final list = s.data.messages.reversed.toList();
        if (list.isEmpty) {
          return const EmptyState(
            icon: Icons.message_outlined,
            title: 'Aucun message envoyé',
            message:
                'Envoyez un message depuis la fiche d’un appareil, la carte '
                'd’un sous-réseau ou un groupe.',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${list.length} message(s)',
                    style: t.textTheme.titleSmall,
                  ),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final ok = await confirm(
                      context,
                      title: 'Vider le journal ?',
                      message:
                          'Tous les messages et leurs résultats seront '
                          'effacés du journal.',
                      action: 'Vider',
                      danger: true,
                    );
                    if (ok) await cubit.clearMessages();
                  },
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: const Text('Vider le journal'),
                ),
              ],
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final m in list)
                    Card(
                      key: ValueKey('message-${m.id}'),
                      child: ExpansionTile(
                        shape: const Border(),
                        title: Text(m.title),
                        subtitle: Text(
                          '${_date(m.createdAt)} · '
                          '${m.target.description} · ${m.summary}',
                        ),
                        childrenPadding: const EdgeInsets.fromLTRB(
                          16,
                          0,
                          16,
                          8,
                        ),
                        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (m.body.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(m.body),
                            ),
                          Text(
                            'Urgence : ${m.urgency.label}',
                            style: t.textTheme.bodySmall,
                          ),
                          for (final d in m.deliveries)
                            DeliveryTile(delivery: d),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () async {
                                final ok = await confirm(
                                  context,
                                  title: 'Supprimer ce message ?',
                                  message:
                                      '« ${m.title} » sera retiré du journal.',
                                  action: 'Supprimer',
                                  danger: true,
                                );
                                if (ok) await cubit.deleteMessage(m.id);
                              },
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('Supprimer'),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
