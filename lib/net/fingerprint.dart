import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:netconfig/core/models.dart';

/// What netconfig could observe about a host, without any credentials.
class Evidence {
  const Evidence({
    this.vendor = '',
    this.ports = const [],
    this.httpTitle = '',
    this.httpServer = '',
    this.httpBody = '',
    this.sshBanner = '',
    this.isGateway = false,
  });

  final String vendor;
  final List<int> ports;
  final String httpTitle;
  final String httpServer;
  final String httpBody;
  final String sshBanner;
  final bool isGateway;
}

/// Result of automatic device recognition.
class Fingerprint {
  const Fingerprint({
    required this.kind,
    this.platform = '',
    this.connector,
    this.capabilities = const [],
    this.certain = false,
  });

  final DeviceKind kind;

  /// Recognised system, e.g. "MikroTik RouterOS".
  final String platform;

  /// Connector able to manage this device, if any.
  final ConnectorType? connector;

  /// What netconfig can do with the device once the connector is set up.
  final List<String> capabilities;

  /// True when a system signature matched, false for an educated guess.
  final bool certain;
}

const _capsMikrotik = [
  'Limiter et prioriser le débit par sous-réseau (files simples)',
  'Mesurer la consommation par sous-réseau',
  'Lire les baux DHCP et la configuration',
];
const _capsLinux = [
  'Limiter et prioriser le débit par sous-réseau (tc + nftables)',
  'Mesurer la consommation par sous-réseau',
  'Lire les baux DHCP et la configuration',
];
const _capsAiros = [
  'Lire le signal, le CCQ et les stations connectées',
  "Ouvrir l'interface de configuration",
];
const _capsOmada = [
  'Lister les points d’accès et les clients',
  'Mesurer le trafic par client et par sous-réseau',
];
const _capsWeb = [
  "Ouvrir l'interface de configuration",
  'Surveiller la liaison',
];

/// Pure classification rules, from the most specific signature to guesses.
Fingerprint classify(Evidence e) {
  final vendor = e.vendor.toLowerCase();
  final http = '${e.httpTitle}\n${e.httpServer}\n${e.httpBody}'.toLowerCase();
  final ssh = e.sshBanner.toLowerCase();
  bool port(int p) => e.ports.contains(p);

  if (ssh.contains('rosssh') ||
      http.contains('routeros') ||
      port(8291) ||
      port(8728)) {
    return const Fingerprint(
      kind: DeviceKind.router,
      platform: 'MikroTik RouterOS',
      connector: ConnectorType.mikrotik,
      capabilities: _capsMikrotik,
      certain: true,
    );
  }
  if (http.contains('airos') || http.contains('airmax')) {
    return const Fingerprint(
      kind: DeviceKind.antenna,
      platform: 'Ubiquiti airOS',
      connector: ConnectorType.airos,
      capabilities: _capsAiros,
      certain: true,
    );
  }
  if (http.contains('pharos')) {
    return const Fingerprint(
      kind: DeviceKind.antenna,
      platform: 'TP-Link Pharos',
      connector: ConnectorType.web,
      capabilities: _capsWeb,
      certain: true,
    );
  }
  if (http.contains('omada') && (port(8043) || port(8088))) {
    return const Fingerprint(
      kind: DeviceKind.server,
      platform: 'Contrôleur TP-Link Omada',
      connector: ConnectorType.omada,
      capabilities: _capsOmada,
      certain: true,
    );
  }
  if (http.contains('omada') || RegExp(r'\bEAP\d').hasMatch(e.httpTitle)) {
    return Fingerprint(
      kind: DeviceKind.accessPoint,
      platform: 'TP-Link Omada EAP',
      connector: ConnectorType.web,
      capabilities: _capsWeb,
      certain: http.contains('omada'),
    );
  }
  if (http.contains('luci') || http.contains('openwrt')) {
    return Fingerprint(
      kind: e.isGateway ? DeviceKind.router : DeviceKind.accessPoint,
      platform: 'OpenWrt',
      connector: ConnectorType.linuxSsh,
      capabilities: _capsLinux,
      certain: true,
    );
  }
  if (http.contains('unifi')) {
    return const Fingerprint(
      kind: DeviceKind.accessPoint,
      platform: 'Ubiquiti UniFi',
      connector: ConnectorType.web,
      capabilities: _capsWeb,
      certain: true,
    );
  }

  if (http.contains('starlink')) {
    return const Fingerprint(
      kind: DeviceKind.router,
      platform: 'Routeur Starlink',
      connector: ConnectorType.web,
      capabilities: _capsWeb,
      certain: true,
    );
  }

  // Vendor-based guesses for network equipment.
  if (vendor.contains('routerboard') || vendor.contains('mikrotik')) {
    return const Fingerprint(
      kind: DeviceKind.router,
      platform: 'MikroTik',
      connector: ConnectorType.mikrotik,
      capabilities: _capsMikrotik,
    );
  }
  if (vendor.contains('ubiquiti')) {
    return const Fingerprint(
      kind: DeviceKind.antenna,
      platform: 'Ubiquiti',
      connector: ConnectorType.airos,
      capabilities: _capsAiros,
    );
  }
  final hasWeb = port(80) || port(443);
  if (e.isGateway) {
    return Fingerprint(
      kind: DeviceKind.router,
      platform: vendor.contains('tp-link') ? 'Routeur TP-Link' : 'Routeur',
      connector: hasWeb ? ConnectorType.web : null,
      capabilities: hasWeb ? _capsWeb : const [],
    );
  }
  if (vendor.contains('tp-link') && hasWeb) {
    return const Fingerprint(
      kind: DeviceKind.accessPoint,
      platform: 'Équipement TP-Link',
      connector: ConnectorType.web,
      capabilities: _capsWeb,
    );
  }

  // End devices.
  if (port(62078)) {
    return const Fingerprint(kind: DeviceKind.phone, platform: 'iPhone / iPad');
  }
  if (port(9100) || port(631)) {
    return const Fingerprint(kind: DeviceKind.iot, platform: 'Imprimante');
  }
  if (port(554)) {
    return const Fingerprint(kind: DeviceKind.iot, platform: 'Caméra IP');
  }
  if (port(3389) || port(445) || port(139)) {
    return const Fingerprint(kind: DeviceKind.computer);
  }
  if (port(53) && hasWeb) {
    return const Fingerprint(
      kind: DeviceKind.accessPoint,
      platform: 'Routeur / répéteur',
      connector: ConnectorType.web,
      capabilities: _capsWeb,
    );
  }
  if (ssh.contains('openssh')) {
    return Fingerprint(
      kind: hasWeb ? DeviceKind.server : DeviceKind.computer,
      platform: 'Linux / Unix',
    );
  }
  const phones = ['samsung', 'xiaomi', 'oppo', 'vivo', 'tecno', 'infinix'];
  if (phones.any(vendor.contains)) {
    return const Fingerprint(kind: DeviceKind.phone);
  }
  const iot = ['espressif', 'tuya', 'shelly', 'sonoff'];
  if (iot.any(vendor.contains)) {
    return const Fingerprint(kind: DeviceKind.iot);
  }
  return const Fingerprint(kind: DeviceKind.unknown);
}

/// Collects banners from [ip]. No credentials are ever sent, responses are
/// size-limited and redirects are not followed: the answers come from
/// untrusted devices and are only matched against known signatures.
Future<Evidence> probe(
  String ip, {
  required List<int> ports,
  String vendor = '',
  bool isGateway = false,
}) async {
  var title = '';
  var server = '';
  var body = '';
  for (final (port, tls) in const [(80, false), (443, true), (8043, true)]) {
    if (!ports.contains(port)) continue;
    final r = await _httpProbe(ip, port, tls: tls);
    if (r == null) continue;
    server = '$server ${r.$1}';
    body = '$body ${r.$2}';
    final t = RegExp(
      '<title[^>]*>([^<]{0,120})',
      caseSensitive: false,
    ).firstMatch(r.$2);
    if (t != null) title = '$title ${t[1]!.trim()}';
  }
  final ssh = ports.contains(22) ? await _banner(ip, 22) : '';
  return Evidence(
    vendor: vendor,
    ports: ports,
    httpTitle: title.trim(),
    httpServer: server.trim(),
    httpBody: body,
    sshBanner: ssh,
    isGateway: isGateway,
  );
}

Future<(String, String)?> _httpProbe(
  String ip,
  int port, {
  required bool tls,
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 3)
    // Device certificates are self-signed; nothing secret is sent here.
    ..badCertificateCallback = (_, _, _) => true;
  try {
    final req = await client
        .getUrl(Uri(scheme: tls ? 'https' : 'http', host: ip, port: port))
        .timeout(const Duration(seconds: 4));
    req.followRedirects = false;
    final res = await req.close().timeout(const Duration(seconds: 4));
    final bytes = <int>[];
    await for (final chunk in res.timeout(const Duration(seconds: 4))) {
      bytes.addAll(chunk);
      if (bytes.length > 16384) break;
    }
    final location = res.headers.value('location') ?? '';
    return (
      '${res.headers.value('server') ?? ''} $location',
      latin1.decode(bytes.take(16384).toList()),
    );
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<String> _banner(String ip, int port) async {
  Socket? s;
  try {
    s = await Socket.connect(ip, port, timeout: const Duration(seconds: 2));
    final data = await s.first.timeout(const Duration(seconds: 2));
    final text = latin1.decode(data.take(200).toList());
    return text.split('\n').first.trim();
  } on Object {
    return '';
  } finally {
    s?.destroy();
  }
}
