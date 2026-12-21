import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/core/models.dart';

IconData kindIcon(DeviceKind k) => switch (k) {
  DeviceKind.router => Icons.router,
  DeviceKind.accessPoint => Icons.wifi,
  DeviceKind.antenna => Icons.settings_input_antenna,
  DeviceKind.switchDev => Icons.device_hub,
  DeviceKind.server => Icons.dns,
  DeviceKind.computer => Icons.computer,
  DeviceKind.phone => Icons.smartphone,
  DeviceKind.iot => Icons.sensors,
  DeviceKind.unknown => Icons.devices_other,
};

IconData connectorIcon(ConnectorType t) => switch (t) {
  ConnectorType.mikrotik => Icons.router,
  ConnectorType.linuxSsh => Icons.terminal,
  ConnectorType.linuxLocal => Icons.laptop,
  ConnectorType.omada => Icons.hub,
  ConnectorType.airos => Icons.settings_input_antenna,
  ConnectorType.web => Icons.language,
};

const subnetColors = [
  Color(0xFF0E7C7B),
  Color(0xFFE08E45),
  Color(0xFF6C5CE7),
  Color(0xFFD64550),
  Color(0xFF2E86DE),
  Color(0xFF8E9B2F),
  Color(0xFFB5179E),
  Color(0xFF5C6B73),
];

Color subnetColor(int index) => subnetColors[index % subnetColors.length];

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  String action = 'Confirmer',
  bool danger = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Annuler'),
        ),
        FilledButton(
          style: danger
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                )
              : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Shows monospace text (script preview, configuration dump, errors).
Future<bool> showText(
  BuildContext context, {
  required String title,
  required String text,
  String? action,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: SelectableText(
            text,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (ctx.mounted) toast(ctx, 'Copié');
          },
          child: const Text('Copier'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(action == null ? 'Fermer' : 'Annuler'),
        ),
        if (action != null)
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
      ],
    ),
  );
  return ok ?? false;
}

/// Runs [task] behind a blocking progress dialog; errors are shown.
Future<T?> runWithProgress<T>(
  BuildContext context,
  String label,
  Future<T> Function() task,
) async {
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              const SizedBox(width: 18),
              Flexible(child: Text(label)),
            ],
          ),
        ),
      ),
    ),
  );
  try {
    final result = await task();
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    return result;
  } on Object catch (e) {
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      await showText(context, title: 'Échec', text: '$e');
    }
    return null;
  }
}

/// Console showing the live output of a network tool.
class ConsoleDialog extends StatefulWidget {
  const ConsoleDialog({required this.title, required this.lines, super.key});
  final String title;
  final Stream<String> lines;

  static Future<void> show(
    BuildContext context,
    String title,
    Stream<String> lines,
  ) => showDialog<void>(
    context: context,
    builder: (_) => ConsoleDialog(title: title, lines: lines),
  );

  @override
  State<ConsoleDialog> createState() => _ConsoleDialogState();
}

class _ConsoleDialogState extends State<ConsoleDialog> {
  final _out = <String>[];
  StreamSubscription<String>? _sub;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _sub = widget.lines.listen(
      (l) => setState(() => _out.add(l)),
      onDone: () => setState(() => _done = true),
      onError: (Object e) => setState(() => _out.add('Erreur : $e')),
    );
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 600,
      child: SingleChildScrollView(
        reverse: true,
        child: SelectableText(
          _out.isEmpty && !_done ? 'En cours…' : _out.join('\n'),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
        ),
      ),
    ),
    actions: [
      if (!_done)
        const Padding(
          padding: EdgeInsets.only(right: 12),
          child: SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_done ? 'Fermer' : 'Arrêter'),
      ),
    ],
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    required this.icon,
    required this.title,
    required this.message,
    this.actions = const [],
    super.key,
  });
  final IconData icon;
  final String title;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 56, color: t.colorScheme.primary),
              const SizedBox(height: 16),
              Text(
                title,
                style: t.textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: t.textTheme.bodyMedium?.copyWith(
                  color: t.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(spacing: 12, runSpacing: 8, children: actions),
            ],
          ),
        ),
      ),
    );
  }
}

int? parseInt(String s) => s.trim().isEmpty ? null : int.tryParse(s.trim());
double? parseDouble(String s) =>
    s.trim().isEmpty ? null : double.tryParse(s.trim().replaceAll(',', '.'));

/// A measured rate: '—' when unknown (never « illimité », see formatRate).
String formatKbps(int? kbps) {
  if (kbps == null) return '—';
  if (kbps >= 1000) {
    final m = kbps / 1000;
    final text = m >= 100 ? m.toStringAsFixed(0) : m.toStringAsFixed(1);
    return '${text.replaceAll('.', ',')} Mbit/s';
  }
  return '$kbps kbit/s';
}

/// A time in milliseconds: '—' when unknown.
String formatMs(double? ms) {
  if (ms == null) return '—';
  final text = ms >= 100 ? ms.toStringAsFixed(0) : ms.toStringAsFixed(1);
  return '${text.replaceAll('.', ',')} ms';
}
