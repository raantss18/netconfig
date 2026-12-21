import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/app/speed_cubit.dart';
import 'package:netconfig/app/speed_page_cubit.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/net/net_tools.dart';
import 'package:netconfig/net/speed_tools.dart';
import 'package:netconfig/ui/common.dart';

const _demoText = 'Indisponible en démonstration';

enum _Source {
  gateway('Passerelle (latence)', Icons.router_outlined),
  internet('Cette machine → Internet', Icons.public),
  browser('Autre appareil (navigateur)', Icons.phone_android),
  iperf('Entre deux points (iperf3)', Icons.compare_arrows);

  const _Source(this.label, this.icon);
  final String label;
  final IconData icon;
}

String _date(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  final l = t.toLocal();
  return '${two(l.day)}/${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
}

/// One line of results of [m], e.g. « ↓ 902 Mbit/s · ↑ 871 Mbit/s ».
/// A test that failed partway shows what was measured before its error.
String measurementSummary(Measurement m) {
  final values = measurementValues(m);
  if (m.error == null) return values;
  if (values.isEmpty) return 'Échec : ${m.error}';
  return '$values · Échec : ${m.error}';
}

/// The measured values of [m] alone, error left out ('' when none).
String measurementValues(Measurement m) {
  return [
    if (m.downKbps != null) '↓ ${formatKbps(m.downKbps)}',
    if (m.upKbps != null) '↑ ${formatKbps(m.upKbps)}',
    if (m.latencyMs != null) 'latence ${formatMs(m.latencyMs)}',
    if (m.loadedLatencyMs != null) 'sous charge ${formatMs(m.loadedLatencyMs)}',
    if (m.jitterMs != null) 'gigue ${formatMs(m.jitterMs)}',
    if (m.lossPct != null && m.lossPct! > 0)
      'perte ${m.lossPct!.toStringAsFixed(0)} %',
  ].join(' · ');
}

// ------------------------------------------------------------ panel ----

/// « Débit » segment of the Tools tab: sources, then the history.
class SpeedTestPanel extends StatelessWidget {
  const SpeedTestPanel({super.key, this.engine});

  /// Replaces the system tools (tests only).
  final SpeedEngine? engine;

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (c) {
      final cubit = SpeedTestCubit(c.read<NetCubit>(), engine: engine);
      unawaited(cubit.init());
      return cubit;
    },
    child: const _SpeedPanelBody(),
  );
}

class _SpeedPanelBody extends StatefulWidget {
  const _SpeedPanelBody();

  @override
  State<_SpeedPanelBody> createState() => _SpeedPanelBodyState();
}

class _SpeedPanelBodyState extends State<_SpeedPanelBody> {
  _Source _source = _Source.gateway;
  final _target = TextEditingController();
  late final TextEditingController _port;

  @override
  void initState() {
    super.initState();
    _port = TextEditingController(
      text: '${context.read<NetCubit>().state.data.speed.iperfPort}',
    );
  }

  @override
  void dispose() {
    _target.dispose();
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final net = context.watch<NetCubit>().state;
    final speed = context.watch<SpeedTestCubit>().state;
    final cubit = context.read<SpeedTestCubit>();
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(
      color: t.colorScheme.onSurfaceVariant,
    );
    final sources = [
      for (final s in _Source.values)
        if (s != _Source.iperf || speed.hasIperf3) s,
    ];
    final source = sources.contains(_source) ? _source : _Source.gateway;
    final canRun = !net.demo && net.busy == null && !speed.running;
    Widget runButton(VoidCallback onRun) => FilledButton.icon(
      key: const ValueKey('speed-run'),
      onPressed: canRun ? onRun : null,
      icon: const Icon(Icons.play_arrow),
      label: const Text('Lancer'),
    );
    return ListView(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<_Source>(
            segments: [
              for (final s in sources)
                ButtonSegment(
                  value: s,
                  icon: Icon(s.icon, size: 18),
                  label: Text(s.label),
                ),
            ],
            selected: {source},
            onSelectionChanged: (v) => setState(() => _source = v.first),
          ),
        ),
        const SizedBox(height: 12),
        switch (source) {
          _Source.gateway => Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                net.demo
                    ? 'Latence, gigue et perte vers la passerelle.'
                    : 'Latence, gigue et perte vers la passerelle '
                          '${net.gateway ?? '(inconnue)'} : trafic local '
                          'uniquement.',
              ),
              runButton(() => unawaited(cubit.runGateway())),
            ],
          ),
          _Source.internet => const InternetSpeedSection(),
          _Source.iperf => Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _target,
                  decoration: const InputDecoration(
                    labelText: 'Adresse IPv4 de l’appareil',
                    hintText: '192.168.1.20',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 100,
                child: TextField(
                  controller: _port,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Port'),
                ),
              ),
              const SizedBox(width: 10),
              runButton(
                () => unawaited(
                  cubit.runIperf(
                    _target.text.trim(),
                    int.tryParse(_port.text.trim()) ?? -1,
                  ),
                ),
              ),
            ],
          ),
          _Source.browser => const SpeedPagePanel(),
        },
        if (net.demo && source != _Source.browser)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_demoText, style: muted),
          ),
        if (source == _Source.iperf)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Lancez « iperf3 -s » sur l’autre appareil ; le port est '
              'vérifié avant le test.',
              style: muted,
            ),
          ),
        if (speed.running) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
          const SizedBox(height: 4),
          Text(speed.phase ?? '', style: t.textTheme.labelMedium),
        ] else if (speed.message != null) ...[
          const SizedBox(height: 10),
          Text(speed.message!, style: TextStyle(color: t.colorScheme.error)),
        ],
        if (!speed.running &&
            source == _Source.internet &&
            speed.last?.server != null)
          InternetResult(m: speed.last!),
        const SizedBox(height: 18),
        const MeasurementHistory(),
      ],
    );
  }
}

// --------------------------------------------------------- Internet ----

String _mb(int bytes) => '${(bytes / 1e6).round()} Mo';

/// « Cette machine → Internet »: the hosts and volume shown before every
/// test, the profile, the settings, and Lancer / Arrêter. The first run
/// asks for the agreement ([SpeedConsentDialog]); nothing is sent before.
class InternetSpeedSection extends StatelessWidget {
  const InternetSpeedSection({super.key});

  @override
  Widget build(BuildContext context) {
    final net = context.watch<NetCubit>().state;
    final speed = context.watch<SpeedTestCubit>().state;
    final s = net.data.speed;
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(
      color: t.colorScheme.onSurfaceVariant,
    );
    final canRun = !net.demo && net.busy == null && !speed.running;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          key: const ValueKey('speed-internet-notice'),
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.public, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ce test sort du réseau local',
                        style: t.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Serveur de test : ${s.serverHost} · ping : '
                  '${s.effectivePingHost} · jusqu’à '
                  '${_mb(s.internetBytesEstimate)} échangés '
                  '(profil ${s.profile.label}).',
                ),
                const SizedBox(height: 2),
                Text(
                  s.consented
                      ? 'Accord donné. Ces hôtes voient votre adresse IP '
                            'publique, l’heure et le volume du test.'
                      : 'Votre accord sera demandé au premier lancement.',
                  style: muted,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownButton<SpeedProfile>(
              key: const ValueKey('speed-internet-profile'),
              value: s.profile,
              items: [
                for (final p in SpeedProfile.values)
                  DropdownMenuItem(
                    value: p,
                    child: Text('${p.label} (${_mb(p.bytes * 2)})'),
                  ),
              ],
              onChanged: net.demo || speed.running
                  ? null
                  : (p) => unawaited(
                      context.read<NetCubit>().saveSpeedSettings(
                        s.copyWith(profile: p),
                      ),
                    ),
            ),
            if (speed.running)
              FilledButton.tonalIcon(
                key: const ValueKey('speed-internet-stop'),
                onPressed: context.read<SpeedTestCubit>().cancel,
                icon: const Icon(Icons.stop),
                label: const Text('Arrêter'),
              )
            else
              FilledButton.icon(
                key: const ValueKey('speed-run'),
                onPressed: canRun ? () => unawaited(_run(context)) : null,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Lancer'),
              ),
            TextButton.icon(
              key: const ValueKey('speed-internet-settings'),
              onPressed: net.demo || speed.running
                  ? null
                  : () => unawaited(SpeedSettingsDialog.show(context)),
              icon: const Icon(Icons.tune),
              label: const Text('Réglages'),
            ),
          ],
        ),
      ],
    );
  }

  static Future<void> _run(BuildContext context) async {
    final net = context.read<NetCubit>();
    final cubit = context.read<SpeedTestCubit>();
    final s = net.state.data.speed;
    if (!s.consented) {
      final ok = await SpeedConsentDialog.show(context, s);
      if (!ok) return;
      await net.saveSpeedSettings(s.copyWith(consented: true));
    }
    await cubit.runInternet();
  }
}

/// Result of the last test towards Internet, with the bufferbloat alert.
class InternetResult extends StatelessWidget {
  const InternetResult({required this.m, super.key});
  final Measurement m;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final bloat = bufferbloatOf(m.latencyMs, m.loadedLatencyMs);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // A failure keeps what was measured before it.
          if (measurementValues(m).isNotEmpty)
            Text(
              measurementValues(m),
              key: const ValueKey('speed-internet-values'),
              style: t.textTheme.titleSmall,
            ),
          if (m.bytesUsed != null)
            Text(
              'Volume échangé : ${(m.bytesUsed! / 1e6).toStringAsFixed(1)} Mo',
              style: t.textTheme.bodySmall,
            ),
          if (bloat == Bufferbloat.moderate || bloat == Bufferbloat.high)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                key: const ValueKey('speed-bufferbloat'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber,
                    size: 18,
                    color: bloat == Bufferbloat.high
                        ? t.colorScheme.error
                        : t.colorScheme.tertiary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Latence sous charge : ${formatMs(m.loadedLatencyMs)} '
                      'contre ${formatMs(m.latencyMs)} au repos (hausse '
                      '${bloat!.label}). Les files d’attente du modem ou du '
                      'routeur se remplissent pendant les transferts '
                      '(bufferbloat) : appels et jeux en souffrent. Une '
                      'limitation un peu sous le débit mesuré (SQM, '
                      'fq_codel, cake) l’atténue.',
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The agreement asked once before the first test towards Internet.
/// Names the test server and the pinged host, and what they receive.
class SpeedConsentDialog extends StatelessWidget {
  const SpeedConsentDialog({required this.settings, super.key});
  final SpeedSettings settings;

  /// True when the user accepted.
  static Future<bool> show(BuildContext context, SpeedSettings s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => SpeedConsentDialog(settings: s),
    );
    return ok ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final s = settings;
    final server = s.serverHost;
    final cloudflare = s.base.isEmpty ? ' (Cloudflare)' : '';
    return AlertDialog(
      key: const ValueKey('speed-consent'),
      title: const Text('Tester le débit vers Internet ?'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Text(
            'Ce test est le seul de netconfig qui contacte des hôtes sur '
            'Internet, et seulement quand vous appuyez sur « Lancer ».\n\n'
            '• $server$cloudflare, serveur de test : reçoit votre adresse IP '
            'publique, l’heure, le trafic de test (jusqu’à '
            '${_mb(s.internetBytesEstimate)} par test avec le profil '
            '${s.profile.label}) et le nom de programme « netconfig ».\n'
            '• ${s.effectivePingHost}, hôte de ping : reçoit des pings '
            '(paquets ICMP) depuis votre adresse IP publique. S’ils restent '
            'sans réponse, la latence est mesurée par de petites requêtes '
            'vers $server.\n\n'
            'Rien d’autre n’est envoyé : ni identifiant, ni nom d’appareil, '
            'ni donnée de votre réseau. Sur une connexion facturée au '
            'volume, choisissez le profil Léger. Vous pouvez retirer cet '
            'accord ou changer de serveur dans « Réglages ».',
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('speed-consent-refuse'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Refuser'),
        ),
        FilledButton(
          key: const ValueKey('speed-consent-accept'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Accepter et lancer'),
        ),
      ],
    );
  }
}

/// Error of a test server address typed in the settings, or null.
String? speedBaseError(String text) {
  if (text.isEmpty || isValidSpeedBase(text)) return null;
  return 'Adresse https://… terminée par « / », sans identifiant ni '
      'requête (http:// seulement vers une adresse privée).';
}

/// Error of a ping host typed in the settings, or null.
String? pingHostError(String text) {
  if (text.isEmpty || isValidPingHost(text)) return null;
  return 'Adresse IPv4 en chiffres attendue (ex. 1.1.1.1).';
}

/// Server and ping host of the test towards Internet, and the agreement.
/// Changing a host withdraws the agreement: it is asked again, naming the
/// new hosts.
class SpeedSettingsDialog extends StatefulWidget {
  const SpeedSettingsDialog({super.key});

  static Future<void> show(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => BlocProvider.value(
      value: context.read<NetCubit>(),
      child: const SpeedSettingsDialog(),
    ),
  );

  @override
  State<SpeedSettingsDialog> createState() => _SpeedSettingsDialogState();
}

class _SpeedSettingsDialogState extends State<SpeedSettingsDialog> {
  late final SpeedSettings _initial;
  late final TextEditingController _base;
  late final TextEditingController _ping;
  late bool _consented;

  @override
  void initState() {
    super.initState();
    _initial = context.read<NetCubit>().state.data.speed;
    _base = TextEditingController(text: _initial.base);
    _ping = TextEditingController(text: _initial.pingHost);
    _consented = _initial.consented;
  }

  @override
  void dispose() {
    _base.dispose();
    _ping.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final base = _base.text.trim();
    final ping = _ping.text.trim();
    final baseError = speedBaseError(base);
    final pingError = pingHostError(ping);
    final changed = base != _initial.base || ping != _initial.pingHost;
    return AlertDialog(
      title: const Text('Test vers Internet : réglages'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('speed-settings-base'),
                controller: _base,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Serveur de test (vide : Cloudflare)',
                  hintText: defaultSpeedBase,
                  helperText: 'Doit répondre à __down?bytes=N et __up.',
                  errorText: baseError,
                  errorMaxLines: 3,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('speed-settings-ping'),
                controller: _ping,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Hôte de ping (vide : $defaultPingHost)',
                  hintText: defaultPingHost,
                  errorText: pingError,
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const ValueKey('speed-settings-reset'),
                  onPressed: () => setState(() {
                    _base.clear();
                    _ping.clear();
                  }),
                  child: const Text('Rétablir Cloudflare'),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _consented && !changed
                          ? 'Accord donné pour ce serveur et cet hôte.'
                          : 'Accord à demander au prochain test.',
                      style: t.textTheme.bodySmall,
                    ),
                  ),
                  if (_consented && !changed)
                    TextButton(
                      key: const ValueKey('speed-settings-revoke'),
                      onPressed: () => setState(() => _consented = false),
                      child: const Text('Retirer l’accord'),
                    ),
                ],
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
        FilledButton(
          key: const ValueKey('speed-settings-save'),
          onPressed: baseError != null || pingError != null
              ? null
              : () async {
                  // Read at press time: the fields may have just changed.
                  final b = _base.text.trim();
                  final p = _ping.text.trim();
                  if (speedBaseError(b) != null || pingHostError(p) != null) {
                    return;
                  }
                  final same = b == _initial.base && p == _initial.pingHost;
                  final net = context.read<NetCubit>();
                  final current = net.state.data.speed;
                  await net.saveSpeedSettings(
                    current.copyWith(
                      base: b,
                      pingHost: p,
                      consented: _consented && same,
                    ),
                  );
                  if (context.mounted) Navigator.pop(context);
                },
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}

// --------------------------------------------------------- test page ----

/// Opening, showing and closing the local test page.
class SpeedPagePanel extends StatefulWidget {
  const SpeedPagePanel({super.key});

  @override
  State<SpeedPagePanel> createState() => _SpeedPagePanelState();
}

class _SpeedPagePanelState extends State<SpeedPagePanel> {
  String? _address;
  int? _minutes;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && context.read<SpeedPageCubit>().state.isOpen) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final net = context.watch<NetCubit>().state;
    final page = context.watch<SpeedPageCubit>().state;
    final cubit = context.read<SpeedPageCubit>();
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(
      color: t.colorScheme.onSurfaceVariant,
    );
    final android = Platform.isAndroid;
    final notes = [
      if (android) ...[
        Text('Page de test : non essayé sur Android.', style: muted),
        Text('Gardez netconfig au premier plan pendant le test.', style: muted),
      ],
    ];
    if (page.isOpen) {
      final left = page.expiresAt!.difference(DateTime.now());
      final url = '${page.url}';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ouvrez cette adresse dans le navigateur de l’autre appareil :',
            style: t.textTheme.bodyMedium,
          ),
          const SizedBox(height: 6),
          SelectableText(
            url,
            key: const ValueKey('speed-page-url'),
            style: t.textTheme.titleLarge?.copyWith(fontFamily: 'monospace'),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.copy),
                label: const Text('Copier'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: url));
                  if (context.mounted) toast(context, 'Adresse copiée');
                },
              ),
              FilledButton.tonalIcon(
                key: const ValueKey('speed-page-close'),
                icon: const Icon(Icons.stop),
                label: const Text('Fermer la page'),
                onPressed: () => unawaited(cubit.stop()),
              ),
              Text(
                'Fermeture automatique dans '
                '${math.max(0, left.inMinutes)} min '
                '${math.max(0, left.inSeconds % 60)} s · '
                '${page.received} résultat(s) reçu(s)',
                style: muted,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text('Clients acceptés : ${page.allowed.join(', ')}', style: muted),
          ...notes,
        ],
      );
    }
    final candidates = net.demo ? <LocalNet>[] : cubit.candidates();
    final chosen =
        candidates.where((c) => c.address == _address).firstOrNull ??
        candidates.firstOrNull;
    final minutes = _minutes ?? net.data.speed.pageMinutes;
    final allowed = chosen == null
        ? const <Object>[]
        : cubit.allowedFor(chosen);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'netconfig ouvre pour un temps limité une page de test sur le '
          'réseau local, protégée par un jeton. L’autre appareil l’ouvre '
          'dans son navigateur ; le débit qu’il mesure est déclaré par lui.',
          style: t.textTheme.bodyMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (candidates.length > 1)
              DropdownButton<String>(
                value: chosen?.address,
                items: [
                  for (final c in candidates)
                    DropdownMenuItem(
                      value: c.address,
                      child: Text('${c.address} (${c.iface})'),
                    ),
                ],
                onChanged: (v) => setState(() => _address = v),
              ),
            DropdownButton<int>(
              value: minutes,
              items: [
                for (final m in pageMinutesChoices)
                  DropdownMenuItem(value: m, child: Text('$m min')),
              ],
              onChanged: (v) => setState(() => _minutes = v),
            ),
            FilledButton.icon(
              key: const ValueKey('speed-page-open'),
              icon: const Icon(Icons.public_off),
              label: const Text('Ouvrir la page de test'),
              onPressed: net.demo || chosen == null || page.opening
                  ? null
                  : () => unawaited(cubit.open(chosen, minutes)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (net.demo)
          Text(_demoText, style: muted)
        else if (chosen == null)
          Text('Aucune adresse de réseau local disponible.', style: muted)
        else
          Text(
            'Écoute sur ${chosen.address} ; clients acceptés : '
            '${allowed.join(', ')}.',
            style: muted,
          ),
        if (page.error != null)
          Text(page.error!, style: TextStyle(color: t.colorScheme.error)),
        ...notes,
      ],
    );
  }
}

/// « Page de test ouverte : … » above every tab while the page is open.
class SpeedPageBanner extends StatelessWidget {
  const SpeedPageBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final page = context.watch<SpeedPageCubit>().state;
    if (!page.isOpen) return const SizedBox.shrink();
    return MaterialBanner(
      key: const ValueKey('speed-page-banner'),
      leading: const Icon(Icons.speed),
      content: Text('Page de test ouverte : ${page.url}'),
      actions: [
        TextButton(
          onPressed: () => unawaited(context.read<SpeedPageCubit>().stop()),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------- history ----

/// Chart and list of every measurement, newest first.
class MeasurementHistory extends StatelessWidget {
  const MeasurementHistory({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<NetCubit>().state;
    final t = Theme.of(context);
    final all = s.measurementsOf();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('Historique', style: t.textTheme.titleMedium)),
            if (all.isNotEmpty && !s.demo)
              TextButton(
                onPressed: () async {
                  final ok = await confirm(
                    context,
                    title: 'Effacer l’historique ?',
                    message: 'Les ${all.length} mesures seront supprimées.',
                    action: 'Effacer',
                    danger: true,
                  );
                  if (ok && context.mounted) {
                    await context.read<NetCubit>().clearMeasurements();
                  }
                },
                child: const Text('Tout effacer'),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (all.isEmpty)
          Text('Aucune mesure pour l’instant.', style: t.textTheme.bodySmall)
        else ...[
          SpeedHistoryChart(measurements: all),
          const SizedBox(height: 8),
          for (final m in all.take(50)) MeasurementTile(m: m),
        ],
      ],
    );
  }
}

/// Download rate (bars) and latency (line) over time.
class SpeedHistoryChart extends StatelessWidget {
  const SpeedHistoryChart({required this.measurements, super.key});

  /// Newest first, as given by NetState.measurementsOf.
  final List<Measurement> measurements;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final points = measurements.reversed
        .where((m) => m.downKbps != null || m.latencyMs != null)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 140,
          child: CustomPaint(
            key: const ValueKey('speed-history-chart'),
            painter: _SpeedHistoryPainter(
              points,
              rate: cs.primary,
              latency: cs.tertiary,
              grid: cs.outlineVariant,
            ),
            size: Size.infinite,
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 16,
          children: [
            _legend(cs.primary, 'Réception (barres)'),
            _legend(cs.tertiary, 'Latence (ligne)'),
          ],
        ),
      ],
    );
  }

  static Widget _legend(Color c, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 12, height: 12, color: c),
      const SizedBox(width: 6),
      Text(text, style: const TextStyle(fontSize: 12)),
    ],
  );
}

class _SpeedHistoryPainter extends CustomPainter {
  _SpeedHistoryPainter(
    this.points, {
    required this.rate,
    required this.latency,
    required this.grid,
  });

  /// Oldest first; failures without any rate or latency left out.
  final List<Measurement> points;
  final Color rate;
  final Color latency;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final g = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), g);
    }
    if (points.isEmpty) return;
    final maxRate = points
        .map((m) => m.downKbps ?? 0)
        .fold<int>(1, math.max)
        .toDouble();
    final maxLat = points
        .map((m) => m.latencyMs ?? 0)
        .fold<double>(1, math.max);
    final step = size.width / points.length;
    final bar = Paint()..color = rate.withValues(alpha: 0.7);
    final path = Path();
    var started = false;
    final dots = Paint()..color = latency;
    for (var i = 0; i < points.length; i++) {
      final m = points[i];
      final x = step * i + step / 2;
      if (m.downKbps != null) {
        final h = size.height * m.downKbps! / maxRate;
        canvas.drawRect(
          Rect.fromLTWH(x - step * 0.3, size.height - h, step * 0.6, h),
          bar,
        );
      }
      if (m.latencyMs != null) {
        final y = size.height - size.height * m.latencyMs! / maxLat;
        if (started) {
          path.lineTo(x, y);
        } else {
          path.moveTo(x, y);
          started = true;
        }
        canvas.drawCircle(Offset(x, y), 2.5, dots);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = latency
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_SpeedHistoryPainter old) =>
      old.points.length != points.length ||
      old.rate != rate ||
      old.points.lastOrNull != points.lastOrNull;
}

/// One measurement in a list, with its details on tap.
class MeasurementTile extends StatelessWidget {
  const MeasurementTile({required this.m, super.key});
  final Measurement m;

  IconData get _icon => switch (m.kind) {
    MeasureKind.local when m.server != null => Icons.public,
    MeasureKind.local => Icons.network_ping,
    MeasureKind.router => Icons.router,
    MeasureKind.lan => Icons.compare_arrows,
    MeasureKind.browser => Icons.phone_android,
  };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final demo = context.select<NetCubit, bool>((c) => c.state.demo);
    return ListTile(
      key: ValueKey('measure-${m.id}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        m.failed ? Icons.error_outline : _icon,
        color: m.failed ? t.colorScheme.error : null,
      ),
      title: Text('${m.target} · ${_date(m.at)}'),
      subtitle: Text(
        '${measurementSummary(m)}'
        '${m.kind == MeasureKind.browser ? ' (déclaré par l’appareil)' : ''}',
      ),
      onTap: () => showText(
        context,
        title: 'Mesure du ${_date(m.at)}',
        text: [
          'Type : ${m.kind.label}',
          'Cible : ${m.target}',
          'Résultat : ${measurementSummary(m)}',
          for (final e in m.details.entries) '${e.key} : ${e.value}',
        ].join('\n'),
      ),
      trailing: demo
          ? null
          : IconButton(
              tooltip: 'Supprimer',
              icon: const Icon(Icons.delete_outline, size: 20),
              onPressed: () =>
                  unawaited(context.read<NetCubit>().deleteMeasurement(m.id)),
            ),
    );
  }
}

/// « Dernières mesures » of a device sheet.
class LatestMeasurements extends StatelessWidget {
  const LatestMeasurements({required this.device, super.key});
  final Device device;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<NetCubit>().state;
    final t = Theme.of(context);
    final list = s.measurementsOf(deviceId: device.id).take(3).toList();
    return Column(
      key: const ValueKey('sheet-measurements'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Dernières mesures', style: t.textTheme.titleSmall),
        const SizedBox(height: 4),
        if (list.isEmpty)
          Text(
            'Aucune mesure.',
            style: t.textTheme.bodySmall?.copyWith(
              color: t.colorScheme.onSurfaceVariant,
            ),
          )
        else
          for (final m in list) MeasurementTile(m: m),
      ],
    );
  }
}

/// Measurements of a subnet.
class MeasurementsDialog extends StatelessWidget {
  const MeasurementsDialog({required this.subnet, super.key});
  final Subnet subnet;

  static Future<void> show(BuildContext context, Subnet subnet) =>
      showDialog<void>(
        context: context,
        builder: (_) => BlocProvider.value(
          value: context.read<NetCubit>(),
          child: MeasurementsDialog(subnet: subnet),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = context.watch<NetCubit>().state;
    final list = s.measurementsOf(subnetId: subnet.id);
    return AlertDialog(
      title: Text('Mesures — ${subnet.name}'),
      content: SizedBox(
        width: 560,
        child: list.isEmpty
            ? const Text(
                'Aucune mesure dans ce sous-réseau. Lancez un test depuis '
                'Outils → Débit ou la fiche d’un appareil.',
              )
            : SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SpeedHistoryChart(measurements: list),
                    for (final m in list.take(50)) MeasurementTile(m: m),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}

// ----------------------------------------------------------- dialog ----

/// Compact speed test of one device, from its sheet.
class SpeedTestDialog extends StatelessWidget {
  const SpeedTestDialog({required this.device, super.key});
  final Device device;

  static Future<void> show(BuildContext context, Device d) {
    final net = context.read<NetCubit>();
    return showDialog<void>(
      context: context,
      builder: (_) => BlocProvider.value(
        value: net,
        child: BlocProvider(
          create: (_) {
            final cubit = SpeedTestCubit(net);
            unawaited(cubit.init());
            return cubit;
          },
          child: SpeedTestDialog(device: d),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final net = context.watch<NetCubit>().state;
    final speed = context.watch<SpeedTestCubit>().state;
    final cubit = context.read<SpeedTestCubit>();
    final t = Theme.of(context);
    final canRun = !net.demo && net.busy == null && !speed.running;
    final port = net.data.speed.iperfPort;
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${device.label} · ${device.ip}', style: t.textTheme.bodyMedium),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              key: const ValueKey('speed-dialog-latency'),
              icon: const Icon(Icons.network_ping),
              label: const Text('Latence (ping)'),
              onPressed: canRun
                  ? () => unawaited(cubit.runLatency(device))
                  : null,
            ),
            if (speed.hasIperf3)
              FilledButton.tonalIcon(
                key: const ValueKey('speed-dialog-iperf'),
                icon: const Icon(Icons.compare_arrows),
                label: Text('Débit iperf3 (port $port)'),
                onPressed: canRun
                    ? () => unawaited(cubit.runIperf(device.ip, port))
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          net.demo
              ? _demoText
              : 'Pour un téléphone, ouvrez la page de test depuis '
                    'Outils → Débit → Autre appareil (navigateur).',
          style: t.textTheme.bodySmall,
        ),
        if (speed.running) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
          Text(speed.phase ?? ''),
        ] else if (speed.message != null) ...[
          const SizedBox(height: 10),
          Text(speed.message!, style: TextStyle(color: t.colorScheme.error)),
        ],
        const SizedBox(height: 12),
        LatestMeasurements(device: device),
      ],
    );
    final title = Text('Tester le débit', style: t.textTheme.titleLarge);
    if (MediaQuery.sizeOf(context).width < 600) {
      return Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(title: const Text('Tester le débit')),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: body,
          ),
        ),
      );
    }
    return AlertDialog(
      title: title,
      content: SizedBox(width: 520, child: SingleChildScrollView(child: body)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}
