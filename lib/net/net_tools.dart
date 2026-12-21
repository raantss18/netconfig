import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:netconfig/core/cidr.dart';

/// A local IPv4 network this machine is attached to.
class LocalNet {
  const LocalNet(this.iface, this.address, this.cidr);
  final String iface;
  final String address;
  final Cidr cidr;
}

class FoundHost {
  FoundHost(this.ip, {this.latencyMs});
  final String ip;
  double? latencyMs;
  String mac = '';
  String hostname = '';
  String vendor = '';
}

class PortInfo {
  const PortInfo(this.port, [this.service = '']);
  final int port;
  final String service;
}

class Hop {
  const Hop(this.ttl, this.ip, this.ms, {this.reached = false});
  final int ttl;
  final String? ip;
  final double? ms;
  final bool reached;
}

final _targetRe = RegExp(r'^[A-Za-z0-9][A-Za-z0-9.\-:/]*$');

/// Hosts and networks are passed to external commands; only plain names,
/// addresses and CIDR ranges are accepted.
bool isValidTarget(String target) =>
    target.length <= 253 && _targetRe.hasMatch(target);

Future<ProcessResult?> _run(
  String exe,
  List<String> args, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  try {
    return await Process.run(exe, args).timeout(timeout);
  } on Object {
    return null;
  }
}

final _commandRe = RegExp(r'^[A-Za-z0-9._+-]+$');

/// True when [name] is a plain program name (no path, no shell syntax).
bool isValidCommandName(String name) =>
    name.length <= 64 &&
    _commandRe.hasMatch(name) &&
    name != '.' &&
    name != '..';

/// Looks [name] up in PATH (or in [path] when given), without any shell:
/// like `command -v`, only a regular file with an execute bit counts.
Future<bool> hasCommand(String name, {String? path}) async {
  if (!Platform.isLinux || !isValidCommandName(name)) return false;
  final search = path ?? Platform.environment['PATH'] ?? '';
  for (final dir in search.split(':')) {
    if (dir.isEmpty) continue;
    try {
      final st = File('$dir/$name').statSync();
      // 0x49 = 0o111: execute for owner, group or others.
      if (st.type == FileSystemEntityType.file && st.mode & 0x49 != 0) {
        return true;
      }
    } on Object {
      // Unreadable directory: keep looking.
    }
  }
  return false;
}

/// Lists local IPv4 networks. Uses `ip addr` for the real prefix length and
/// falls back to the Dart API with an assumed /24 (Android).
Future<List<LocalNet>> localNetworks() async {
  final nets = <LocalNet>[];
  final r = await _run('ip', ['-o', '-4', 'addr', 'show']);
  if (r != null && r.exitCode == 0) {
    final re = RegExp(r'^\d+:\s+(\S+)\s+inet\s+(\d+\.\d+\.\d+\.\d+)/(\d+)');
    for (final line in (r.stdout as String).split('\n')) {
      final m = re.firstMatch(line);
      if (m == null) continue;
      final cidr = Cidr.tryParse('${m[2]}/${m[3]}');
      if (cidr == null || m[1] == 'lo' || cidr.prefix >= 31) continue;
      if (nets.any((n) => n.cidr.toString() == cidr.toString())) continue;
      nets.add(LocalNet(m[1]!, m[2]!, cidr));
    }
  }
  if (nets.isEmpty) {
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      for (final i in ifaces) {
        for (final a in i.addresses) {
          final cidr = Cidr.tryParse('${a.address}/24');
          if (cidr != null) nets.add(LocalNet(i.name, a.address, cidr));
        }
      }
    } on Object {
      // No interface information available.
    }
  }
  return nets;
}

Future<String?> defaultGateway() async {
  final r = await _run('ip', ['route', 'show', 'default']);
  if (r != null && r.exitCode == 0) {
    final m = RegExp(r'default via (\d+\.\d+\.\d+\.\d+)')
        .firstMatch(r.stdout as String);
    if (m != null) return m[1];
  }
  return null;
}

final _timeRe = RegExp(r'time[=<]([\d.]+)\s*ms');

/// Single ICMP echo; returns the round-trip time or null when unreachable.
Future<double?> pingOnce(String ip, {int waitSeconds = 1}) async {
  final r = await _run('ping', [
    '-n',
    '-c',
    '1',
    '-W',
    '$waitSeconds',
    ip,
  ], timeout: Duration(seconds: waitSeconds + 3));
  if (r == null || r.exitCode != 0) return null;
  final m = _timeRe.firstMatch(r.stdout as String);
  return m == null ? 0 : double.tryParse(m[1]!);
}

/// Runs `ping` and streams its output lines.
Stream<String> pingStream(String host, {int count = 5}) =>
    _lines('ping', ['-n', '-c', '$count', '-W', '2', host]);

Stream<String> _lines(String exe, List<String> args) async* {
  final Process p;
  try {
    p = await Process.start(exe, args);
  } on ProcessException catch (e) {
    yield 'Commande indisponible : $exe (${e.message})';
    return;
  }
  final out = StreamController<String>();
  var open = 2;
  void done() {
    if (--open == 0) unawaited(out.close());
  }

  p.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(out.add, onDone: done);
  p.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(out.add, onDone: done);
  try {
    yield* out.stream;
  } finally {
    p.kill();
  }
}

/// Route tracing built on `ping` with an increasing TTL, so that it needs
/// neither root nor the `traceroute` binary (works on Android too).
Stream<Hop> traceroute(String host, {int maxHops = 30}) async* {
  final fromRe = RegExp(r'From (\d+\.\d+\.\d+\.\d+)');
  final replyRe = RegExp(r'bytes from (\d+\.\d+\.\d+\.\d+)');
  var silent = 0;
  for (var ttl = 1; ttl <= maxHops; ttl++) {
    final sw = Stopwatch()..start();
    final r = await _run('ping', [
      '-n',
      '-c',
      '1',
      '-W',
      '2',
      '-t',
      '$ttl',
      host,
    ], timeout: const Duration(seconds: 5));
    sw.stop();
    final text = r == null ? '' : '${r.stdout}';
    final reply = replyRe.firstMatch(text);
    if (reply != null) {
      final t = _timeRe.firstMatch(text);
      yield Hop(
        ttl,
        reply[1],
        t == null ? null : double.tryParse(t[1]!),
        reached: true,
      );
      return;
    }
    final from = fromRe.firstMatch(text);
    if (from != null) {
      silent = 0;
      yield Hop(ttl, from[1], sw.elapsedMicroseconds / 1000);
    } else {
      yield Hop(ttl, null, null);
      if (++silent >= 5) return;
    }
  }
}

/// Ping sweep of [cidr], then enrichment with MAC, vendor and reverse DNS.
Future<List<FoundHost>> discover(
  Cidr cidr, {
  void Function(int done, int total)? onProgress,
  int parallel = 48,
}) async {
  final ips = cidr.hosts().take(4096).toList();
  final found = <FoundHost>[];
  var next = 0;
  var done = 0;
  Future<void> worker() async {
    while (next < ips.length) {
      final ip = ips[next++];
      final ms = await pingOnce(ip);
      if (ms != null) found.add(FoundHost(ip, latencyMs: ms));
      onProgress?.call(++done, ips.length);
    }
  }

  await Future.wait(List.generate(parallel, (_) => worker()));

  // Hosts that drop ICMP still answer ARP: pick them up from the neighbour
  // table, which the sweep has just filled.
  final neigh = await neighbours();
  for (final e in neigh.entries) {
    if (cidr.contains(e.key) && !found.any((h) => h.ip == e.key)) {
      found.add(FoundHost(e.key));
    }
  }
  final oui = await OuiTable.load();
  await Future.wait(
    found.map((h) async {
      h
        ..mac = neigh[h.ip] ?? ''
        ..vendor = oui.vendor(h.mac);
      try {
        final rev = await InternetAddress(h.ip)
            .reverse()
            .timeout(const Duration(seconds: 2));
        if (rev.host != h.ip) h.hostname = rev.host;
      } on Object {
        // No reverse DNS entry.
      }
    }),
  );
  found.sort((a, b) => compareIp(a.ip, b.ip));
  return found;
}

/// IP → MAC from the kernel neighbour table. Empty on recent Android
/// versions, which hide it from applications.
Future<Map<String, String>> neighbours() async {
  final out = <String, String>{};
  final r = await _run('ip', ['neigh', 'show']);
  if (r != null && r.exitCode == 0) {
    final re = RegExp(
      r'^(\d+\.\d+\.\d+\.\d+)\s.*lladdr\s+([0-9a-fA-F:]{17})\s+(\S+)',
    );
    for (final line in (r.stdout as String).split('\n')) {
      final m = re.firstMatch(line);
      if (m != null && m[3] != 'FAILED') out[m[1]!] = m[2]!.toUpperCase();
    }
  }
  return out;
}

/// MAC prefix → vendor. Uses nmap's database when installed, otherwise a
/// short built-in list of common network equipment vendors.
class OuiTable {
  OuiTable._(this._map);
  final Map<String, String> _map;
  static OuiTable? _cache;

  static const _builtin = {
    '000C42': 'MikroTik',
    '4C5E0C': 'MikroTik',
    '64D154': 'MikroTik',
    '6C3B6B': 'MikroTik',
    'B869F4': 'MikroTik',
    'CC2DE0': 'MikroTik',
    'D4CA6D': 'MikroTik',
    'E48D8C': 'MikroTik',
    '00156D': 'Ubiquiti',
    '002722': 'Ubiquiti',
    '0418D6': 'Ubiquiti',
    '24A43C': 'Ubiquiti',
    '44D9E7': 'Ubiquiti',
    '687251': 'Ubiquiti',
    '788A20': 'Ubiquiti',
    '802AA8': 'Ubiquiti',
    'DC9FDB': 'Ubiquiti',
    'F09FC2': 'Ubiquiti',
    'FCECDA': 'Ubiquiti',
    '14CC20': 'TP-Link',
    '50C7BF': 'TP-Link',
    'C025E9': 'TP-Link',
    'EC086B': 'TP-Link',
    'F4F26D': 'TP-Link',
  };

  static Future<OuiTable> load() async {
    if (_cache != null) return _cache!;
    final map = Map<String, String>.of(_builtin);
    try {
      final f = File('/usr/share/nmap/nmap-mac-prefixes');
      if (f.existsSync()) {
        for (final line in await f.readAsLines()) {
          if (line.length > 7 && line[6] == ' ' && !line.startsWith('#')) {
            map[line.substring(0, 6)] = line.substring(7).trim();
          }
        }
      }
    } on Object {
      // Keep the built-in list.
    }
    return _cache = OuiTable._(map);
  }

  String vendor(String mac) {
    final hex = mac.replaceAll(':', '').replaceAll('-', '').toUpperCase();
    if (hex.length < 6) return '';
    return _map[hex.substring(0, 6)] ?? '';
  }
}

const commonPorts = <int, String>{
  21: 'ftp',
  22: 'ssh',
  23: 'telnet',
  53: 'dns',
  80: 'http',
  139: 'netbios',
  443: 'https',
  445: 'smb',
  554: 'rtsp',
  631: 'ipp',
  1883: 'mqtt',
  3389: 'rdp',
  5000: 'upnp',
  5900: 'vnc',
  8000: 'http-alt',
  8043: 'omada',
  8080: 'http-proxy',
  8291: 'winbox',
  8443: 'https-alt',
  8728: 'routeros-api',
  9100: 'printer',
  62078: 'iphone-sync',
};

/// Open TCP ports of [ip]: nmap when available (services included),
/// otherwise plain connection attempts on [commonPorts].
Future<List<PortInfo>> scanPorts(String ip) async {
  if (await hasCommand('nmap')) {
    final r = await _run('nmap', [
      '-sT',
      '-Pn',
      '-n',
      '-F',
      '--open',
      '-oX',
      '-',
      ip,
    ], timeout: const Duration(seconds: 90));
    if (r != null && r.exitCode == 0) return parseNmapPorts(r.stdout as String);
  }
  final open = <PortInfo>[];
  await Future.wait(
    commonPorts.entries.map((e) async {
      try {
        final s = await Socket.connect(
          ip,
          e.key,
          timeout: const Duration(milliseconds: 900),
        );
        s.destroy();
        open.add(PortInfo(e.key, e.value));
      } on Object {
        // Closed or filtered.
      }
    }),
  );
  open.sort((a, b) => a.port.compareTo(b.port));
  return open;
}

List<PortInfo> parseNmapPorts(String xml) {
  final out = <PortInfo>[];
  final portRe = RegExp(
    r'<port protocol="tcp" portid="(\d+)">(.*?)</port>',
    dotAll: true,
  );
  for (final m in portRe.allMatches(xml)) {
    final body = m[2]!;
    if (!body.contains('state="open"')) continue;
    final name = RegExp('<service name="([^"]*)"').firstMatch(body)?[1] ?? '';
    final product = RegExp('product="([^"]*)"').firstMatch(body)?[1];
    out.add(
      PortInfo(int.parse(m[1]!), product == null ? name : '$name ($product)'),
    );
  }
  return out;
}

/// Raw nmap run for the tools page. [preset] selects the option set.
Stream<String> nmapStream(String target, NmapPreset preset) =>
    _lines('nmap', [...preset.args, target]);

enum NmapPreset {
  hosts('Hôtes actifs', ['-sn']),
  fast('Ports courants', ['-sT', '-F', '-Pn']),
  services('Services et versions', ['-sT', '-sV', '--version-light', '-Pn']);

  const NmapPreset(this.label, this.args);
  final String label;
  final List<String> args;
}
