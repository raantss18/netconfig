import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:netconfig/net/net_tools.dart';
import 'package:netconfig/ui/common.dart';
import 'package:netconfig/ui/device_sheet.dart';
import 'package:netconfig/ui/message_dialog.dart';
import 'package:netconfig/ui/shell.dart';
import 'package:netconfig/ui/speed_page.dart';

enum _Tool {
  ping('Ping', Icons.network_ping),
  trace('Route', Icons.route),
  ports('Ports', Icons.door_sliding_outlined),
  nmap('nmap', Icons.radar),
  speed('Débit', Icons.speed),
  messages('Messages', Icons.message_outlined);

  const _Tool(this.label, this.icon);
  final String label;
  final IconData icon;
}

class ToolsPage extends StatefulWidget {
  const ToolsPage({super.key});

  @override
  State<ToolsPage> createState() => _ToolsPageState();
}

class _ToolsPageState extends State<ToolsPage> {
  final _target = TextEditingController();
  final _out = <String>[];
  _Tool _tool = _Tool.ping;
  NmapPreset _preset = NmapPreset.fast;
  StreamSubscription<String>? _sub;
  bool _hasNmap = false;

  bool get _running => _sub != null;

  @override
  void initState() {
    super.initState();
    unawaited(
      hasCommand('nmap').then((v) {
        if (mounted) setState(() => _hasNmap = v);
      }),
    );
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _target.dispose();
    super.dispose();
  }

  Future<void> _stop() async {
    await _sub?.cancel();
    if (mounted) setState(() => _sub = null);
  }

  void _run() {
    final target = _target.text.trim();
    if (!isValidTarget(target)) {
      toast(context, 'Saisissez une adresse IP ou un nom d’hôte valide.');
      return;
    }
    final Stream<String> lines = switch (_tool) {
      _Tool.ping => pingStream(target),
      _Tool.trace => traceroute(target).map(formatHop),
      _Tool.ports => Stream.fromFuture(scanPorts(target)).expand(
        (ports) => ports.isEmpty
            ? ['Aucun port ouvert détecté.']
            : ports.map(
                (p) =>
                    '${p.port.toString().padLeft(5)}/tcp  '
                    '${p.service}',
              ),
      ),
      _Tool.nmap => nmapStream(target, _preset),
      _Tool.speed || _Tool.messages => const Stream<String>.empty(),
    };
    setState(() {
      _out
        ..clear()
        ..add('> ${_tool.label} $target');
      _sub = lines.listen(
        (l) => setState(() => _out.add(l)),
        onError: (Object e) => setState(() => _out.add('Erreur : $e')),
        onDone: () => setState(() => _sub = null),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    // Icons only on narrow screens.
    final narrow = MediaQuery.sizeOf(context).width < 760;
    return PageFrame(
      title: 'Outils',
      subtitle:
          'Diagnostic : ping, route, ports'
          '${_hasNmap ? ', nmap' : ''} ; débit local ; journal des messages',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<_Tool>(
                segments: [
                  for (final tool in _Tool.values)
                    if (tool != _Tool.nmap || _hasNmap)
                      ButtonSegment(
                        value: tool,
                        icon: Icon(tool.icon, size: 18),
                        tooltip: narrow ? tool.label : null,
                        label: narrow ? null : Text(tool.label),
                      ),
                ],
                selected: {_tool},
                onSelectionChanged: (v) => setState(() => _tool = v.first),
              ),
            ),
            const SizedBox(height: 12),
            if (_tool == _Tool.messages)
              const Expanded(child: MessageJournal())
            else if (_tool == _Tool.speed)
              const Expanded(child: SpeedTestPanel())
            else ...[
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _target,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Cible',
                        hintText: '192.168.1.1 ou exemple.mg',
                      ),
                      onSubmitted: (_) => _running ? null : _run(),
                    ),
                  ),
                  if (_tool == _Tool.nmap) ...[
                    const SizedBox(width: 10),
                    DropdownButton<NmapPreset>(
                      value: _preset,
                      items: [
                        for (final p in NmapPreset.values)
                          DropdownMenuItem(value: p, child: Text(p.label)),
                      ],
                      onChanged: (v) => setState(() => _preset = v ?? _preset),
                    ),
                  ],
                  const SizedBox(width: 10),
                  if (_running)
                    FilledButton.tonalIcon(
                      onPressed: _stop,
                      icon: const Icon(Icons.stop),
                      label: const Text('Arrêter'),
                    )
                  else
                    FilledButton.icon(
                      onPressed: _run,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Lancer'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: t.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SingleChildScrollView(
                    reverse: true,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: SelectableText(
                        _out.isEmpty
                            ? 'Le résultat s’affichera ici.'
                            : _out.join('\n'),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
