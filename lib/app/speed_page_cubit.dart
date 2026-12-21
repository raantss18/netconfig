import 'dart:async';
import 'dart:io';

import 'package:bloc/bloc.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/net/net_tools.dart';
import 'package:netconfig/net/speed_server.dart';

/// Opens a page server; replaced in tests.
typedef SpeedPageStarter = Future<SpeedPageHandle> Function({
  required InternetAddress address,
  required List<Cidr> allowed,
  required Duration lifetime,
  required SpeedProfile profile,
});

Future<SpeedPageHandle> _startServer({
  required InternetAddress address,
  required List<Cidr> allowed,
  required Duration lifetime,
  required SpeedProfile profile,
}) => SpeedPageServer.start(
  address: address,
  allowed: allowed,
  lifetime: lifetime,
  profile: profile,
);

class SpeedPageState {
  const SpeedPageState({
    this.url,
    this.expiresAt,
    this.allowed = const [],
    this.opening = false,
    this.received = 0,
    this.last,
    this.error,
  });

  /// Address of the open page; null when closed.
  final Uri? url;
  final DateTime? expiresAt;
  final List<Cidr> allowed;
  final bool opening;

  /// Results received since the page was opened.
  final int received;
  final Measurement? last;
  final String? error;

  bool get isOpen => url != null;
}

/// The local test page (one at most), shared by the whole app. Closed
/// when the demo is entered or left, and at expiry.
class SpeedPageCubit extends Cubit<SpeedPageState> {
  SpeedPageCubit(this._host, {SpeedPageStarter? starter})
    : _starter = starter ?? _startServer,
      super(const SpeedPageState()) {
    _demo = _host.state.demo;
    _netSub = _host.stream.listen((s) {
      if (s.demo != _demo) {
        _demo = s.demo;
        _demoChanges++;
        unawaited(stop());
      }
    });
  }

  final MeasurementHost _host;
  final SpeedPageStarter _starter;
  late bool _demo;

  /// Counts demo toggles, so an [open] that was waiting for its server
  /// sees that the demo was entered or left meanwhile (even twice).
  var _demoChanges = 0;
  late final StreamSubscription<NetState> _netSub;
  SpeedPageHandle? _page;
  StreamSubscription<SpeedPageResult>? _resultSub;

  /// Local networks the page may listen on.
  List<LocalNet> candidates() => speedPageCandidates(_host.state.localNets);

  /// Client ranges the page would answer when listening on [net]; shown
  /// before opening.
  List<Cidr> allowedFor(LocalNet net) =>
      allowedRanges(net, _host.state.data.subnets);

  /// Opens the page on [net] for [minutes] (one of [pageMinutesChoices]).
  Future<void> open(LocalNet net, int minutes) async {
    if (_host.state.demo) {
      emit(const SpeedPageState(error: 'Indisponible en démonstration.'));
      return;
    }
    if (state.isOpen || state.opening) return;
    if (!pageMinutesChoices.contains(minutes)) {
      emit(const SpeedPageState(error: 'Durée invalide.'));
      return;
    }
    if (!candidates().any((c) => c.address == net.address)) {
      emit(const SpeedPageState(error: 'Adresse locale non proposée.'));
      return;
    }
    final allowed = allowedFor(net);
    // The listener above updates _demo as soon as the demo is toggled, so
    // the toggle count is captured here, before waiting for the server.
    final changes = _demoChanges;
    emit(const SpeedPageState(opening: true));
    try {
      final page = await _starter(
        address: InternetAddress(net.address),
        allowed: allowed,
        lifetime: Duration(minutes: minutes),
        profile: _host.state.data.speed.profile,
      );
      if (isClosed || _demoChanges != changes || _host.state.demo) {
        await page.stop();
        if (!isClosed) emit(SpeedPageState(last: state.last));
        return;
      }
      _attach(page);
    } on Object catch (e) {
      if (!isClosed) {
        emit(SpeedPageState(error: 'Impossible d’ouvrir la page : $e'));
      }
    }
  }

  void _attach(SpeedPageHandle page) {
    _page = page;
    _resultSub = page.results.listen((r) => unawaited(handleResult(r)));
    unawaited(
      page.done.then((_) {
        if (_page == page) _closed();
      }),
    );
    emit(
      SpeedPageState(
        url: page.url,
        expiresAt: page.expiresAt,
        allowed: page.allowed,
      ),
    );
  }

  void _closed() {
    _page = null;
    unawaited(_resultSub?.cancel());
    _resultSub = null;
    if (!isClosed) emit(SpeedPageState(last: state.last));
  }

  /// Records a browser result, attached to the device and subnet of the
  /// client address when known. The rates are declared by the device.
  Future<Measurement?> handleResult(SpeedPageResult r) async {
    final s = _host.state;
    if (s.demo) return null;
    final device = s.data.devices.where((d) => d.ip == r.clientIp).firstOrNull;
    final b = r.result;
    final m = Measurement(
      id: newId(),
      at: r.at,
      kind: MeasureKind.browser,
      target: device?.label ?? r.clientIp,
      deviceId: device?.id,
      subnetId: s.subnetOf(r.clientIp)?.id,
      sourceIp: r.clientIp,
      downKbps: b.downKbps,
      upKbps: b.upKbps,
      latencyMs: b.latencyMs,
      jitterMs: b.jitterMs,
      lossPct: b.lossPct,
      details: {
        'Source': 'déclaré par l’appareil',
        if (b.userAgent.isNotEmpty) 'Navigateur': b.userAgent,
      },
    );
    final saved = await _host.addMeasurement(m);
    if (!isClosed && state.isOpen) {
      emit(
        SpeedPageState(
          url: state.url,
          expiresAt: state.expiresAt,
          allowed: state.allowed,
          received: state.received + 1,
          last: saved,
        ),
      );
    }
    return saved;
  }

  /// Closes the page; does nothing when it is not open.
  Future<void> stop() async {
    final page = _page;
    if (page == null) return;
    _closed();
    await page.stop();
  }

  @override
  Future<void> close() async {
    await _netSub.cancel();
    await stop();
    await super.close();
  }
}
