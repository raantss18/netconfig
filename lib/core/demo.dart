import 'dart:math';

import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/core/store.dart';

/// Address of « this machine » in the demo (the « Poste comptabilité »).
const demoLocalIp = '192.168.10.21';

/// A fictitious network to explore the interface. Never saved to disk.
NetData demoData() {
  final d = NetData();
  final now = DateTime.now();
  Device dev(
    String id,
    String ip,
    String name,
    DeviceKind kind, {
    String vendor = '',
    String? parent,
    bool online = true,
    List<int> ports = const [],
    Map<String, String>? extra,
    GeoPos? pos,
    String notes = '',
  }) => Device(
    id: id,
    ip: ip,
    name: name,
    kind: kind,
    vendor: vendor,
    parentId: parent,
    online: online,
    lastSeen: now,
    latencyMs: online ? 1.0 + id.hashCode % 9 : null,
    ports: [...ports],
    mac: '02:00:00:00:${id.hashCode % 90 + 10}:${ip.hashCode % 90 + 10}',
    extra: extra,
    position: pos,
    notes: notes,
  );

  // Typed positions near Antananarivo; ant1 → ant2 is about 3.2 km.
  GeoPos at(double lat, double lon, {double? alt}) {
    final p = GeoPos.tryCreate(lat, lon, altM: alt, updated: now);
    if (p == null) throw StateError('Position de démo invalide');
    return p;
  }

  d
    ..subnets = [
      Subnet(
        id: 'bureau',
        name: 'Bureau',
        cidr: '192.168.10.0/24',
        quotaGb: 120,
        downKbps: 20000,
        upKbps: 5000,
        priority: 2,
      ),
      Subnet(
        id: 'famille',
        name: 'Famille',
        cidr: '192.168.20.0/24',
        quotaGb: 80,
        downKbps: 10000,
        upKbps: 2000,
        quotaAction: QuotaAction.throttle,
      ),
      Subnet(
        id: 'invites',
        name: 'Invités',
        cidr: '192.168.30.0/24',
        quotaGb: 20,
        downKbps: 3000,
        upKbps: 1000,
        priority: 7,
        quotaAction: QuotaAction.throttle,
      ),
    ]
    ..devices = [
      dev(
        'gw',
        '192.168.10.1',
        'Routeur principal',
        DeviceKind.router,
        vendor: 'MikroTik',
        ports: [22, 80, 8291],
        extra: {'Système': 'MikroTik RouterOS'},
        pos: at(-18.9137, 47.5361),
      ),
      dev('sw', '192.168.10.2', 'Switch bureau', DeviceKind.switchDev),
      dev(
        'pc1',
        '192.168.10.21',
        'Poste comptabilité',
        DeviceKind.computer,
        parent: 'sw',
      ),
      dev(
        'srv',
        '192.168.10.10',
        'Serveur de fichiers',
        DeviceKind.server,
        parent: 'sw',
        ports: [22, 445],
      ),
      dev('imp', '192.168.10.40', 'Imprimante', DeviceKind.iot, online: false),
      dev(
        'ant1',
        '192.168.20.2',
        'Antenne émettrice',
        DeviceKind.antenna,
        vendor: 'TP-Link',
        extra: {
          'Système': 'TP-Link Pharos',
          'Signal': '-58 dBm',
          'Fréquence': '5800 MHz',
        },
        pos: at(-18.912, 47.537, alt: 1300),
        notes:
            'Liaison de 3,2 km vers l’antenne réceptrice ; à 5800 MHz, la '
            'première zone de Fresnel mesure environ 6,4 m au milieu.',
      ),
      dev(
        'ant2',
        '192.168.20.3',
        'Antenne réceptrice',
        DeviceKind.antenna,
        vendor: 'TP-Link',
        parent: 'ant1',
        extra: {
          'Système': 'TP-Link Pharos',
          'Signal': '-61 dBm',
          'Fréquence': '5800 MHz',
        },
        pos: at(-18.925509, 47.563862, alt: 1270),
      ),
      dev(
        'ap2',
        '192.168.20.4',
        'Wi-Fi maison',
        DeviceKind.accessPoint,
        vendor: 'TP-Link',
        parent: 'ant2',
      ),
      dev(
        'tel1',
        '192.168.20.31',
        'Téléphone Miora',
        DeviceKind.phone,
        parent: 'ap2',
      ),
      dev('tv', '192.168.20.35', 'Télévision', DeviceKind.iot, parent: 'ap2'),
      dev(
        'ap3',
        '192.168.30.2',
        'Wi-Fi invités',
        DeviceKind.accessPoint,
        vendor: 'TP-Link',
        pos: at(-18.914, 47.5356),
      ),
      dev('tel2', '192.168.30.50', 'Invité', DeviceKind.phone, parent: 'ap3'),
    ]
    ..plan = Plan(monthlyCost: 250000, capGb: 300)
    ..groups = [
      DeviceGroup(
        id: 'a1000001',
        name: 'Famille Rakoto',
        kind: GroupKind.family,
        colorIndex: 1,
        memberIds: {'tel1', 'tv'},
      ),
      DeviceGroup(
        id: 'a1000002',
        name: 'Comptabilité',
        kind: GroupKind.service,
        colorIndex: 2,
        notes: 'Postes et matériel du service comptable.',
        memberIds: {'pc1', 'srv', 'imp'},
      ),
      DeviceGroup(
        id: 'a1000003',
        name: 'Équipements réseau',
        memberIds: {'gw', 'sw', 'ant1', 'ant2', 'ap2', 'ap3', 'srv'},
      ),
      DeviceGroup(
        id: 'a1000004',
        name: 'Client invité',
        kind: GroupKind.client,
        colorIndex: 3,
        memberIds: {'tel2'},
      ),
    ]
    ..messages = [
      NetMessage(
        id: 'c1000001',
        createdAt: now.subtract(const Duration(days: 2, hours: 3)),
        title: 'Coupure prévue ce soir',
        body:
            'Le Wi-Fi invités sera coupé de 22 h à 23 h pour maintenance.\n'
            'Merci de votre compréhension.',
        target: const MessageTarget(
          MessageTargetKind.subnet,
          'invites',
          'Invités',
        ),
        deliveries: [
          Delivery(
            deviceId: 'ap3',
            deviceLabel: 'Wi-Fi invités',
            channel: MessageChannel.sshDesktop,
            status: DeliveryStatus.failed,
            detail: "L'équipement ne répond pas en SSH.",
          ),
          Delivery(
            deviceId: 'tel2',
            deviceLabel: 'Invité',
            channel: MessageChannel.none,
            status: DeliveryStatus.skipped,
            detail:
                'Aucun connecteur « Passerelle Linux / OpenWrt (SSH) » pour '
                '192.168.30.50.',
          ),
        ],
      ),
      NetMessage(
        id: 'c1000002',
        createdAt: now.subtract(const Duration(hours: 5)),
        title: 'Sauvegarde terminée',
        body: 'La sauvegarde du serveur de fichiers est terminée.',
        urgency: MessageUrgency.low,
        target: const MessageTarget(
          MessageTargetKind.device,
          'pc1',
          'Poste comptabilité',
        ),
        deliveries: [
          Delivery(
            deviceId: 'pc1',
            deviceLabel: 'Poste comptabilité',
            channel: MessageChannel.local,
            status: DeliveryStatus.sent,
            detail: 'Notification affichée sur cette machine.',
          ),
        ],
      ),
    ];

  final rnd = Random(7);
  const daily = {'bureau': 3.2, 'famille': 3.6, 'invites': 0.5};
  for (var i = 0; i < 60; i++) {
    final day = now.subtract(Duration(days: i));
    daily.forEach((id, gb) {
      final down = (gb * (0.5 + rnd.nextDouble()) * 1e9).round();
      d.ledger.add(id, day, Traffic(down, down ~/ 6));
    });
  }
  d.measurements = demoMeasurements(now);
  return d;
}

/// About twenty measurements over the last two weeks (Random(7)), oldest
/// first: gateway latency and iperf3 from the « Poste comptabilité », one
/// browser result from tel1, one failure and two tests towards Internet
/// (the latest with a strong rise of the latency under load).
List<Measurement> demoMeasurements(DateTime now) {
  final rnd = Random(7);
  final out = <Measurement>[];
  var n = 0;
  String id() => 'b${(++n).toString().padLeft(7, '0')}';
  const local = {'Adresse locale': demoLocalIp};
  for (var i = 0; i < 10; i++) {
    final lat = 0.8 + rnd.nextDouble() * 2.5;
    out.add(
      Measurement(
        id: id(),
        at: now.subtract(Duration(days: 13 - i, hours: rnd.nextInt(8))),
        kind: MeasureKind.local,
        target: 'Passerelle 192.168.10.1',
        deviceId: 'gw',
        subnetId: 'bureau',
        latencyMs: lat,
        jitterMs: lat * (0.1 + rnd.nextDouble() * 0.3),
        lossPct: i == 6 ? 5 : 0,
        details: {'Outil': 'ping', 'Envois': '20', ...local},
      ),
    );
  }
  for (var i = 0; i < 6; i++) {
    out.add(
      Measurement(
        id: id(),
        at: now.subtract(Duration(days: 12 - i * 2, hours: 2)),
        kind: MeasureKind.lan,
        target: 'Serveur de fichiers:5201',
        deviceId: 'srv',
        subnetId: 'bureau',
        downKbps: 780000 + rnd.nextInt(150000),
        upKbps: 650000 + rnd.nextInt(200000),
        details: {
          'Outil': 'iperf3',
          'Flux': '4',
          'Durée': '10 s par sens',
          ...local,
        },
      ),
    );
  }
  out
    ..add(
      Measurement(
        id: id(),
        at: now.subtract(const Duration(days: 3, hours: 5)),
        kind: MeasureKind.local,
        target: 'Wi-Fi invités',
        deviceId: 'ap3',
        subnetId: 'bureau',
        latencyMs: 4.6,
        jitterMs: 1.9,
        lossPct: 0,
        details: const {'Outil': 'ping', 'Envois': '20', ...local},
      ),
    )
    ..add(
      Measurement(
        id: id(),
        at: now.subtract(const Duration(days: 2, hours: 1)),
        kind: MeasureKind.local,
        target: 'Imprimante',
        deviceId: 'imp',
        subnetId: 'bureau',
        lossPct: 100,
        error: 'Aucune réponse au ping.',
        details: const {'Outil': 'ping', 'Envois': '20', ...local},
      ),
    )
    ..add(
      Measurement(
        id: id(),
        at: now.subtract(const Duration(days: 1, hours: 4)),
        kind: MeasureKind.browser,
        target: 'Téléphone Miora',
        deviceId: 'tel1',
        subnetId: 'famille',
        sourceIp: '192.168.20.31',
        downKbps: 38200 + rnd.nextInt(3000),
        upKbps: 12400 + rnd.nextInt(2000),
        latencyMs: 9.8,
        jitterMs: 3.1,
        lossPct: 0,
        details: const {
          'Source': 'déclaré par l’appareil',
          'Navigateur': 'Mozilla/5.0 (Linux; Android 14) Chrome/131.0',
        },
      ),
    )
    ..add(
      Measurement(
        id: id(),
        at: now.subtract(const Duration(hours: 6)),
        kind: MeasureKind.lan,
        target: 'Serveur de fichiers:5201',
        deviceId: 'srv',
        subnetId: 'bureau',
        downKbps: 902000,
        upKbps: 871000,
        details: const {'Outil': 'iperf3', 'Flux': '4', ...local},
      ),
    );
  // Two tests towards Internet (ids after the others, so that the ids
  // above stay stable), placed before the last LAN result.
  Measurement internet(int days, int down, int up, double lat, double load) =>
      Measurement(
        id: id(),
        at: now.subtract(Duration(days: days, hours: 3)),
        kind: MeasureKind.local,
        target: 'Internet · speed.cloudflare.com',
        subnetId: 'bureau',
        server: 'speed.cloudflare.com',
        bytesUsed: 18600000 + rnd.nextInt(1000000),
        downKbps: down,
        upKbps: up,
        latencyMs: lat,
        jitterMs: 2.4,
        lossPct: 0,
        loadedLatencyMs: load,
        details: {
          'Serveur': 'speed.cloudflare.com',
          'Latence': 'ping 1.1.1.1',
          'Profil': SpeedProfile.light.label,
          'Flux': '4',
          ...local,
        },
      );
  out.insertAll(out.length - 1, [
    internet(5, 46800, 9200, 38.5, 61.0),
    internet(1, 51300, 9800, 36.2, 182.4),
  ]);
  return out;
}
