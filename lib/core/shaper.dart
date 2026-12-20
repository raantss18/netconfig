import 'package:netconfig/core/models.dart';

/// Builds the shell script that turns a Linux box (or OpenWrt router) into a
/// per-subnet traffic shaper: nftables marks packets by subnet, `tc` HTB
/// classes limit, prioritise and count them.
///
/// The script runs as root, so every value placed in it is validated first:
/// interface names against [isValidIface], networks through CIDR parsing,
/// and numbers are formatted from integers. Nothing coming from the network
/// (host names, DHCP names…) ever enters the script.
class ShaperPlan {
  ShaperPlan({
    required this.lanIfs,
    required this.wanIf,
    required this.subnets,
    this.overQuota = const {},
    this.throttleKbps = 256,
    this.linkDownKbps,
    this.linkUpKbps,
  });

  final List<String> lanIfs;
  final String wanIf;
  final List<Subnet> subnets;
  final Set<String> overQuota;
  final int throttleKbps;
  final int? linkDownKbps;
  final int? linkUpKbps;

  static const table = 'netconfig';
  static const _markBase = 0x6e00;
  static const _unlimitedKbps = 10000000;

  static final _ifaceRe = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.\-]{0,14}$');
  static bool isValidIface(String name) => _ifaceRe.hasMatch(name);

  /// tc class minor number of the subnet at [index].
  static int classOf(int index) => 0x10 + index;

  /// Returns a problem description, or null when the plan can be applied.
  String? validate() {
    if (lanIfs.isEmpty || wanIf.isEmpty) {
      return 'Indiquez les interfaces LAN et WAN de la passerelle.';
    }
    for (final i in [...lanIfs, wanIf]) {
      if (!isValidIface(i)) return "Nom d'interface invalide : $i";
    }
    if (lanIfs.contains(wanIf)) {
      return 'Les interfaces LAN et WAN doivent être différentes.';
    }
    if (subnets.length > 200) return 'Trop de sous-réseaux (200 maximum).';
    for (final s in subnets) {
      if (s.range == null) return 'Sous-réseau invalide : ${s.name}';
    }
    return null;
  }

  int _limit(Subnet s, int? kbps) {
    final base = kbps == null || kbps <= 0 ? _unlimitedKbps : kbps;
    if (overQuota.contains(s.id) && s.quotaAction == QuotaAction.throttle) {
      return base < throttleKbps ? base : throttleKbps;
    }
    return base;
  }

  String build() {
    final error = validate();
    if (error != null) throw StateError(error);
    final b = StringBuffer()
      ..writeln('#!/bin/sh')
      ..writeln('# Généré par netconfig — limites par sous-réseau')
      ..writeln('set -e')
      ..writeln('nft delete table inet $table 2>/dev/null || true')
      ..writeln("nft -f - <<'EOF'")
      ..writeln('table inet $table {')
      ..writeln('  chain forward {')
      ..writeln('    type filter hook forward priority mangle; policy accept;');
    for (var i = 0; i < subnets.length; i++) {
      final net = subnets[i].range!;
      final mark = '0x${(_markBase + classOf(i)).toRadixString(16)}';
      b
        ..writeln('    ip saddr $net meta mark set $mark')
        ..writeln('    ip daddr $net meta mark set $mark');
    }
    b
      ..writeln('  }')
      ..writeln('}')
      ..writeln('EOF');
    for (final dev in lanIfs) {
      _device(b, dev, linkDownKbps, (s) => _limit(s, s.downKbps));
    }
    _device(b, wanIf, linkUpKbps, (s) => _limit(s, s.upKbps));
    return b.toString();
  }

  void _device(
    StringBuffer b,
    String dev,
    int? linkKbps,
    int Function(Subnet) limit,
  ) {
    final link = linkKbps != null && linkKbps > 0;
    final parent = link ? '1:1' : '1:';
    b
      ..writeln('tc qdisc del dev $dev root 2>/dev/null || true')
      ..writeln('tc qdisc add dev $dev root handle 1: htb default fff');
    if (link) {
      b.writeln(
        'tc class add dev $dev parent 1: classid 1:1 htb '
        'rate ${linkKbps}kbit ceil ${linkKbps}kbit',
      );
    }
    final total = link ? linkKbps : _unlimitedKbps;
    // With a known link speed each class is guaranteed an equal slice and
    // may borrow up to its limit, by priority order.
    final slice = (total ~/ (subnets.length + 1)).clamp(8, total);
    b.writeln(
      'tc class add dev $dev parent $parent classid 1:fff htb '
      'rate ${link ? slice : total}kbit ceil ${total}kbit prio 7',
    );
    for (var i = 0; i < subnets.length; i++) {
      final s = subnets[i];
      final id = classOf(i).toRadixString(16);
      var ceil = limit(s);
      if (link && ceil > total) ceil = total;
      final rate = link ? (slice < ceil ? slice : ceil) : ceil;
      final prio = (s.priority.clamp(1, 8)) - 1;
      b
        ..writeln(
          'tc class add dev $dev parent $parent classid 1:$id htb '
          'rate ${rate}kbit ceil ${ceil}kbit prio $prio',
        )
        ..writeln(
          'tc qdisc add dev $dev parent 1:$id fq_codel 2>/dev/null || true',
        )
        ..writeln(
          'tc filter add dev $dev parent 1: protocol ip prio 1 '
          'handle 0x${(_markBase + classOf(i)).toRadixString(16)} fw '
          'flowid 1:$id',
        );
    }
  }

  /// Script removing everything [build] installs.
  String buildRemove() {
    final error = validate();
    if (error != null) throw StateError(error);
    final b = StringBuffer()
      ..writeln('#!/bin/sh')
      ..writeln('nft delete table inet $table 2>/dev/null || true');
    for (final dev in [...lanIfs, wanIf]) {
      b.writeln('tc qdisc del dev $dev root 2>/dev/null || true');
    }
    return b.toString();
  }

  /// Read-only command printing class statistics, one section per device.
  String statsCommand() {
    final error = validate();
    if (error != null) throw StateError(error);
    return [
      for (final dev in [...lanIfs, wanIf])
        'echo "@dev $dev"; tc -s class show dev $dev',
    ].join('; ');
  }

  /// Parses [statsCommand] output into cumulative per-subnet counters.
  List<CounterReading> parseStats(String output, String connectorId) {
    final down = <int, int>{};
    final up = <int, int>{};
    var dev = '';
    int? minor;
    final classRe = RegExp(r'^class htb 1:([0-9a-f]+)\s');
    final sentRe = RegExp(r'^\s*Sent (\d+) bytes');
    for (final line in output.split('\n')) {
      if (line.startsWith('@dev ')) {
        dev = line.substring(5).trim();
        minor = null;
        continue;
      }
      final c = classRe.firstMatch(line);
      if (c != null) {
        minor = int.tryParse(c[1]!, radix: 16);
        continue;
      }
      final s = sentRe.firstMatch(line);
      if (s != null && minor != null) {
        final bytes = int.parse(s[1]!);
        if (dev == wanIf) {
          up[minor] = (up[minor] ?? 0) + bytes;
        } else {
          down[minor] = (down[minor] ?? 0) + bytes;
        }
        minor = null;
      }
    }
    return [
      for (var i = 0; i < subnets.length; i++)
        if (down.containsKey(classOf(i)) || up.containsKey(classOf(i)))
          CounterReading(
            '$connectorId:${subnets[i].id}',
            subnets[i].id,
            Traffic(down[classOf(i)] ?? 0, up[classOf(i)] ?? 0),
          ),
    ];
  }
}
