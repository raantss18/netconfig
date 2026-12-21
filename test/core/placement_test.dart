import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/demo.dart';
import 'package:netconfig/core/geo.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/placement.dart';
import 'package:netconfig/core/topology.dart';

GeoPos pos(double lat, double lon, {bool sketch = false, double? acc}) =>
    GeoPos.tryCreate(lat, lon, sketch: sketch, accuracyM: acc)!;

Device dev(
  String id,
  String ip, {
  String? parent,
  DeviceKind kind = DeviceKind.computer,
  GeoPos? at,
}) => Device(id: id, ip: ip, parentId: parent, kind: kind, position: at);

void main() {
  group('demo', () {
    final d = demoData();
    final parents = effectiveParents(d.devices, subnets: d.subnets);
    final placed = placeDevices(d.devices, subnets: d.subnets);
    final links = mapLinks(placed, parents);

    test('every demo device is placed or estimated', () {
      expect(placed.keys.toSet(), {for (final x in d.devices) x.id});
      expect(
        {
          for (final p in placed.values)
            if (!p.estimated) p.device.id,
        },
        {'gw', 'ant1', 'ant2', 'ap3'},
      );
    });

    test('ap2 behind ant2 within 50 m, tel1 within 80 m', () {
      expect(placed['ap2']!.estimated, isTrue);
      expect(placed['ap2']!.accuracyM, lessThanOrEqualTo(50));
      expect(placed['tel1']!.accuracyM, lessThanOrEqualTo(80));
      expect(placed['tel1']!.anchorId, 'ant2');
      // The estimate stays inside its circle around the anchor.
      expect(
        haversineM(placed['tel1']!.at, placed['ant2']!.at),
        lessThanOrEqualTo(80),
      );
    });

    test('ant1 – ant2: explicit point-to-point link of 3.2 km', () {
      final l = links.singleWhere((l) => l.a == 'ant1' && l.b == 'ant2');
      expect(l.explicit, isTrue);
      expect(l.pointToPoint, isTrue);
      expect(formatDistance(l.distanceM), '3,2 km');
      expect(l.hasAiming, isTrue);
      expect(l.freqMHz, 5800);
      expect(l.fresnelM, closeTo(6.4, 0.05));
      expect(l.elevationAB, lessThan(0));
      expect(l.elevationBA, greaterThan(0));
      expect((l.bearingBA! - l.bearingAB! - 180).abs(), lessThan(0.05));
    });

    test('imp hangs under the gateway by an implicit link', () {
      final l = links.singleWhere((l) => l.b == 'imp');
      expect(l.a, 'gw');
      expect(l.explicit, isFalse);
      expect(l.pointToPoint, isFalse);
      expect(l.hasAiming, isFalse);
    });

    test('links follow effectiveParents', () {
      expect(
        {for (final l in links) l.b: l.a},
        {
          for (final e in parents.entries)
            if (e.value.$1 != null) e.key: e.value.$1,
        },
      );
      for (final l in links) {
        expect(l.explicit, parents[l.b]!.$2 == ParentSource.explicit);
      }
    });
  });

  test('client → access point → antenna chain adds up the radii', () {
    final devices = [
      dev(
        'ant',
        '10.0.0.2',
        kind: DeviceKind.antenna,
        at: pos(-18.9, 47.5, acc: 5),
      ),
      dev('ap', '10.0.0.3', kind: DeviceKind.accessPoint, parent: 'ant'),
      dev('c', '10.0.0.4', parent: 'ap'),
    ];
    final p = placeDevices(devices);
    expect(p['ap']!.accuracyM, 55);
    expect(p['c']!.accuracyM, 85);
    expect(p['c']!.anchorId, 'ant');
  });

  test('antenna behind an antenna: unknown range of 3 km', () {
    final p = placeDevices([
      dev('a', '10.0.0.2', kind: DeviceKind.antenna, at: pos(0, 0)),
      dev('b', '10.0.0.3', kind: DeviceKind.antenna, parent: 'a'),
      dev('s', '10.0.0.4', kind: DeviceKind.switchDev, parent: 'b'),
      dev('x', '10.0.0.5', parent: 's'),
    ]);
    expect(p['b']!.accuracyM, 3000);
    expect(p['s']!.accuracyM, 3050);
    expect(p['x']!.accuracyM, 3065);
    // Estimated antenna: no aiming figures.
    final l = linkBetween(p['a']!, p['b']!, explicit: true);
    expect(l.pointToPoint, isTrue);
    expect(l.hasAiming, isFalse);
  });

  test('a cycle places nothing and does not loop', () {
    final p = placeDevices([
      dev('a', '10.0.0.2', parent: 'b'),
      dev('b', '10.0.0.3', parent: 'a'),
      dev('z', '10.0.0.9', at: pos(1, 1)),
    ]);
    expect(p.keys, ['z']);
  });

  test('nothing placed: every device is absent', () {
    final d = demoData();
    for (final x in d.devices) {
      x.position = null;
    }
    expect(placeDevices(d.devices, subnets: d.subnets), isEmpty);
  });

  test('FNV-1a is the standard 32-bit hash and offsets are stable', () {
    expect(fnv1a(''), 0x811c9dc5);
    expect(fnv1a('a'), 0xe40c292c);
    expect(fnv1a('foobar'), 0xbf9cf968);
    final a = demoData();
    final b = demoData();
    final pa = placeDevices(a.devices, subnets: a.subnets);
    final pb = placeDevices(b.devices, subnets: b.subnets);
    for (final id in pa.keys) {
      expect(pa[id]!.at.lat, pb[id]!.at.lat);
      expect(pa[id]!.at.lon, pb[id]!.at.lon);
    }
  });

  test('antennas placed by IP city give no aiming figures', () {
    GeoPos city(double lat, double lon) =>
        GeoPos.tryCreate(lat, lon, source: PositionSource.ipCity)!;
    final devices = [
      dev('a', '10.0.0.2', kind: DeviceKind.antenna, at: city(-18.912, 47.537)),
      dev(
        'b',
        '10.0.0.3',
        kind: DeviceKind.antenna,
        parent: 'a',
        at: city(-18.925, 47.563),
      ),
    ];
    final p = placeDevices(devices);
    expect(p['a']!.surveyed, isFalse);
    final links = mapLinks(p, effectiveParents(devices));
    expect(links.single.pointToPoint, isTrue);
    expect(links.single.hasAiming, isFalse);
    expect(links.single.fresnelM, isNull);
  });

  test('a sketched antenna gives no aiming figures', () {
    final devices = [
      dev('a', '10.0.0.2', kind: DeviceKind.antenna, at: pos(-18.912, 47.537)),
      dev(
        'b',
        '10.0.0.3',
        kind: DeviceKind.antenna,
        parent: 'a',
        at: pos(-18.925, 47.563, sketch: true, acc: 40),
      ),
    ];
    final p = placeDevices(devices);
    final links = mapLinks(p, effectiveParents(devices));
    expect(links.single.pointToPoint, isTrue);
    expect(links.single.hasAiming, isFalse);
    expect(links.single.fresnelM, isNull);
    expect(links.single.distanceM, greaterThan(3000));
  });

  test('same links as effectiveParents in the step 1 cases', () {
    final subnet = [Subnet(id: 's', name: 'S', cidr: '10.0.0.0/24')];
    final cases = <List<Device>>[
      [
        dev('r', '10.0.0.1', kind: DeviceKind.router),
        dev('a', '10.0.0.2', parent: 'b'),
        dev('b', '10.0.0.3', parent: 'a'),
      ],
      [
        dev('r', '10.0.0.1', kind: DeviceKind.router),
        dev('a', '10.0.0.2', parent: 'disparu'),
        dev('c', '10.0.0.4', parent: 'a'),
      ],
      [dev('r', '10.0.0.1', kind: DeviceKind.router), dev('x', '172.16.0.9')],
    ];
    for (final devices in cases) {
      for (final (i, x) in devices.indexed) {
        x.position = pos(-18.9 + i / 1000, 47.5);
      }
      final parents = effectiveParents(devices, subnets: subnet);
      final p = placeDevices(devices, subnets: subnet);
      expect(p.values.every((x) => !x.estimated), isTrue);
      expect(
        {for (final l in mapLinks(p, parents)) l.b: (l.a, l.explicit)},
        {
          for (final e in parents.entries)
            if (e.value.$1 != null)
              e.key: (e.value.$1, e.value.$2 == ParentSource.explicit),
        },
      );
    }
  });

  test('1000 devices are placed without error', () {
    final devices = [
      dev('r', '10.0.0.1', kind: DeviceKind.router, at: pos(-18.9, 47.5)),
      for (var i = 0; i < 999; i++)
        dev(
          'd$i',
          '10.0.${i ~/ 250}.${i % 250 + 2}',
          kind: i % 10 == 0 ? DeviceKind.accessPoint : DeviceKind.phone,
          parent: i % 10 == 0 ? 'r' : 'd${i - i % 10}',
        ),
    ];
    final p = placeDevices(devices);
    expect(p, hasLength(1000));
    expect(mapLinks(p, effectiveParents(devices)), hasLength(999));
  });
}
