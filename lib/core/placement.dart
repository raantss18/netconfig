import 'dart:math' as math;

import 'package:netconfig/core/geo.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/topology.dart';

/// A device as drawn on the map: at its stored position, or estimated near
/// the closest placed ancestor. Estimated positions are never stored.
class PlacedDevice {
  const PlacedDevice({
    required this.device,
    required this.at,
    required this.accuracyM,
    this.estimated = false,
    this.anchorId,
  });

  final Device device;
  final LatLon at;

  /// Radius in meters within which the device stands (0 when unknown for
  /// a typed position).
  final double accuracyM;
  final bool estimated;

  /// The placed ancestor an estimated position derives from.
  final String? anchorId;

  /// Placed by hand on the schematic background.
  bool get sketch => device.position?.sketch ?? false;

  /// Typed or GPS position, good enough to aim an antenna.
  bool get surveyed {
    final p = device.position;
    return !estimated &&
        p != null &&
        !p.sketch &&
        (p.source == PositionSource.manual || p.source == PositionSource.gps);
  }
}

/// A line between a device and its effective parent.
class MapLink {
  const MapLink({
    required this.a,
    required this.b,
    required this.explicit,
    required this.pointToPoint,
    required this.distanceM,
    this.bearingAB,
    this.bearingBA,
    this.elevationAB,
    this.elevationBA,
    this.freqMHz,
    this.fresnelM,
  });

  /// Parent and child ids.
  final String a;
  final String b;

  /// The link is recorded (chosen or imported); otherwise it is implied by
  /// the router of the subnet.
  final bool explicit;

  /// Antenna to antenna.
  final bool pointToPoint;
  final double distanceM;

  /// Aiming figures: only between two antennas whose positions are typed
  /// or from GPS (never sketched nor estimated).
  final double? bearingAB;
  final double? bearingBA;
  final double? elevationAB;
  final double? elevationBA;
  final double? freqMHz;
  final double? fresnelM;

  bool get hasAiming => bearingAB != null;
}

/// Radius in meters of a [child] hanging under [parent] whose position is
/// not known.
double hopRadiusM(DeviceKind parent, DeviceKind child) {
  if (parent == DeviceKind.antenna) {
    // Antenna behind antenna: range unknown.
    return child == DeviceKind.antenna ? 3000 : 50;
  }
  if (parent == DeviceKind.accessPoint) return 30;
  if (parent == DeviceKind.switchDev || parent == DeviceKind.router) return 15;
  return 30;
}

/// 32-bit FNV-1a hash of [s] (UTF-16 code units).
int fnv1a(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h;
}

/// Positions of the devices on the map: stored ones, and estimated ones
/// for devices whose effective parent chain reaches a placed device.
/// Devices without either are absent.
Map<String, PlacedDevice> placeDevices(
  List<Device> devices, {
  String? gateway,
  List<Subnet> subnets = const [],
  Map<String, (String?, ParentSource)>? parents,
}) {
  final p =
      parents ?? effectiveParents(devices, gateway: gateway, subnets: subnets);
  final byId = {for (final d in devices) d.id: d};
  final out = <String, PlacedDevice>{};
  for (final d in devices) {
    final pos = d.position;
    if (pos != null) {
      out[d.id] = PlacedDevice(
        device: d,
        at: pos.at,
        accuracyM: pos.accuracyM ?? 0,
      );
    }
  }
  final failed = <String>{};
  for (final d in devices) {
    estimateFor(d, byId, p, out, failed);
  }
  return out;
}

/// Places [d] (and its ancestors first) into [placed] when its chain
/// reaches a placed device; ids in [failed] have none. Never loops: the
/// chain is followed at most once per device.
PlacedDevice? estimateFor(
  Device d,
  Map<String, Device> byId,
  Map<String, (String?, ParentSource)> parents,
  Map<String, PlacedDevice> placed,
  Set<String> failed,
) {
  // Walk up iteratively to the first placed ancestor.
  final chain = <Device>[];
  final seen = <String>{};
  Device? cur = d;
  PlacedDevice? anchor;
  while (cur != null) {
    final known = placed[cur.id];
    if (known != null) {
      anchor = known;
      break;
    }
    if (failed.contains(cur.id) || !seen.add(cur.id)) break;
    chain.add(cur);
    final pid = parents[cur.id]?.$1;
    cur = pid == null ? null : byId[pid];
  }
  if (anchor == null) {
    failed.addAll(chain.map((c) => c.id));
    return null;
  }
  // Then down, from the anchor to [d].
  final anchorId = anchor.estimated ? anchor.anchorId : anchor.device.id;
  var parent = anchor;
  for (final c in chain.reversed) {
    final radius = hopRadiusM(parent.device.kind, c.kind);
    final h = fnv1a(c.id);
    final angle = (h % 360).toDouble();
    final dist = radius * (0.35 + 0.5 * ((h >> 9) % 1000) / 1000);
    final at = destination(parent.at, angle, dist);
    parent = PlacedDevice(
      device: c,
      at: at,
      accuracyM: radius + parent.accuracyM,
      estimated: true,
      anchorId: anchorId,
    );
    placed[c.id] = parent;
  }
  return placed[d.id];
}

/// Lines between placed devices and their placed effective parents.
List<MapLink> mapLinks(
  Map<String, PlacedDevice> placed,
  Map<String, (String?, ParentSource)> parents,
) {
  final out = <MapLink>[];
  for (final child in placed.values) {
    final (pid, source) = parents[child.device.id] ?? (null, ParentSource.none);
    if (pid == null) continue;
    final parent = placed[pid];
    if (parent == null) continue;
    out.add(
      linkBetween(parent, child, explicit: source == ParentSource.explicit),
    );
  }
  return out;
}

/// The link from [a] (parent) to [b] (child), with aiming figures when
/// both are antennas with surveyed positions.
MapLink linkBetween(PlacedDevice a, PlacedDevice b, {required bool explicit}) {
  final p2p =
      a.device.kind == DeviceKind.antenna &&
      b.device.kind == DeviceKind.antenna;
  final dist = haversineM(a.at, b.at);
  if (!p2p || !a.surveyed || !b.surveyed || dist <= 0) {
    return MapLink(
      a: a.device.id,
      b: b.device.id,
      explicit: explicit,
      pointToPoint: p2p,
      distanceM: dist,
    );
  }
  final altA = a.device.position?.altM;
  final altB = b.device.position?.altM;
  final freq =
      parseFrequencyMHz(a.device.extra['Fréquence']) ??
      parseFrequencyMHz(b.device.extra['Fréquence']);
  return MapLink(
    a: a.device.id,
    b: b.device.id,
    explicit: explicit,
    pointToPoint: true,
    distanceM: dist,
    bearingAB: bearingDeg(a.at, b.at),
    bearingBA: bearingDeg(b.at, a.at),
    elevationAB: altA == null || altB == null
        ? null
        : elevationDeg(dist, altA, altB),
    elevationBA: altA == null || altB == null
        ? null
        : elevationDeg(dist, altB, altA),
    freqMHz: freq,
    fresnelM: freq == null ? null : fresnelRadiusM(dist, freq),
  );
}

/// Bounds of [points] as (south, west, north, east); null when empty.
(double, double, double, double)? boundsOf(Iterable<LatLon> points) {
  if (points.isEmpty) return null;
  var s = 90.0;
  var w = 180.0;
  var n = -90.0;
  var e = -180.0;
  for (final p in points) {
    s = math.min(s, p.lat);
    n = math.max(n, p.lat);
    w = math.min(w, p.lon);
    e = math.max(e, p.lon);
  }
  return (s, w, n, e);
}
