import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/demo.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/topology.dart';
import 'package:netconfig/ui/tree_page.dart';

const _explicit = ParentSource.explicit;
const _router = ParentSource.subnetRouter;
const _none = ParentSource.none;

void main() {
  test('demo: same parents as the 0.1.1 network tree', () {
    final d = demoData();
    final p = effectiveParents(d.devices, subnets: d.subnets);
    // Frozen from buildTree before it used effectiveParents.
    expect(p, {
      'gw': (null, _none),
      'sw': ('gw', _router),
      'srv': ('sw', _explicit),
      'pc1': ('sw', _explicit),
      'imp': ('gw', _router),
      'ant1': ('gw', _router),
      'ant2': ('ant1', _explicit),
      'ap2': ('ant2', _explicit),
      'tel1': ('ap2', _explicit),
      'tv': ('ap2', _explicit),
      'ap3': ('gw', _router),
      'tel2': ('ap3', _explicit),
    });
  });

  test('demo: the tree hangs every device under its effective parent', () {
    final d = demoData();
    final s = NetState(data: d, gateway: '192.168.10.1');
    final p = effectiveParents(
      d.devices,
      gateway: s.gateway,
      subnets: d.subnets,
    );
    final seen = <String, String?>{};
    // The node class is private to tree_page.dart: walk it dynamically.
    void walk(dynamic node, String? parentDevice) {
      // Private node type, see above.
      // ignore: avoid_dynamic_calls
      final dev = node.device as Device?;
      if (dev != null) seen[dev.id] = parentDevice;
      // Private node type, see above.
      // ignore: avoid_dynamic_calls
      for (final c in node.children as List) {
        walk(c, dev?.id ?? parentDevice);
      }
    }

    walk(buildTree(s), null);
    expect(seen, {for (final e in p.entries) e.key: e.value.$1});
  });

  Device dev(String id, String ip, {String? parent, DeviceKind? kind}) =>
      Device(
        id: id,
        ip: ip,
        parentId: parent,
        kind: kind ?? DeviceKind.computer,
      );

  test('a cycle gives no parent to either device', () {
    final p = effectiveParents([
      dev('a', '10.0.0.2', parent: 'b'),
      dev('b', '10.0.0.3', parent: 'a'),
    ]);
    expect(p['a'], (null, _none));
    expect(p['b'], (null, _none));
  });

  test('a cycle inside a subnet falls back to its router', () {
    final p = effectiveParents(
      [
        dev('r', '10.0.0.1', kind: DeviceKind.router),
        dev('a', '10.0.0.2', parent: 'b'),
        dev('b', '10.0.0.3', parent: 'a'),
      ],
      subnets: [Subnet(id: 's', name: 'S', cidr: '10.0.0.0/24')],
    );
    expect(p['a'], ('r', _router));
    expect(p['b'], ('r', _router));
  });

  test('a deleted parent falls back to the subnet router', () {
    final p = effectiveParents(
      [
        dev('r', '10.0.0.1', kind: DeviceKind.router),
        dev('a', '10.0.0.2', parent: 'disparu'),
        dev('c', '10.0.0.4', parent: 'a'),
      ],
      subnets: [Subnet(id: 's', name: 'S', cidr: '10.0.0.0/24')],
    );
    expect(p['a'], ('r', _router));
    // The whole chain must be sound, as in the tree.
    expect(p['c'], ('r', _router));
    expect(p['r'], (null, _none));
  });

  test('a device outside every subnet has no parent', () {
    final p = effectiveParents(
      [dev('r', '10.0.0.1', kind: DeviceKind.router), dev('x', '172.16.0.9')],
      subnets: [Subnet(id: 's', name: 'S', cidr: '10.0.0.0/24')],
    );
    expect(p['x'], (null, _none));
  });

  test('the router inside the range owns the subnet, else the gateway', () {
    final devices = [
      dev('r1', '10.0.0.1', kind: DeviceKind.router),
      dev('r2', '10.0.1.1', kind: DeviceKind.router),
      dev('a', '10.0.1.5'),
      dev('b', '10.0.2.5'),
    ];
    final subnets = [
      Subnet(id: 's1', name: 'S1', cidr: '10.0.1.0/24'),
      Subnet(id: 's2', name: 'S2', cidr: '10.0.2.0/24'),
    ];
    final p = effectiveParents(devices, gateway: '10.0.1.1', subnets: subnets);
    expect(p['a'], ('r2', _router));
    // No router inside 10.0.2.0/24: the gateway comes first.
    expect(p['b'], ('r2', _router));
    final q = effectiveParents(devices, subnets: subnets);
    expect(q['b'], ('r1', _router));
  });

  test('no router at all: subnet devices have no parent', () {
    final p = effectiveParents(
      [dev('a', '10.0.0.2')],
      subnets: [Subnet(id: 's', name: 'S', cidr: '10.0.0.0/24')],
    );
    expect(p['a'], (null, _none));
  });
}
