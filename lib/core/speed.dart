/// Speed tests on the local network: measurements, settings, statistics
/// and the parsers of the tools' output (ping, iperf3, browser page).
///
/// Nothing here opens a connection: see `net/speed_tools.dart` and
/// `net/speed_server.dart`. The only public hosts are those of the test
/// towards Internet ([defaultSpeedBase], [defaultPingHost], or the ones
/// the user set), contacted only after an agreement recorded in
/// [SpeedSettings.consented].
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/text.dart';

// ------------------------------------------------------------ model ----

/// Where a measurement was taken from.
enum MeasureKind {
  local('Depuis cette machine'),
  router('Depuis le routeur'),
  lan('Entre deux points (iperf3)'),
  browser('Navigateur d’un appareil');

  const MeasureKind(this.label);
  final String label;
}

/// Maximum number of measurements kept, and of browser ones among them.
const maxMeasurements = 500;
const maxBrowserMeasurements = 100;

/// Upper bounds of a stored or received value: 100 Gbit/s, one minute.
const maxKbps = 100000000;
const maxMs = 60000.0;

/// One speed or latency measurement. Rates are in kbit/s, times in ms,
/// loss in percent. [error] is set when the test failed.
class Measurement {
  Measurement({
    required this.id,
    required this.at,
    required this.kind,
    this.target = '',
    this.deviceId,
    this.subnetId,
    this.sourceIp,
    this.downKbps,
    this.upKbps,
    this.latencyMs,
    this.jitterMs,
    this.lossPct,
    this.error,
    this.server,
    this.bytesUsed,
    this.loadedLatencyMs,
    Map<String, String>? details,
  }) : details = details ?? {};

  final String id;
  final DateTime at;
  final MeasureKind kind;

  /// What was measured, as shown (an address, « Passerelle 192.168.1.1 »).
  final String target;

  /// Device measured (the remote end), when known.
  final String? deviceId;

  /// Subnet the measurement belongs to; filled by NetCubit.addMeasurement.
  String? subnetId;

  /// Address of the measuring end when it is not this machine (browser).
  final String? sourceIp;
  final int? downKbps;
  final int? upKbps;
  final double? latencyMs;
  final double? jitterMs;
  final double? lossPct;
  final String? error;

  /// Host name of the Internet test server, for a test towards Internet.
  final String? server;

  /// Bytes moved by a test towards Internet (both ways).
  final int? bytesUsed;

  /// Latency measured while downloading (latency under load).
  final double? loadedLatencyMs;

  /// Free-form details (tool, streams, browser…), shown as is.
  final Map<String, String> details;

  bool get failed => error != null;

  static final _idRe = RegExp(r'^[A-Za-z0-9_-]{1,32}$');

  /// Reads one stored entry; never throws. A missing id or an unreadable
  /// date gives null (the entry is dropped); an unknown kind becomes
  /// [MeasureKind.local]; a value of the wrong type or out of range is
  /// ignored; details that are not a map of strings are dropped.
  static Measurement? tryFromJson(Object? raw) {
    try {
      if (raw is! Map) return null;
      final id = raw['id'];
      final atText = raw['at'];
      if (id is! String || !_idRe.hasMatch(id) || atText is! String) {
        return null;
      }
      final at = DateTime.tryParse(atText);
      if (at == null) return null;
      final kind =
          MeasureKind.values.where((k) => k.name == raw['kind']).firstOrNull ??
          MeasureKind.local;
      String? str(String k, int max) {
        final v = raw[k];
        if (v is! String) return null;
        final c = cleanUserText(v);
        return c.isEmpty ? null : truncateRunes(c, max);
      }

      String? idOf(String k) {
        final v = raw[k];
        return v is String && _idRe.hasMatch(v) ? v : null;
      }

      final details = <String, String>{};
      final d = raw['details'];
      if (d is Map) {
        for (final e in d.entries) {
          if (details.length >= 12) break;
          if (e.key is String && e.value is String) {
            final k = truncateRunes(cleanUserText(e.key as String), 40);
            final v = truncateRunes(cleanUserText(e.value as String), 160);
            if (k.isNotEmpty) details[k] = v;
          }
        }
      }
      final source = raw['source'];
      return Measurement(
        id: id,
        at: at,
        kind: kind,
        target: str('target', 80) ?? '',
        deviceId: idOf('device'),
        subnetId: idOf('subnet'),
        sourceIp: source is String && Cidr.ipToInt(source) != null
            ? source
            : null,
        downKbps: boundedKbps(raw['down']),
        upKbps: boundedKbps(raw['up']),
        latencyMs: boundedMs(raw['lat']),
        jitterMs: boundedMs(raw['jit']),
        lossPct: boundedPct(raw['loss']),
        error: str('error', 200),
        server: raw['server'] is String && isValidServerName(raw['server'])
            ? raw['server'] as String
            : null,
        bytesUsed: boundedBytes(raw['bytes']),
        loadedLatencyMs: boundedMs(raw['latLoad']),
        details: details,
      );
    } on Object {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': at.toIso8601String(),
    'kind': kind.name,
    if (target.isNotEmpty) 'target': target,
    if (deviceId != null) 'device': deviceId,
    if (subnetId != null) 'subnet': subnetId,
    if (sourceIp != null) 'source': sourceIp,
    if (downKbps != null) 'down': downKbps,
    if (upKbps != null) 'up': upKbps,
    if (latencyMs != null) 'lat': latencyMs,
    if (jitterMs != null) 'jit': jitterMs,
    if (lossPct != null) 'loss': lossPct,
    if (error != null) 'error': error,
    if (server != null) 'server': server,
    if (bytesUsed != null) 'bytes': bytesUsed,
    if (loadedLatencyMs != null) 'latLoad': loadedLatencyMs,
    if (details.isNotEmpty) 'details': details,
  };
}

/// A rate in kbit/s from a stored or received value: an integer-valued
/// number between 0 and [maxKbps], otherwise null.
int? boundedKbps(Object? v) {
  if (v is! num || !v.isFinite || v < 0 || v > maxKbps) return null;
  return v.round();
}

/// A time in ms between 0 and [maxMs], otherwise null.
double? boundedMs(Object? v) {
  if (v is! num || !v.isFinite || v < 0 || v > maxMs) return null;
  return v.toDouble();
}

/// Largest volume a stored test may report: 10 GB.
const maxTestBytes = 10000000000;

/// A byte count between 0 and [maxTestBytes], otherwise null.
int? boundedBytes(Object? v) {
  if (v is! int || v < 0 || v > maxTestBytes) return null;
  return v;
}

/// A host name or dotted address as stored in [Measurement.server]:
/// 1 to 253 characters among `[A-Za-z0-9.-]`, not starting with `-` or `.`.
bool isValidServerName(Object? v) =>
    v is String && RegExp(r'^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$').hasMatch(v);

/// A percentage between 0 and 100, otherwise null.
double? boundedPct(Object? v) {
  if (v is! num || !v.isFinite || v < 0 || v > 100) return null;
  return v.toDouble();
}

/// Keeps at most [maxBrowserMeasurements] browser measurements and
/// [maxMeasurements] in all, dropping the oldest. [list] is sorted by
/// date (oldest first) in place and returned.
List<Measurement> capMeasurements(List<Measurement> list) {
  list.sort((a, b) => a.at.compareTo(b.at));
  var browser = list.where((m) => m.kind == MeasureKind.browser).length;
  if (browser > maxBrowserMeasurements) {
    list.removeWhere((m) {
      if (m.kind != MeasureKind.browser) return false;
      if (browser <= maxBrowserMeasurements) return false;
      browser--;
      return true;
    });
  }
  if (list.length > maxMeasurements) {
    list.removeRange(0, list.length - maxMeasurements);
  }
  return list;
}

// --------------------------------------------------------- settings ----

/// How much a test transfers and for how long.
enum SpeedProfile {
  light('Léger', 10000000, 6, 10),
  standard('Normal', 25000000, 10, 20),
  full('Complet', 100000000, 20, 30);

  const SpeedProfile(this.label, this.bytes, this.seconds, this.pings);
  final String label;

  /// Bytes to transfer in each direction at most.
  final int bytes;

  /// Duration of each direction at most.
  final int seconds;

  /// Number of pings for the latency.
  final int pings;
}

/// Durations offered for the local test page, in minutes.
const pageMinutesChoices = [5, 10, 30];

/// Test server used towards Internet when [SpeedSettings.base] is empty
/// (Cloudflare's public endpoints `__down` and `__up`).
const defaultSpeedBase = 'https://speed.cloudflare.com/';

/// Host pinged towards Internet when [SpeedSettings.pingHost] is empty.
const defaultPingHost = '1.1.1.1';

/// Settings of the speed tests (key 'speed' of state.json).
class SpeedSettings {
  const SpeedSettings({
    this.base = '',
    this.pingHost = '',
    this.profile = SpeedProfile.standard,
    this.streams = 4,
    this.pageMinutes = 10,
    this.iperfPort = 5201,
    this.consented = false,
  });

  /// Base URL of the HTTP test server towards Internet; empty:
  /// [defaultSpeedBase]. Only valid bases ([isValidSpeedBase]) are kept.
  final String base;

  /// Host pinged for the latency towards Internet; empty:
  /// [defaultPingHost]. Only valid hosts ([isValidPingHost]) are kept.
  final String pingHost;
  final SpeedProfile profile;

  /// Parallel streams (1 to 8).
  final int streams;

  /// Lifetime of the local test page, one of [pageMinutesChoices].
  final int pageMinutes;
  final int iperfPort;

  /// Whether the user agreed, in the application, to the test towards
  /// Internet with the hosts of [effectiveBase] and [effectivePingHost].
  /// No Internet traffic is sent while it is false.
  final bool consented;

  String get effectiveBase => base.isEmpty ? defaultSpeedBase : base;
  String get effectivePingHost => pingHost.isEmpty ? defaultPingHost : pingHost;

  /// Host name of [effectiveBase], as named to the user.
  String get serverHost => Uri.parse(effectiveBase).host;

  /// Reads the 'speed' section; never throws. Every invalid field falls
  /// back to its default value, independently of the others.
  factory SpeedSettings.tryFromJson(Object? raw) {
    const d = SpeedSettings();
    if (raw is! Map) return d;
    try {
      final base = raw['base'];
      final ping = raw['pingHost'];
      final streams = raw['streams'];
      final minutes = raw['pageMinutes'];
      final port = raw['iperfPort'];
      return SpeedSettings(
        base: base is String && isValidSpeedBase(base) ? base : d.base,
        pingHost: ping is String && isValidPingHost(ping) ? ping : d.pingHost,
        profile:
            SpeedProfile.values
                .where((p) => p.name == raw['profile'])
                .firstOrNull ??
            d.profile,
        streams: streams is int && streams >= 1 && streams <= 8
            ? streams
            : d.streams,
        pageMinutes: minutes is int && pageMinutesChoices.contains(minutes)
            ? minutes
            : d.pageMinutes,
        iperfPort: port is int && isValidIperfPort(port) ? port : d.iperfPort,
        consented: raw['consented'] == true,
      );
    } on Object {
      return d;
    }
  }

  SpeedSettings copyWith({
    String? base,
    String? pingHost,
    SpeedProfile? profile,
    int? streams,
    int? pageMinutes,
    int? iperfPort,
    bool? consented,
  }) => SpeedSettings(
    base: base ?? this.base,
    pingHost: pingHost ?? this.pingHost,
    profile: profile ?? this.profile,
    streams: streams ?? this.streams,
    pageMinutes: pageMinutes ?? this.pageMinutes,
    iperfPort: iperfPort ?? this.iperfPort,
    consented: consented ?? this.consented,
  );

  /// Bytes a test towards Internet may move at most: the profile's volume
  /// each way, plus a margin for the latency requests.
  int get internetBytesEstimate => profile.bytes * 2 + 100000;

  Map<String, dynamic> toJson() => {
    'base': base,
    'pingHost': pingHost,
    'profile': profile.name,
    'streams': streams,
    'pageMinutes': pageMinutes,
    'iperfPort': iperfPort,
    'consented': consented,
  };
}

// ------------------------------------------------------- validation ----

final _ipv4Re = RegExp(r'^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$');

/// The three private IPv4 blocks of RFC 1918.
final privateBlocks = [
  Cidr.tryParse('10.0.0.0/8')!,
  Cidr.tryParse('172.16.0.0/12')!,
  Cidr.tryParse('192.168.0.0/16')!,
];

/// True for a dotted IPv4 address in 10/8, 172.16/12 or 192.168/16. CGNAT
/// (100.64/10), link-local (169.254/16), loopback and public addresses are
/// not private here.
bool isPrivateIpv4(String ip) =>
    _ipv4Re.hasMatch(ip) && privateBlocks.any((b) => b.contains(ip));

/// True when the whole range [c] lies inside one RFC 1918 block.
bool isPrivateRange(Cidr c) => privateBlocks.any(
  (b) => c.prefix >= b.prefix && b.contains(Cidr.intToIp(c.network)),
);

final _basePathRe = RegExp(r'^/[A-Za-z0-9._~/-]*$');
final _hostNameRe = RegExp(r'^[A-Za-z0-9.-]{1,253}$');

/// Base URL of an HTTP test server (`…/__down`, `…/__up` are resolved
/// against it). Accepted: at most 200 characters; `https` to any host
/// name, or `http` to an RFC 1918 address only (so never to 100.64/10 nor
/// 169.254/16); no user name or password, no query, no fragment; a path
/// made of `[A-Za-z0-9._~/-]` ending with `/`, without `.` or `..`
/// segments.
bool isValidSpeedBase(String s) {
  if (s.isEmpty || s.length > 200) return false;
  if (RegExp(r'[\s\\@?#%]').hasMatch(s)) return false;
  final uri = Uri.tryParse(s);
  if (uri == null || !uri.hasAuthority || uri.userInfo.isNotEmpty) {
    return false;
  }
  if (uri.hasQuery || uri.hasFragment) return false;
  final path = uri.path;
  if (!_basePathRe.hasMatch(path) || !path.endsWith('/')) return false;
  if (path.split('/').any((seg) => seg == '.' || seg == '..')) return false;
  // Uri normalises dot segments: compare with what was typed.
  final authority = s.indexOf('/', s.indexOf('//') + 2);
  if (authority < 0 || s.substring(authority) != path) return false;
  final host = uri.host;
  if (!_hostNameRe.hasMatch(host)) return false;
  return switch (uri.scheme) {
    'http' => isPrivateIpv4(host),
    'https' => true,
    _ => false,
  };
}

/// Host pinged towards Internet: a dotted IPv4 address (four numbers of
/// 0 to 255, no leading zero), not in 0/8, 127/8, 169.254/16 nor
/// 224.0.0.0 and above (multicast, reserved, broadcast). Private
/// addresses are accepted (a router of the LAN). Never a name: nothing
/// typed reaches a resolver or a command line as an option.
bool isValidPingHost(String s) {
  if (!_ipv4Re.hasMatch(s)) return false;
  final parts = s.split('.');
  if (parts.any((p) => p.length > 1 && p.startsWith('0'))) return false;
  final n = parts.map(int.parse).toList();
  if (n.any((x) => x > 255)) return false;
  if (n[0] == 0 || n[0] == 127 || n[0] >= 224) return false;
  if (n[0] == 169 && n[1] == 254) return false;
  return true;
}

/// How much the latency rises under load (bufferbloat).
enum Bufferbloat {
  low('faible'),
  moderate('modérée'),
  high('forte');

  const Bufferbloat(this.label);
  final String label;
}

/// Rise of the latency from [idleMs] to [loadedMs]: under 30 ms low,
/// under 100 ms moderate, high from 100 ms. Null when one is missing.
Bufferbloat? bufferbloatOf(double? idleMs, double? loadedMs) {
  if (idleMs == null || loadedMs == null) return null;
  final rise = loadedMs - idleMs;
  if (rise < 30) return Bufferbloat.low;
  if (rise < 100) return Bufferbloat.moderate;
  return Bufferbloat.high;
}

/// An iperf3 port outside the reserved range.
bool isValidIperfPort(int port) => port >= 1024 && port <= 65535;

/// Bytes a single test request may transfer (one call of `__down`,
/// `__up`): 1 to 50 MB.
const maxRequestBytes = 50000000;

/// Size of one request of a test: at most 8 MB, the rest is split.
const chunkBytes = 8000000;

/// [n] brought into the range a single request accepts.
int clampTestBytes(int n) => n.clamp(1, maxRequestBytes);

// ------------------------------------------------------------ stats ----

/// Latency statistics of a series of pings.
class LinkStats {
  const LinkStats({
    required this.sent,
    required this.received,
    this.lossPct,
    this.minMs,
    this.avgMs,
    this.maxMs,
    this.jitterMs,
  });

  final int sent;
  final int received;

  /// Null when nothing was sent.
  final double? lossPct;
  final double? minMs;
  final double? avgMs;
  final double? maxMs;

  /// Mean absolute difference between consecutive answers; null with
  /// fewer than two answers.
  final double? jitterMs;
}

/// Statistics of [samples], one per ping sent: the round-trip time, or
/// null when lost.
LinkStats computeLinkStats(List<double?> samples) {
  final got = samples.whereType<double>().toList();
  if (samples.isEmpty) return const LinkStats(sent: 0, received: 0);
  final loss = (samples.length - got.length) * 100 / samples.length;
  if (got.isEmpty) {
    return LinkStats(sent: samples.length, received: 0, lossPct: loss);
  }
  double? jitter;
  if (got.length >= 2) {
    var sum = 0.0;
    for (var i = 1; i < got.length; i++) {
      sum += (got[i] - got[i - 1]).abs();
    }
    jitter = sum / (got.length - 1);
  }
  return LinkStats(
    sent: samples.length,
    received: got.length,
    lossPct: loss,
    minMs: got.reduce(math.min),
    avgMs: got.reduce((a, b) => a + b) / got.length,
    maxMs: got.reduce(math.max),
    jitterMs: jitter,
  );
}

/// Rate in kbit/s of [bytes] moved in [elapsed]; null for a zero or
/// negative duration.
int? rateKbps(int bytes, Duration elapsed) {
  final us = elapsed.inMicroseconds;
  if (us <= 0 || bytes < 0) return null;
  // bits per microsecond = Mbit/s; × 1000 = kbit/s.
  return (bytes * 8 * 1000 / us).round();
}

/// Cumulative bytes counted at [elapsed] since the start of a transfer.
class RateSample {
  const RateSample(this.elapsed, this.bytes);
  final Duration elapsed;
  final int bytes;
}

/// Rate of a transfer from its cumulative [samples], leaving out the first
/// [skip] fraction of the duration (TCP slow start). Falls back to the
/// average over the whole transfer when too few samples remain; null
/// without samples.
int? rateFromSamples(List<RateSample> samples, {double skip = 0.2}) {
  if (samples.isEmpty) return null;
  final last = samples.last;
  final from = last.elapsed * skip;
  final first = samples.where((s) => s.elapsed >= from).firstOrNull;
  if (first != null && first != last && last.elapsed > first.elapsed) {
    final r = rateKbps(last.bytes - first.bytes, last.elapsed - first.elapsed);
    if (r != null) return r;
  }
  return rateKbps(last.bytes, last.elapsed);
}

// ---------------------------------------------------------- parsers ----

final _seqRe = RegExp(
  r'bytes from [^\s:]+:? (icmp_seq|seq)=(\d+) .*?time[=<]([\d.]+) ?ms',
);
final _sentRe = RegExp(r'(\d+) packets transmitted');

/// Round-trip times of a `ping -n -c N` output, one entry per packet sent
/// (null when lost). Verified on iputils output (`icmp_seq=`, from 1).
/// Toybox (Android) prints the same lines. BusyBox prints `seq=` from 0:
/// read the same way but not verified, no real sample was captured.
/// Duplicates (`DUP!`) are ignored.
List<double?> parsePingSamples(String output) {
  final times = <int, double>{};
  var base = 1;
  var maxSeq = -1;
  for (final line in const LineSplitter().convert(output)) {
    if (line.contains('DUP!')) continue;
    final m = _seqRe.firstMatch(line);
    if (m == null) continue;
    if (m[1] == 'seq') base = 0;
    final seq = int.parse(m[2]!);
    final t = double.tryParse(m[3]!);
    if (t == null || !t.isFinite || t > maxMs) continue;
    times.putIfAbsent(seq, () => t);
    maxSeq = math.max(maxSeq, seq);
  }
  final sentMatch = _sentRe.firstMatch(output);
  final sent = sentMatch != null
      ? int.parse(sentMatch[1]!)
      : (maxSeq < 0 ? 0 : maxSeq - base + 1);
  return [for (var i = 0; i < math.min(sent, 10000); i++) times[i + base]];
}

/// Summary of an `iperf3 -J` run, from the client's point of view.
class IperfResult {
  const IperfResult({
    this.reverse = false,
    this.udp = false,
    this.streams = 1,
    this.sentKbps,
    this.receivedKbps,
    this.retransmits,
    this.jitterMs,
    this.lossPct,
    this.error,
  });

  /// -R: the server sent, this machine received (download).
  final bool reverse;
  final bool udp;
  final int streams;
  final int? sentKbps;

  /// Rate measured by the receiving end: the one reported.
  final int? receivedKbps;
  final int? retransmits;
  final double? jitterMs;
  final double? lossPct;
  final String? error;
}

/// Reads the JSON output of `iperf3 -J`. A truncated or unexpected output
/// gives an [IperfResult] with an error, never an exception.
IperfResult parseIperf3Json(String text) {
  try {
    final j = jsonDecode(text);
    if (j is! Map) throw const FormatException();
    final err = j['error'];
    if (err is String && err.isNotEmpty) {
      return IperfResult(error: 'iperf3 : ${cleanBanner(err)}');
    }
    final start = j['start'];
    final end = j['end'];
    if (start is! Map || end is! Map) throw const FormatException();
    final test = start['test_start'];
    final reverse = test is Map && test['reverse'] == 1;
    final udp = test is Map && test['protocol'] == 'UDP';
    final streams = test is Map && test['num_streams'] is int
        ? test['num_streams'] as int
        : 1;
    int? kbps(Object? sum) {
      if (sum is! Map) return null;
      final bps = sum['bits_per_second'];
      return bps is num ? boundedKbps(bps / 1000) : null;
    }

    final sent = end['sum_sent'];
    final received = end['sum_received'] ?? end['sum'];
    final udpSum = end['sum'] is Map ? end['sum'] as Map : received;
    final retr = sent is Map ? sent['retransmits'] : null;
    final result = IperfResult(
      reverse: reverse,
      udp: udp,
      streams: streams,
      sentKbps: kbps(sent),
      receivedKbps: kbps(received),
      retransmits: retr is int ? retr : null,
      jitterMs: udp && udpSum is Map ? boundedMs(udpSum['jitter_ms']) : null,
      lossPct: udp && udpSum is Map ? boundedPct(udpSum['lost_percent']) : null,
    );
    if (result.receivedKbps == null && result.sentKbps == null) {
      throw const FormatException();
    }
    return result;
  } on Object {
    return const IperfResult(error: 'Sortie d’iperf3 illisible.');
  }
}

/// Result posted by the local test page, as received.
class BrowserResult {
  const BrowserResult({
    this.downKbps,
    this.upKbps,
    this.latencyMs,
    this.jitterMs,
    this.lossPct,
    this.userAgent = '',
  });

  final int? downKbps;
  final int? upKbps;
  final double? latencyMs;
  final double? jitterMs;
  final double? lossPct;

  /// Browser description, cleaned ([cleanBanner]).
  final String userAgent;
}

/// Reads the JSON object posted by the test page (keys `down`, `up` in
/// kbit/s, `ping`, `jitter` in ms, `loss` in %, `ua`). Every value present
/// must be a number within bounds; at least one measure must be given.
/// Anything else gives null (answered with 400).
BrowserResult? parseBrowserResult(Object? raw) {
  if (raw is! Map) return null;
  const keys = {'down', 'up', 'ping', 'jitter', 'loss', 'ua'};
  if (raw.keys.any((k) => !keys.contains(k))) return null;
  bool bad(String k, Object? Function(Object?) read) =>
      raw.containsKey(k) && raw[k] != null && read(raw[k]) == null;
  if (bad('down', boundedKbps) ||
      bad('up', boundedKbps) ||
      bad('ping', boundedMs) ||
      bad('jitter', boundedMs) ||
      bad('loss', boundedPct)) {
    return null;
  }
  final ua = raw['ua'];
  if (ua != null && (ua is! String || ua.length > 400)) return null;
  final r = BrowserResult(
    downKbps: boundedKbps(raw['down']),
    upKbps: boundedKbps(raw['up']),
    latencyMs: boundedMs(raw['ping']),
    jitterMs: boundedMs(raw['jitter']),
    lossPct: boundedPct(raw['loss']),
    userAgent: ua is String ? cleanBanner(ua) : '',
  );
  if (r.downKbps == null && r.upKbps == null && r.latencyMs == null) {
    return null;
  }
  return r;
}
