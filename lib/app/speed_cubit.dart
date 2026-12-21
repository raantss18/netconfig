import 'dart:async';
import 'dart:math' as math;

import 'package:bloc/bloc.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/net/speed_tools.dart';

class SpeedTestState {
  const SpeedTestState({
    this.running = false,
    this.phase,
    this.message,
    this.last,
    this.hasIperf3 = false,
  });

  final bool running;

  /// What is being measured, while [running].
  final String? phase;

  /// Why the last test could not run or failed.
  final String? message;

  /// Measurement recorded by the last test.
  final Measurement? last;
  final bool hasIperf3;

  SpeedTestState copyWith({
    bool? running,
    String? phase,
    String? message,
    Measurement? last,
    bool? hasIperf3,
  }) => SpeedTestState(
    running: running ?? this.running,
    phase: phase,
    message: message,
    last: last ?? this.last,
    hasIperf3: hasIperf3 ?? this.hasIperf3,
  );
}

/// A test running from this machine. It outlives the screen that started
/// it: every [SpeedTestCubit] of the same host follows it (phase, result)
/// and can stop it.
class _Run {
  _Run(this.cancel);

  /// Set for the test towards Internet only.
  final SpeedCancel? cancel;
  String phase = '';

  /// Cubits showing this test, the one that started it included.
  final cubits = <SpeedTestCubit>{};
}

/// Runs one speed test at a time from this machine: pings to the gateway
/// or a device, iperf3 to a device, and the test towards Internet
/// ([runInternet]), which is refused until the user agreed to it in the
/// application ([SpeedSettings.consented]).
///
/// One cubit is created per screen, but the running test belongs to the
/// host: a screen opened during a test shows it, with « Arrêter », and
/// refuses a second one.
class SpeedTestCubit extends Cubit<SpeedTestState> {
  SpeedTestCubit(this._host, {SpeedEngine? engine})
    : _engine = engine ?? IoSpeedEngine(),
      super(_initial(_runs[_host])) {
    _runs[_host]?.cubits.add(this);
  }

  static SpeedTestState _initial(_Run? run) => run == null
      ? const SpeedTestState()
      : SpeedTestState(running: true, phase: run.phase);

  /// Running test of each host.
  static final _runs = Expando<_Run>('speed test runs');

  final MeasurementHost _host;
  final SpeedEngine _engine;

  /// The test started by this cubit, until it ends.
  _Run? _own;

  static const demoRefusal = 'Indisponible en démonstration.';
  static const consentRefusal =
      'Le test vers Internet attend votre accord : lancez-le depuis '
      'Outils → Débit → Cette machine → Internet.';

  /// Stops the running test towards Internet, whichever screen started
  /// it; what was measured is kept.
  void cancel() => _runs[_host]?.cancel?.cancel();

  /// Whether a test from this machine is running (from any screen).
  bool get hostRunning => _runs[_host] != null;

  @override
  Future<void> close() {
    // The test goes on: another screen can follow and stop it.
    _runs[_host]?.cubits.remove(this);
    return super.close();
  }

  /// Looks for iperf3 (hidden source when absent).
  Future<void> init() async {
    final has = await _engine.hasIperf3();
    if (!isClosed) emit(state.copyWith(hasIperf3: has));
  }

  void _show(SpeedTestState s) {
    if (!isClosed) emit(s);
  }

  /// Cubits to tell about the test of this cubit.
  Set<SpeedTestCubit> get _audience => {...?_own?.cubits, this};

  /// Ends the test of this cubit, if any, and shows [message].
  void _say(String message) {
    final cubits = _audience;
    _end();
    for (final c in cubits) {
      c._show(c.state.copyWith(running: false, message: message));
    }
  }

  /// Marks the start of a test of this cubit; [cancel] stops it.
  void _begin([SpeedCancel? cancel]) {
    final run = _own = _Run(cancel)..cubits.add(this);
    _runs[_host] = run;
  }

  void _end() {
    final run = _own;
    if (run == null) return;
    _own = null;
    if (identical(_runs[_host], run)) _runs[_host] = null;
  }

  /// Shows what is being measured. The screen may close the cubit during
  /// a test: the test then goes on and its real result is still recorded.
  void _phase(String phase) {
    _own?.phase = phase;
    for (final c in _audience) {
      c._show(c.state.copyWith(running: true, phase: phase));
    }
  }

  /// Error that prevents any test now, or null.
  String? _refusal() {
    final s = _host.state;
    if (s.demo) return demoRefusal;
    if (s.busy != null || state.running || hostRunning) {
      return 'Une autre tâche est en cours.';
    }
    return null;
  }

  SpeedSettings get _settings => _host.state.data.speed;

  /// Latency, jitter and loss to the gateway.
  Future<Measurement?> runGateway() {
    final gw = _host.state.gateway;
    if (gw == null) {
      final refusal = _refusal();
      _say(refusal ?? 'Passerelle inconnue : aucune route par défaut.');
      return Future.value();
    }
    return _latency(gw, 'Passerelle $gw');
  }

  /// Latency, jitter and loss to device [d].
  Future<Measurement?> runLatency(Device d) => _latency(d.ip, d.label);

  Future<Measurement?> _latency(String ip, String label) async {
    final refusal = _refusal();
    if (refusal != null) {
      _say(refusal);
      return null;
    }
    if (!isValidSpeedHost(ip)) {
      _say('Adresse invalide : $ip');
      return null;
    }
    _begin();
    _phase('Latence vers $label…');
    Measurement m;
    final id = _deviceId(ip);
    try {
      final samples = await _engine.pingSamples(
        ip,
        count: _settings.profile.pings,
      );
      final st = computeLinkStats(samples);
      m = Measurement(
        id: newId(),
        at: DateTime.now(),
        kind: MeasureKind.local,
        target: label,
        deviceId: id,
        latencyMs: st.avgMs,
        jitterMs: st.jitterMs,
        lossPct: st.lossPct,
        error: st.received == 0 ? 'Aucune réponse au ping.' : null,
        details: {
          'Outil': 'ping',
          'Envois': '${st.sent}',
          if (st.minMs != null)
            'Min / max':
                '${st.minMs!.toStringAsFixed(1)} / '
                '${st.maxMs!.toStringAsFixed(1)} ms',
        },
      );
    } on Object catch (e) {
      m = _failure(MeasureKind.local, label, id, '$e');
    }
    return await _record(m);
  }

  /// Throughput between this machine and an iperf3 server ([target] must
  /// be an IPv4 address, [port] 1024–65535). The port is probed first.
  Future<Measurement?> runIperf(String target, int port) async {
    final refusal = _refusal();
    if (refusal != null) {
      _say(refusal);
      return null;
    }
    if (!isValidSpeedHost(target)) {
      _say('Adresse IPv4 invalide.');
      return null;
    }
    if (!isValidIperfPort(port)) {
      _say('Port invalide : de 1024 à 65535.');
      return null;
    }
    _begin();
    _phase('Recherche d’iperf3…');
    if (!await _engine.hasIperf3()) {
      _say('iperf3 n’est pas installé sur cette machine.');
      return null;
    }
    _phase('Connexion à $target:$port…');
    if (!await _engine.probePort(target, port)) {
      _say(
        'Aucun serveur iperf3 ne répond sur $target:$port. Lancez '
        '« iperf3 -s » sur l’appareil.',
      );
      return null;
    }
    final id = _deviceId(target);
    final label =
        _host.state.data.devices
            .where((d) => d.ip == target)
            .firstOrNull
            ?.label ??
        target;
    final p = _settings.profile;
    final streams = _settings.streams;
    Measurement m;
    try {
      _phase('Envoi vers $label…');
      final up = await _engine.iperf(
        target,
        port,
        seconds: p.seconds,
        streams: streams,
      );
      _phase('Réception depuis $label…');
      final down = await _engine.iperf(
        target,
        port,
        seconds: p.seconds,
        streams: streams,
        reverse: true,
      );
      final error = up.error ?? down.error;
      m = Measurement(
        id: newId(),
        at: DateTime.now(),
        kind: MeasureKind.lan,
        target: '$label:$port',
        deviceId: id,
        downKbps: down.receivedKbps,
        upKbps: up.receivedKbps,
        error: error,
        details: {
          'Outil': 'iperf3',
          'Flux': '$streams',
          'Durée': '${p.seconds} s par sens',
          if (up.retransmits != null) 'Retransmissions': '${up.retransmits}',
        },
      );
    } on Object catch (e) {
      m = _failure(MeasureKind.lan, target, id, '$e');
    }
    return await _record(m);
  }

  /// Latency, download (with the latency under load), then upload between
  /// this machine and the test server towards Internet. Nothing is sent
  /// before [SpeedSettings.consented]. A failure during a phase records
  /// what was measured before it, with the error.
  Future<Measurement?> runInternet() async {
    final refusal = _refusal();
    if (refusal != null) {
      _say(refusal);
      return null;
    }
    final s = _settings;
    if (!s.consented) {
      _say(consentRefusal);
      return null;
    }
    final baseText = s.effectiveBase;
    final pingHost = s.effectivePingHost;
    if (!isValidSpeedBase(baseText) ||
        !isValidPingHost(pingHost) ||
        !isValidSpeedHost(pingHost)) {
      _say('Réglages du test vers Internet invalides.');
      return null;
    }
    final base = Uri.parse(baseText);
    final server = base.host;
    final p = s.profile;
    final cancel = SpeedCancel();
    _begin(cancel);
    var used = 0;
    double? idle;
    double? jitter;
    double? loss;
    double? loaded;
    int? down;
    int? up;
    String? error;
    var latencyTool = 'ping $pingHost';
    var httpPing = false;
    try {
      _phase('Latence vers Internet ($pingHost)…');
      LinkStats st;
      try {
        st = computeLinkStats(
          await _engine.pingSamples(pingHost, count: p.pings, cancel: cancel),
        );
      } on Object {
        st = const LinkStats(sent: 0, received: 0);
      }
      if (st.received == 0 && !cancel.isCancelled) {
        // ICMP blocked or ping missing: time small HTTP requests instead.
        httpPing = true;
        latencyTool = 'HTTP ($server)';
        _phase('Latence vers $server (HTTP)…');
        st = computeLinkStats(
          await _engine.httpLatency(base, count: p.pings, cancel: cancel),
        );
        used += (p.pings + 1) * 1000;
      }
      idle = st.avgMs;
      jitter = st.jitterMs;
      loss = st.lossPct;
      if (cancel.isCancelled) throw const SpeedTestException('Test arrêté.');

      _phase('Réception depuis $server…');
      final loadCount = math.max(4, p.seconds * 2);
      // Never fails: a lost latency under load only hides that value.
      final loadedPing =
          (httpPing
                  ? _engine.httpLatency(base, count: loadCount, cancel: cancel)
                  : _engine.pingSamples(
                      pingHost,
                      count: loadCount,
                      cancel: cancel,
                    ))
              .then<List<double?>>(
                (v) => v,
                onError: (Object _) => <double?>[],
              );
      final HttpTransfer dl;
      try {
        dl = await _engine.download(
          base,
          bytes: p.bytes,
          streams: s.streams,
          maxDuration: Duration(seconds: p.seconds),
          cancel: cancel,
        );
      } on SpeedTestException catch (e) {
        used += e.bytes;
        rethrow;
      }
      used += dl.bytes;
      down = dl.kbps;
      try {
        // « Arrêter » does not wait for the pings under load.
        final samples = await Future.any([
          loadedPing.timeout(Duration(seconds: p.seconds + 15)),
          cancel.whenCancelled.then((_) => <double?>[]),
        ]);
        loaded = computeLinkStats(samples).avgMs;
      } on Object {
        loaded = null;
      }
      if (httpPing) used += (loadCount + 1) * 1000;
      if (cancel.isCancelled) throw const SpeedTestException('Test arrêté.');

      _phase('Envoi vers $server…');
      final HttpTransfer ul;
      try {
        ul = await _engine.upload(
          base,
          bytes: p.bytes,
          streams: s.streams,
          maxDuration: Duration(seconds: p.seconds),
          cancel: cancel,
        );
      } on SpeedTestException catch (e) {
        used += e.bytes;
        rethrow;
      }
      used += ul.bytes;
      up = ul.kbps;
      if (cancel.isCancelled) error = 'Test arrêté.';
    } on Object catch (e) {
      error = '$e';
    }
    final bloat = bufferbloatOf(idle, loaded);
    final m = Measurement(
      id: newId(),
      at: DateTime.now(),
      kind: MeasureKind.local,
      target: 'Internet · $server',
      server: server,
      bytesUsed: used,
      downKbps: down,
      upKbps: up,
      latencyMs: idle,
      jitterMs: jitter,
      lossPct: httpPing ? null : loss,
      loadedLatencyMs: loaded,
      error: error,
      details: {
        'Serveur': server,
        'Latence': latencyTool,
        'Profil': p.label,
        'Flux': '${s.streams}',
        'Volume': '${(used / 1e6).toStringAsFixed(1)} Mo',
        if (bloat != null) 'Hausse sous charge': bloat.label,
      },
    );
    return await _record(m);
  }

  String? _deviceId(String ip) =>
      _host.state.data.devices.where((d) => d.ip == ip).firstOrNull?.id;

  Measurement _failure(
    MeasureKind kind,
    String target,
    String? deviceId,
    String error,
  ) => Measurement(
    id: newId(),
    at: DateTime.now(),
    kind: kind,
    target: target,
    deviceId: deviceId,
    error: error,
  );

  Future<Measurement?> _record(Measurement m) async {
    final cubits = _audience;
    final Measurement saved;
    try {
      saved = await _host.addMeasurement(m);
    } finally {
      _end();
    }
    for (final c in cubits) {
      c._show(
        SpeedTestState(
          last: saved,
          message: saved.error,
          hasIperf3: c.state.hasIperf3,
        ),
      );
    }
    return saved;
  }
}
