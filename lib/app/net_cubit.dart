import 'dart:async';
import 'dart:io';

import 'package:bloc/bloc.dart';

import 'package:netconfig/core/accounting.dart';
import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/demo.dart';
import 'package:netconfig/core/drivers.dart';
import 'package:netconfig/core/geo.dart';
import 'package:netconfig/core/groups.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/core/store.dart';
import 'package:netconfig/core/text.dart';
import 'package:netconfig/net/fingerprint.dart';
import 'package:netconfig/net/net_tools.dart';
import 'package:netconfig/net/notify.dart';

export 'package:netconfig/core/groups.dart' show newId;

class NetState {
  const NetState({
    required this.data,
    this.rev = 0,
    this.busy,
    this.progress,
    this.ready = false,
    this.demo = false,
    this.localNets = const [],
    this.gateway,
    this.status = const {},
    this.alert,
  });

  final NetData data;

  /// Bumped on every change; the data itself is mutated in place.
  final int rev;

  /// Description of the long task in progress, if any.
  final String? busy;
  final double? progress;
  final bool ready;
  final bool demo;
  final List<LocalNet> localNets;
  final String? gateway;

  /// Connector id → last polling error (absent when healthy).
  final Map<String, String> status;
  final String? alert;

  Period get period => Period.current(DateTime.now(), data.plan.billingDay);

  Map<String, Traffic> get usage =>
      data.ledger.between(period.start, period.end);

  Subnet? subnetOf(String ip) =>
      data.subnets.where((s) => s.range?.contains(ip) ?? false).firstOrNull;

  /// Groups [d] belongs to, sorted by name.
  List<DeviceGroup> groupsOf(Device d) => groupsContaining(d, data.groups);

  DeviceGroup? groupById(String id) =>
      data.groups.where((g) => g.id == id).firstOrNull;

  /// Measurements of a device or of a subnet (or all), newest first.
  List<Measurement> measurementsOf({String? deviceId, String? subnetId}) => [
    for (final m in data.measurements.reversed)
      if ((deviceId == null || m.deviceId == deviceId) &&
          (subnetId == null || m.subnetId == subnetId))
        m,
  ];

  /// Latest successful measurement with a download rate; the rates
  /// declared by a browser are left out unless [includeBrowser].
  Measurement? lastFor({
    String? deviceId,
    String? subnetId,
    bool includeBrowser = false,
  }) => measurementsOf(deviceId: deviceId, subnetId: subnetId)
      .where(
        (m) =>
            m.downKbps != null &&
            !m.failed &&
            (includeBrowser || m.kind != MeasureKind.browser),
      )
      .firstOrNull;

  /// The device that is this machine, when it is in the list.
  Device? get thisMachine {
    final ips = demo
        ? {demoLocalIp}
        : {for (final n in localNets) n.address};
    return data.devices.where((d) => ips.contains(d.ip)).firstOrNull;
  }

  /// The local network through which the gateway is reached (the first
  /// one when unknown). In the demo, the « Poste comptabilité ».
  LocalNet? get lanForGateway {
    if (demo) {
      return LocalNet('eth0', demoLocalIp, Cidr.tryParse('192.168.10.0/24')!);
    }
    final gw = gateway;
    return localNets.where((n) => gw != null && n.cidr.contains(gw))
            .firstOrNull ??
        localNets.firstOrNull;
  }
}

/// What the speed cubits need of [NetCubit]; faked in tests.
abstract interface class MeasurementHost {
  NetState get state;
  Stream<NetState> get stream;

  /// Records [m] (subnet and local address filled in); returns it.
  Future<Measurement> addMeasurement(Measurement m);
}

/// Sends a message over SSH through connector [c].
typedef MessageSender = Future<SendResult> Function(Connector c, NetMessage m);

/// One recipient of a message, with the channel chosen for it.
class PlannedDelivery {
  const PlannedDelivery(this.device, this.choice, {this.sameHostAs});
  final Device device;
  final ChannelChoice choice;

  /// Label of the earlier recipient reached through the same access point:
  /// this one is not sent again.
  final String? sameHostAs;

  bool get reachable => choice.channel.reachable && sameHostAs == null;
}

class NetCubit extends Cubit<NetState> implements MeasurementHost {
  NetCubit(
    this._store, {
    LocalNotifier? notifier,
    MessageSender? sshSender,
    bool? localNotify,
  }) : _notifier = notifier ?? LocalNotifier(),
       _sshSender = sshSender ?? ((c, m) => LinuxDriver(c).notify(m)),
       _localNotify = localNotify ?? Platform.isLinux,
       super(NetState(data: NetData()));

  final Store? _store;
  final LocalNotifier _notifier;
  final MessageSender _sshSender;

  /// Whether this machine can show a notification (Linux only).
  final bool _localNotify;
  bool _cancelMessage = false;
  Timer? _timer;
  bool _polling = false;

  NetData get _d => state.data;

  void _emit({
    String? busy,
    double? progress,
    bool keepBusy = false,
    String? alert,
    Map<String, String>? status,
    bool? demo,
    NetData? data,
  }) {
    if (isClosed) return;
    emit(
      NetState(
        data: data ?? state.data,
        rev: state.rev + 1,
        busy: keepBusy ? state.busy : busy,
        progress: keepBusy ? state.progress : progress,
        ready: true,
        demo: demo ?? state.demo,
        localNets: state.localNets,
        gateway: state.gateway,
        status: status ?? state.status,
        alert: alert,
      ),
    );
  }

  Future<void> _save() async {
    if (state.demo) return;
    await _store?.save(_d);
  }

  Future<void> init() async {
    final data = await _store?.load() ?? NetData();
    final nets = await localNetworks();
    final gw = await defaultGateway();
    emit(
      NetState(data: data, ready: true, localNets: nets, gateway: gw, rev: 1),
    );
    _timer = Timer.periodic(const Duration(minutes: 2), (_) => poll());
    unawaited(poll());
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    return super.close();
  }

  // ------------------------------------------------------------- demo ----

  void enterDemo() => _emit(data: demoData(), demo: true);

  Future<void> leaveDemo() async {
    final data = await _store?.load() ?? NetData();
    _emit(data: data, demo: false);
  }

  // -------------------------------------------------------- discovery ----

  /// Scans [cidr], merges the hosts found and recognises new devices.
  Future<void> scan(Cidr cidr) async {
    if (state.busy != null || state.demo) return;
    _emit(busy: 'Recherche des appareils sur $cidr…', progress: 0);
    try {
      final found = await discover(
        cidr,
        onProgress: (done, total) {
          if (done % 8 == 0 || done == total) {
            _emit(
              busy: 'Recherche des appareils sur $cidr…',
              progress: done / total,
            );
          }
        },
      );
      final now = DateTime.now();
      for (final d in _d.devices) {
        if (cidr.contains(d.ip)) d.online = false;
      }
      final toIdentify = <Device>[];
      for (final h in found) {
        var d = _d.devices
            .where((d) => h.mac.isNotEmpty ? d.mac == h.mac : d.ip == h.ip)
            .firstOrNull;
        d ??= _d.devices
            .where((d) => d.ip == h.ip && d.mac.isEmpty)
            .firstOrNull;
        if (d == null) {
          d = Device(id: newId(), ip: h.ip);
          _d.devices.add(d);
          toIdentify.add(d);
        } else if (d.kind == DeviceKind.unknown && d.autoKind) {
          toIdentify.add(d);
        }
        d
          ..ip = h.ip
          ..online = true
          ..lastSeen = now
          ..latencyMs = h.latencyMs;
        if (h.mac.isNotEmpty) d.mac = h.mac;
        if (h.hostname.isNotEmpty) d.hostname = h.hostname;
        if (h.vendor.isNotEmpty) d.vendor = h.vendor;
      }
      if (!_d.subnets.any((s) => s.range?.overlaps(cidr) ?? false)) {
        _d.subnets.add(
          Subnet(id: newId(), name: 'Réseau $cidr', cidr: cidr.toString()),
        );
      }
      var done = 0;
      var next = 0;
      Future<void> worker() async {
        while (next < toIdentify.length) {
          final d = toIdentify[next++];
          await _identify(d);
          _emit(
            busy: 'Reconnaissance des appareils…',
            progress: ++done / toIdentify.length,
          );
        }
      }

      if (toIdentify.isNotEmpty) {
        _emit(busy: 'Reconnaissance des appareils…', progress: 0);
        await Future.wait(List.generate(4, (_) => worker()));
      }
      await _save();
      _emit(alert: '${found.length} appareil(s) actif(s) sur $cidr');
    } on Object catch (e) {
      _emit(alert: 'Échec du scan : $e');
    }
  }

  Future<void> _identify(Device d) async {
    final ports = await scanPorts(d.ip);
    d.ports = [for (final p in ports) p.port];
    final ev = await probe(
      d.ip,
      ports: d.ports,
      vendor: d.vendor,
      isGateway: d.ip == state.gateway,
    );
    final fp = classify(ev);
    if (d.autoKind) d.kind = fp.kind;
    d.extra
      ..remove('Système')
      ..remove('Page web')
      ..remove('SSH')
      ..remove(suggestedKey);
    if (fp.platform.isNotEmpty) {
      d.extra['Système'] = fp.certain
          ? fp.platform
          : '${fp.platform} (supposé)';
    }
    if (ev.httpTitle.isNotEmpty) d.extra['Page web'] = _clean(ev.httpTitle);
    if (ev.sshBanner.isNotEmpty) d.extra['SSH'] = _clean(ev.sshBanner);
    if (fp.connector != null) d.extra[suggestedKey] = fp.connector!.name;
  }

  /// Key of the connector type suggested by recognition, in [Device.extra].
  static const suggestedKey = '_connecteur';

  /// Banners come from untrusted devices: keep short printable text only.
  static String _clean(String s) => cleanBanner(s);

  Future<void> identify(Device d) async {
    if (state.busy != null || state.demo) return;
    _emit(busy: 'Analyse de ${d.label}…');
    await _identify(d);
    await _save();
    _emit();
  }

  // ------------------------------------------------------------- CRUD ----

  Future<void> saveDevice(Device d) async {
    if (!_d.devices.contains(d)) _d.devices.add(d);
    await _save();
    _emit(keepBusy: true);
  }

  Future<void> deleteDevice(Device d) async {
    _d.devices.remove(d);
    for (final g in _d.groups) {
      g.memberIds.remove(d.id);
    }
    for (final o in _d.devices) {
      if (o.parentId == d.id) o.parentId = null;
    }
    await _save();
    _emit(keepBusy: true);
  }

  Future<void> saveSubnet(Subnet s) async {
    if (!_d.subnets.contains(s)) _d.subnets.add(s);
    await _save();
    _emit(keepBusy: true);
  }

  Future<void> deleteSubnet(Subnet s) async {
    _d.subnets.remove(s);
    await _save();
    _emit(keepBusy: true);
  }

  Future<void> saveConnector(Connector c) async {
    if (!_d.connectors.contains(c)) _d.connectors.add(c);
    await _save();
    _emit(keepBusy: true);
    unawaited(poll());
  }

  Future<void> deleteConnector(Connector c) async {
    _d.connectors.remove(c);
    for (final d in _d.devices) {
      if (d.connectorId == c.id) d.connectorId = null;
    }
    await _save();
    _emit(keepBusy: true);
  }

  Future<void> savePlan() async {
    await _save();
    _emit(keepBusy: true);
  }

  // ----------------------------------------------------------- groups ----
  // Groups only sort and filter: no operation here calls a Driver or runs
  // a command.

  /// Creates or updates [g] after cleaning and validating it; returns the
  /// error message, or null once saved. Members are limited to known
  /// devices.
  Future<String?> saveGroup(DeviceGroup g) async {
    if (!groupIdPattern.hasMatch(g.id)) {
      return 'Identifiant de groupe invalide.';
    }
    final index = _d.groups.indexWhere((x) => x.id == g.id);
    final name = cleanGroupName(g.name);
    final error =
        validateGroupName(name, _d.groups, selfId: g.id) ??
        (index < 0 ? validateGroupCount(_d.groups.length) : null);
    if (error != null) return error;
    final known = {for (final d in _d.devices) d.id};
    final clean = DeviceGroup(
      id: g.id,
      name: name,
      kind: g.kind,
      colorIndex: g.colorIndex.clamp(0, groupColorCount - 1),
      notes: cleanGroupNotes(g.notes),
      memberIds: g.memberIds.where(known.contains).toSet(),
    );
    if (index < 0) {
      _d.groups.add(clean);
    } else {
      _d.groups[index] = clean;
    }
    await _save();
    _emit(keepBusy: true);
    return null;
  }

  /// Deletes a group; its devices stay.
  Future<void> deleteGroup(String id) async {
    _d.groups.removeWhere((g) => g.id == id);
    await _save();
    _emit(keepBusy: true);
  }

  /// Makes [d] a member of exactly the groups [ids].
  Future<void> setGroupsOf(Device d, Set<String> ids) async {
    if (!_d.devices.contains(d)) return;
    for (final g in _d.groups) {
      if (ids.contains(g.id)) {
        g.memberIds.add(d.id);
      } else {
        g.memberIds.remove(d.id);
      }
    }
    await _save();
    _emit(keepBusy: true);
  }

  /// Adds the known devices among [ids] to group [gid].
  Future<void> addToGroup(String gid, Iterable<String> ids) async {
    final g = state.groupById(gid);
    if (g == null) return;
    final known = {for (final d in _d.devices) d.id};
    var added = 0;
    for (final id in ids) {
      if (known.contains(id) && g.memberIds.add(id)) added++;
    }
    await _save();
    _emit(keepBusy: true, alert: '$added appareil(s) ajouté(s) à ${g.name}');
  }

  /// Removes the devices [ids] from group [gid].
  Future<void> removeFromGroup(String gid, Iterable<String> ids) async {
    final g = state.groupById(gid);
    if (g == null) return;
    var removed = 0;
    for (final id in ids) {
      if (g.memberIds.remove(id)) removed++;
    }
    await _save();
    _emit(keepBusy: true, alert: '$removed appareil(s) retiré(s) de ${g.name}');
  }

  // -------------------------------------------------------- positions ----
  // Only typed, GPS or sketched positions are stored; estimated ones are
  // computed for the map (placement.dart) and never saved.

  /// Places [d] at [at] by hand. With [sketchAccuracyM], the point was
  /// chosen on the schematic background (approximate). Returns false, and
  /// changes nothing, when the values are invalid or [d] is unknown.
  /// A sketch never replaces a typed or GPS position (returns false); the
  /// stored altitude is kept when [altM] is not given.
  Future<bool> placeDevice(
    Device d,
    LatLon at, {
    double? altM,
    double? sketchAccuracyM,
  }) async {
    if (!_d.devices.contains(d)) return false;
    final old = d.position;
    if (sketchAccuracyM != null && old != null && !old.sketch) return false;
    final pos = GeoPos.tryCreate(
      at.lat,
      at.lon,
      altM: altM ?? old?.altM,
      accuracyM: sketchAccuracyM,
      sketch: sketchAccuracyM != null,
      updated: DateTime.now(),
    );
    if (pos == null) return false;
    d.position = pos;
    await _save();
    _emit(keepBusy: true);
    return true;
  }

  /// Sets (or clears, with null) the position of [d] after validating it
  /// again; an estimated or invalid position is refused (returns false).
  Future<bool> setPosition(Device d, GeoPos? pos) async {
    if (!_d.devices.contains(d)) return false;
    GeoPos? clean;
    if (pos != null) {
      if (pos.source == PositionSource.estimated) return false;
      clean = GeoPos.tryCreate(
        pos.at.lat,
        pos.at.lon,
        source: pos.source,
        altM: pos.altM,
        accuracyM: pos.accuracyM,
        sketch: pos.sketch,
        updated: pos.updated ?? DateTime.now(),
      );
      if (clean == null) return false;
    }
    d.position = clean;
    await _save();
    _emit(keepBusy: true);
    return true;
  }

  Future<void> clearPosition(Device d) async {
    await setPosition(d, null);
  }

  // --------------------------------------------------------- messages ----
  // Text typed for a message never enters a command: see messages.dart.

  /// Addresses of this machine (in the demo, the « Poste comptabilité »).
  Set<String> get _localIps =>
      state.demo ? {demoLocalIp} : {for (final n in state.localNets) n.address};

  /// Recipients of [t] and how each one would be reached; no side effect.
  /// Devices sharing an access point after the first are marked
  /// [PlannedDelivery.sameHostAs].
  List<PlannedDelivery> planDelivery(MessageTarget t) {
    final firstByKey = <String, String>{};
    final local = _localIps;
    final out = <PlannedDelivery>[];
    for (final d in resolveRecipients(t, _d)) {
      final choice = channelFor(
        d,
        _d.connectors,
        local,
        localNotify: _localNotify,
      );
      final key = choice.accessKey;
      String? dup;
      if (key != null) {
        dup = firstByKey[key];
        firstByKey[key] ??= d.label;
      }
      out.add(PlannedDelivery(d, choice, sameHostAs: dup));
    }
    return out;
  }

  /// Asks the message being sent to stop after the current device.
  void cancelMessage() => _cancelMessage = true;

  /// Cleans, validates (ArgumentError with the French message) and sends a
  /// message to [target], one device after the other. Returns the message
  /// added to the journal, or null when another task is running. In the
  /// demo nothing is run nor saved: deliveries are « simulated ».
  Future<NetMessage?> sendMessage({
    required MessageTarget target,
    required String title,
    String body = '',
    MessageUrgency urgency = MessageUrgency.normal,
  }) async {
    final cleanTitle = MessageText.cleanTitle(title);
    final cleanBody = MessageText.cleanBody(body);
    final error = MessageText.validate(cleanTitle, cleanBody);
    if (error != null) throw ArgumentError(error);
    if (state.busy != null) return null;
    final plan = planDelivery(target);
    final m = NetMessage(
      id: newId(),
      createdAt: DateTime.now(),
      title: cleanTitle,
      body: cleanBody,
      urgency: urgency,
      target: target,
    );
    _cancelMessage = false;
    const label = 'Envoi du message…';
    _emit(busy: label, progress: 0);
    try {
      var done = 0;
      for (final p in plan) {
        final d = p.device;
        SendResult r;
        if (_cancelMessage) {
          r = const SendResult(DeliveryStatus.skipped, 'Annulé');
        } else if (p.sameHostAs != null) {
          r = SendResult(
            DeliveryStatus.skipped,
            'Même hôte que ${p.sameHostAs}',
          );
        } else if (!p.choice.channel.reachable) {
          r = SendResult(DeliveryStatus.skipped, p.choice.reason);
        } else if (state.demo) {
          r = const SendResult(DeliveryStatus.simulated, 'Simulé (démo)');
        } else {
          try {
            r = p.choice.channel == MessageChannel.local
                ? await _notifier.send(m)
                : await _sshSender(p.choice.connector!, m);
          } on Object catch (e) {
            r = SendResult(DeliveryStatus.failed, '$e');
          }
        }
        m.deliveries.add(
          Delivery(
            deviceId: d.id,
            deviceLabel: d.label,
            channel: p.choice.channel,
            status: r.status,
            detail: r.detail,
          ),
        );
        _emit(busy: label, progress: ++done / plan.length);
      }
      _d.messages.add(m);
      capMessages(_d.messages);
      // Also keeps an SSH host key pinned during the sending.
      try {
        await _save();
      } on Object {
        // The journal stays in memory; the next save retries.
      }
    } finally {
      _cancelMessage = false;
      _emit(alert: 'Message « ${m.title} » : ${m.summary}');
    }
    return m;
  }

  Future<void> deleteMessage(String id) async {
    _d.messages.removeWhere((m) => m.id == id);
    await _save();
    _emit(keepBusy: true);
  }

  Future<void> clearMessages() async {
    _d.messages.clear();
    await _save();
    _emit(keepBusy: true);
  }

  // ----------------------------------------------------- measurements ----
  // Speed tests run in SpeedTestCubit and SpeedPageCubit; only their
  // results are kept here.

  @override
  Future<Measurement> addMeasurement(Measurement m) async {
    if (m.subnetId == null) {
      final source = m.sourceIp;
      if (source != null) {
        m.subnetId = state.subnetOf(source)?.id;
      } else {
        final lan = state.lanForGateway;
        if (lan != null) {
          m.subnetId = state.subnetOf(lan.address)?.id;
          m.details['Adresse locale'] = lan.address;
        }
      }
    }
    _d.measurements.add(m);
    capMeasurements(_d.measurements);
    await _save();
    _emit(keepBusy: true);
    return m;
  }

  Future<void> deleteMeasurement(String id) async {
    _d.measurements.removeWhere((m) => m.id == id);
    await _save();
    _emit(keepBusy: true);
  }

  Future<void> clearMeasurements() async {
    _d.measurements.clear();
    await _save();
    _emit(keepBusy: true);
  }

  Future<void> saveSpeedSettings(SpeedSettings s) async {
    _d.speed = SpeedSettings.tryFromJson(s.toJson());
    await _save();
    _emit(keepBusy: true);
  }

  // ------------------------------------------------------- connectors ----

  Set<String> _overQuota() {
    final usage = state.usage;
    return {
      for (final s in _d.subnets)
        if (overQuota(s, usage[s.id] ?? const Traffic()) &&
            s.quotaAction == QuotaAction.throttle)
          s.id,
    };
  }

  ShapeRequest _request() => ShapeRequest(
    subnets: _d.subnets,
    overQuota: _overQuota(),
    throttleKbps: _d.plan.throttleKbps,
  );

  Future<Map<String, String>> test(Connector c) async {
    final info = await Driver.of(c).info();
    await _save(); // The SSH host key may have just been pinned.
    return info;
  }

  Future<String> configOf(Connector c) => Driver.of(c).configDump();

  String previewLimits(Connector c) => Driver.of(c).preview(_request());

  Future<void> applyLimits(Connector c) async {
    final r = _request();
    await Driver.of(c).apply(r);
    if (c.type == ConnectorType.mikrotik) {
      c.applied = [for (final s in r.subnets) s.id];
    }
    _d.enforced = r.overQuota;
    await _save();
    _emit(keepBusy: true, alert: 'Limites appliquées sur ${c.name}');
  }

  Future<void> removeLimits(Connector c) async {
    await Driver.of(c).remove(_request());
    c.applied = [];
    await _save();
    _emit(keepBusy: true, alert: 'Limites retirées de ${c.name}');
  }

  /// Merges the clients known by [c] (DHCP leases, stations) into the tree.
  Future<int> importClients(Connector c) async {
    final clients = await Driver.of(c).clients();
    final host = _d.devices.where((d) => d.ip == c.host).firstOrNull;
    final hangsUnder = c.type == ConnectorType.airos && host != null
        ? host.id
        : null;
    var added = 0;
    for (final cl in clients) {
      if (Cidr.ipToInt(cl.ip) == null) continue;
      var d = _d.devices
          .where((d) => cl.mac.isNotEmpty ? d.mac == cl.mac : d.ip == cl.ip)
          .firstOrNull;
      d ??= _d.devices.where((d) => d.ip == cl.ip).firstOrNull;
      if (d == null) {
        d = Device(id: newId(), ip: cl.ip);
        _d.devices.add(d);
        added++;
      }
      if (cl.mac.isNotEmpty) d.mac = cl.mac;
      if (cl.hostname.isNotEmpty) d.hostname = NetCubit._clean(cl.hostname);
      cl.extra?.forEach((k, v) => d!.extra[k] = NetCubit._clean(v));
      if (hangsUnder != null && d.id != hangsUnder) d.parentId ??= hangsUnder;
    }
    await _save();
    _emit(keepBusy: true);
    return added;
  }

  /// Reads the counters of every connector into the usage history and
  /// re-applies limits when a subnet crosses (or leaves) its quota.
  Future<void> poll() async {
    if (_polling || state.demo || !state.ready) return;
    _polling = true;
    try {
      final status = <String, String>{};
      var changed = false;
      for (final c in List.of(_d.connectors)) {
        if (c.type == ConnectorType.web || c.type == ConnectorType.airos) {
          continue;
        }
        try {
          final readings = await Driver.of(c).counters(_d.subnets);
          if (readings.isNotEmpty) {
            _d.ledger.record(readings, DateTime.now());
            changed = true;
          }
        } on Object catch (e) {
          status[c.id] = '$e';
        }
      }
      final over = _overQuota();
      String? alert;
      if (over.length != _d.enforced.length || !over.containsAll(_d.enforced)) {
        for (final c in _d.connectors) {
          if (!c.type.canShape || c.applied.isEmpty) continue;
          if (c.type == ConnectorType.linuxLocal) {
            alert =
                'Un quota a changé d’état : réappliquez les limites '
                '(autorisation administrateur requise).';
            continue;
          }
          try {
            await Driver.of(c).apply(_request());
            _d.enforced = over;
            alert = 'Quotas : limites mises à jour sur ${c.name}';
          } on Object catch (e) {
            status[c.id] = '$e';
          }
        }
        if (!_d.connectors.any(
          (c) => c.type.canShape && c.applied.isNotEmpty,
        )) {
          _d.enforced = over;
        }
        changed = true;
      }
      if (changed) await _save();
      _emit(keepBusy: true, status: status, alert: alert);
    } finally {
      _polling = false;
    }
  }
}
