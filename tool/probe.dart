// Command-line check of the network layer: `dart run tool/probe.dart`.
// Looks at this machine's networks and recognises the default gateway.
// ignore_for_file: avoid_print
import 'package:netconfig/net/fingerprint.dart';
import 'package:netconfig/net/net_tools.dart';

Future<void> main() async {
  for (final n in await localNetworks()) {
    print('réseau   ${n.cidr} (${n.iface}, ${n.address})');
  }
  final gw = await defaultGateway();
  print('passerelle $gw');
  if (gw == null) return;
  print('ping     ${await pingOnce(gw)} ms');
  final ports = await scanPorts(gw);
  print('ports    ${ports.map((p) => '${p.port}/${p.service}').join(', ')}');
  final mac = (await neighbours())[gw] ?? '';
  final vendor = (await OuiTable.load()).vendor(mac);
  final ev = await probe(
    gw,
    ports: [for (final p in ports) p.port],
    vendor: vendor,
    isGateway: true,
  );
  final fp = classify(ev);
  print('vendeur  $vendor');
  print('web      ${ev.httpTitle} | ${ev.httpServer}');
  print('ssh      ${ev.sshBanner}');
  print(
    'reconnu  ${fp.kind.label} · ${fp.platform} · '
    '${fp.connector?.label ?? 'aucun connecteur'}',
  );
  await for (final h in traceroute('1.1.1.1', maxHops: 4)) {
    print('saut ${h.ttl}  ${h.ip ?? '*'}  ${h.ms?.toStringAsFixed(1) ?? ''}');
  }
}
