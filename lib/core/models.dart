import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/groups.dart';
import 'package:netconfig/core/text.dart';

enum DeviceKind {
  router('Routeur'),
  accessPoint("Point d'accès"),
  antenna('Antenne / CPE'),
  switchDev('Switch'),
  server('Serveur'),
  computer('Ordinateur'),
  phone('Téléphone'),
  iot('Objet connecté'),
  unknown('Appareil');

  const DeviceKind(this.label);
  final String label;

  bool get isInfra =>
      this == router ||
      this == accessPoint ||
      this == antenna ||
      this == switchDev;
}

class Device {
  Device({
    required this.id,
    required this.ip,
    this.mac = '',
    this.hostname = '',
    this.vendor = '',
    this.name = '',
    this.kind = DeviceKind.unknown,
    this.parentId,
    this.connectorId,
    this.online = false,
    this.lastSeen,
    this.latencyMs,
    List<int>? ports,
    this.notes = '',
    this.autoKind = true,
    Map<String, String>? extra,
  }) : ports = ports ?? [],
       extra = extra ?? {};

  factory Device.fromJson(Map<String, dynamic> j) => Device(
    id: j['id'] as String,
    ip: j['ip'] as String,
    mac: j['mac'] as String? ?? '',
    hostname: j['hostname'] as String? ?? '',
    vendor: j['vendor'] as String? ?? '',
    name: j['name'] as String? ?? '',
    kind: DeviceKind.values.firstWhere(
      (k) => k.name == j['kind'],
      orElse: () => DeviceKind.unknown,
    ),
    parentId: j['parentId'] as String?,
    connectorId: j['connectorId'] as String?,
    lastSeen: j['lastSeen'] == null
        ? null
        : DateTime.tryParse(j['lastSeen'] as String),
    ports: (j['ports'] as List?)?.cast<int>(),
    notes: j['notes'] as String? ?? '',
    autoKind: j['autoKind'] as bool? ?? true,
    extra: (j['extra'] as Map?)?.cast<String, String>(),
  );

  final String id;
  String ip;
  String mac;
  String hostname;
  String vendor;

  /// Name chosen by the user; wins over [hostname].
  String name;
  DeviceKind kind;

  /// Upstream device in the topology tree (router, AP, antenna).
  String? parentId;
  String? connectorId;
  bool online;
  DateTime? lastSeen;
  double? latencyMs;
  List<int> ports;
  String notes;

  /// False once the user chose the kind: recognition no longer changes it.
  bool autoKind;

  /// Free-form details reported by connectors (model, firmware, signal…).
  Map<String, String> extra;

  String get label => name.isNotEmpty
      ? name
      : hostname.isNotEmpty
      ? hostname
      : ip;

  Map<String, dynamic> toJson() => {
    'id': id,
    'ip': ip,
    'mac': mac,
    'hostname': hostname,
    'vendor': vendor,
    'name': name,
    'kind': kind.name,
    'parentId': parentId,
    'connectorId': connectorId,
    'lastSeen': lastSeen?.toIso8601String(),
    'ports': ports,
    'notes': notes,
    'autoKind': autoKind,
    'extra': extra,
  };
}

enum QuotaAction {
  notify('Avertir seulement'),
  throttle('Brider le débit');

  const QuotaAction(this.label);
  final String label;
}

class Subnet {
  Subnet({
    required this.id,
    required this.name,
    required this.cidr,
    this.vlan,
    this.quotaGb,
    this.downKbps,
    this.upKbps,
    this.priority = 4,
    this.quotaAction = QuotaAction.notify,
    this.sharePct,
  });

  factory Subnet.fromJson(Map<String, dynamic> j) => Subnet(
    id: j['id'] as String,
    name: j['name'] as String,
    cidr: j['cidr'] as String,
    vlan: j['vlan'] as int?,
    quotaGb: (j['quotaGb'] as num?)?.toDouble(),
    downKbps: j['downKbps'] as int?,
    upKbps: j['upKbps'] as int?,
    priority: j['priority'] as int? ?? 4,
    quotaAction: QuotaAction.values.firstWhere(
      (a) => a.name == j['quotaAction'],
      orElse: () => QuotaAction.notify,
    ),
    sharePct: (j['sharePct'] as num?)?.toDouble(),
  );

  final String id;
  String name;
  String cidr;
  int? vlan;

  /// Monthly quota in gigabytes; null means unlimited.
  double? quotaGb;

  /// Rate limits in kbit/s; null means unlimited.
  int? downKbps;
  int? upKbps;

  /// 1 = highest priority, 8 = lowest.
  int priority;
  QuotaAction quotaAction;

  /// Fixed share of the subscription (percent) for [CostSplit.fixed].
  double? sharePct;

  Cidr? get range => Cidr.tryParse(cidr);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'cidr': cidr,
    'vlan': vlan,
    'quotaGb': quotaGb,
    'downKbps': downKbps,
    'upKbps': upKbps,
    'priority': priority,
    'quotaAction': quotaAction.name,
    'sharePct': sharePct,
  };
}

enum ConnectorType {
  mikrotik('MikroTik RouterOS', 'API REST (RouterOS 7) : files, baux DHCP'),
  linuxSsh('Passerelle Linux / OpenWrt (SSH)', 'nftables + tc via SSH'),
  linuxLocal('Cette machine (passerelle)', 'nftables + tc en local'),
  omada('TP-Link Omada', 'Contrôleur : clients et trafic (lecture)'),
  airos('Ubiquiti airOS (SSH)', 'État radio et stations (lecture)'),
  web('Interface web (Pharos, autres)', 'Accès direct à la configuration');

  const ConnectorType(this.label, this.hint);
  final String label;
  final String hint;

  bool get canShape =>
      this == mikrotik || this == linuxSsh || this == linuxLocal;
  bool get needsLogin => this != linuxLocal && this != web;
  bool get usesInterfaces => this == linuxSsh || this == linuxLocal;
}

class Connector {
  Connector({
    required this.id,
    required this.name,
    required this.type,
    this.host = '',
    this.port,
    this.username = '',
    this.password = '',
    this.tls = true,
    this.allowSelfSigned = false,
    this.lanIf = '',
    this.wanIf = '',
    this.linkDownKbps,
    this.linkUpKbps,
    this.hostKey,
    List<String>? applied,
  }) : applied = applied ?? [];

  factory Connector.fromJson(Map<String, dynamic> j) => Connector(
    id: j['id'] as String,
    name: j['name'] as String,
    type: ConnectorType.values.firstWhere(
      (t) => t.name == j['type'],
      orElse: () => ConnectorType.web,
    ),
    host: j['host'] as String? ?? '',
    port: j['port'] as int?,
    username: j['username'] as String? ?? '',
    password: j['password'] as String? ?? '',
    tls: j['tls'] as bool? ?? true,
    allowSelfSigned: j['allowSelfSigned'] as bool? ?? false,
    lanIf: j['lanIf'] as String? ?? '',
    wanIf: j['wanIf'] as String? ?? '',
    linkDownKbps: j['linkDownKbps'] as int?,
    linkUpKbps: j['linkUpKbps'] as int?,
    hostKey: j['hostKey'] as String?,
    applied: (j['applied'] as List?)?.cast<String>().toList(),
  );

  final String id;
  String name;
  ConnectorType type;
  String host;
  int? port;
  String username;
  String password;
  bool tls;
  bool allowSelfSigned;

  /// LAN interfaces (comma separated) and WAN interface of a Linux gateway.
  String lanIf;
  String wanIf;

  /// Real link speed; enables priorities between subnets on a gateway.
  int? linkDownKbps;
  int? linkUpKbps;

  /// SSH host key fingerprint pinned at first connection.
  String? hostKey;

  /// Subnet ids in the order they were last applied on a Linux gateway;
  /// the traffic classes are numbered in that order.
  List<String> applied;

  List<String> get lanIfs =>
      lanIf.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

  String? get webUrl {
    if (host.isEmpty) return null;
    return switch (type) {
      ConnectorType.linuxLocal => null,
      ConnectorType.omada => 'https://$host:${port ?? 8043}',
      ConnectorType.mikrotik => '${tls ? 'https' : 'http'}://$host',
      _ => 'http://$host',
    };
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type.name,
    'host': host,
    'port': port,
    'username': username,
    'password': password,
    'tls': tls,
    'allowSelfSigned': allowSelfSigned,
    'lanIf': lanIf,
    'wanIf': wanIf,
    'linkDownKbps': linkDownKbps,
    'linkUpKbps': linkUpKbps,
    'hostKey': hostKey,
    'applied': applied,
  };
}

enum CostSplit {
  usage('Au prorata de la consommation'),
  equal('À parts égales'),
  fixed('Parts fixes (%)');

  const CostSplit(this.label);
  final String label;
}

/// The Internet subscription: a fixed monthly fee.
class Plan {
  Plan({
    this.monthlyCost = 0,
    this.currency = 'Ar',
    this.capGb,
    this.billingDay = 1,
    this.split = CostSplit.usage,
    this.throttleKbps = 256,
  });

  factory Plan.fromJson(Map<String, dynamic> j) => Plan(
    monthlyCost: (j['monthlyCost'] as num?)?.toDouble() ?? 0,
    currency: j['currency'] as String? ?? 'Ar',
    capGb: (j['capGb'] as num?)?.toDouble(),
    billingDay: j['billingDay'] as int? ?? 1,
    split: CostSplit.values.firstWhere(
      (s) => s.name == j['split'],
      orElse: () => CostSplit.usage,
    ),
    throttleKbps: j['throttleKbps'] as int? ?? 256,
  );

  double monthlyCost;
  String currency;

  /// Global data cap of the subscription, if any.
  double? capGb;

  /// Day of month (1-28) on which the billing period starts.
  int billingDay;
  CostSplit split;

  /// Rate applied to a subnet that exceeded its quota.
  int throttleKbps;

  Map<String, dynamic> toJson() => {
    'monthlyCost': monthlyCost,
    'currency': currency,
    'capGb': capGb,
    'billingDay': billingDay,
    'split': split.name,
    'throttleKbps': throttleKbps,
  };
}

/// Downloaded / uploaded bytes.
class Traffic {
  const Traffic([this.down = 0, this.up = 0]);
  final int down;
  final int up;
  int get total => down + up;
  Traffic operator +(Traffic o) => Traffic(down + o.down, up + o.up);
}

/// A cumulative counter read from a connector.
class CounterReading {
  const CounterReading(this.key, this.subnetId, this.traffic);

  /// Stable identity of the counter (queue, class or client).
  final String key;
  final String subnetId;
  final Traffic traffic;
}

String dayKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// What a group of devices stands for; only changes its icon.
enum GroupKind {
  family('Famille'),
  service('Service'),
  room('Pièce ou lieu'),
  client('Client'),
  other('Autre');

  const GroupKind(this.label);
  final String label;
}

/// A named set of devices, used to sort and filter only: a group never
/// changes the configuration of a device. Membership lives here
/// ([memberIds]), not in [Device].
class DeviceGroup {
  DeviceGroup({
    required this.id,
    required this.name,
    this.kind = GroupKind.other,
    this.colorIndex = 0,
    this.notes = '',
    Set<String>? memberIds,
  }) : memberIds = memberIds ?? {};

  /// Reads a group from untrusted JSON: never throws. Null when [raw] is
  /// not a map or its id does not match [groupIdPattern]; any other field
  /// of the wrong type takes its default value.
  static DeviceGroup? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || !groupIdPattern.hasMatch(id)) return null;
    final name = raw['name'];
    final kind = raw['kind'];
    final color = raw['color'];
    final notes = raw['notes'];
    final members = raw['members'];
    return DeviceGroup(
      id: id,
      name: truncateRunes(
        cleanGroupName(name is String ? name : ''),
        maxGroupNameLength,
      ),
      kind:
          GroupKind.values.where((k) => k.name == kind).firstOrNull ??
          GroupKind.other,
      colorIndex: color is int ? color.clamp(0, groupColorCount - 1) : 0,
      notes: cleanGroupNotes(notes is String ? notes : ''),
      memberIds: {
        if (members is List)
          for (final m in members)
            if (m is String) m,
      },
    );
  }

  final String id;
  String name;
  GroupKind kind;

  /// Index in the palette of group colors, 0 to 7.
  int colorIndex;
  String notes;
  final Set<String> memberIds;

  bool contains(String deviceId) => memberIds.contains(deviceId);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'color': colorIndex,
    'notes': notes,
    'members': [...memberIds]..sort(),
  };
}
