import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/accounting.dart';
import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/shaper.dart';
import 'package:netconfig/net/fingerprint.dart';
import 'package:netconfig/net/net_tools.dart';

void main() {
  group('Cidr', () {
    test('parses and normalises', () {
      final c = Cidr.tryParse('192.168.10.37/24')!;
      expect(c.toString(), '192.168.10.0/24');
      expect(c.hostCount, 254);
      expect(c.netmask, '255.255.255.0');
      expect(c.contains('192.168.10.200'), isTrue);
      expect(c.contains('192.168.11.1'), isFalse);
      expect(c.hosts().first, '192.168.10.1');
      expect(c.hosts().last, '192.168.10.254');
    });

    test('rejects malformed input', () {
      for (final bad in [
        '',
        '10.0.0.0',
        '10.0.0.0/33',
        '300.1.1.1/24',
        '10.0.0.0/24; rm -rf /',
        'a.b.c.d/8',
      ]) {
        expect(Cidr.tryParse(bad), isNull, reason: bad);
      }
    });

    test('detects overlaps', () {
      final a = Cidr.tryParse('10.0.0.0/16')!;
      expect(a.overlaps(Cidr.tryParse('10.0.5.0/24')!), isTrue);
      expect(a.overlaps(Cidr.tryParse('10.1.0.0/24')!), isFalse);
    });
  });

  group('UsageLedger', () {
    test('first reading is a baseline, then deltas, then reset', () {
      final l = UsageLedger();
      final day = DateTime(2026, 5, 10);
      CounterReading r(int down, int up) =>
          CounterReading('k', 's1', Traffic(down, up));
      l.record([r(1000, 100)], day);
      expect(l.onDay('s1', day).total, 0);
      l.record([r(1500, 150)], day);
      expect(l.onDay('s1', day).down, 500);
      expect(l.onDay('s1', day).up, 50);
      // Counter restarted from zero on the device.
      l.record([r(200, 20)], day);
      expect(l.onDay('s1', day).down, 700);
    });

    test('survives a JSON round trip', () {
      final l = UsageLedger()
        ..add('s1', DateTime(2026, 5, 10), const Traffic(7, 3));
      final back = UsageLedger.fromJson(
        l.toJson().map((k, v) => MapEntry(k, v)),
      );
      expect(back.onDay('s1', DateTime(2026, 5, 10)).total, 10);
    });
  });

  group('billing', () {
    test('period follows the billing day', () {
      final p = Period.current(DateTime(2026, 3, 4), 10);
      expect(p.start, DateTime(2026, 2, 10));
      expect(p.end, DateTime(2026, 3, 10));
      final q = Period.current(DateTime(2026, 1, 15), 10);
      expect(q.previous.start, DateTime(2025, 12, 10));
    });

    final subs = [
      Subnet(id: 'a', name: 'A', cidr: '10.0.1.0/24', sharePct: 50),
      Subnet(id: 'b', name: 'B', cidr: '10.0.2.0/24', sharePct: 30),
    ];
    const usage = {'a': Traffic(300), 'b': Traffic(100)};

    test('splits by usage', () {
      final c = splitCost(Plan(monthlyCost: 200000), subs, usage);
      expect(c['a'], 150000);
      expect(c['b'], 50000);
    });

    test('splits equally when nothing was measured', () {
      final c = splitCost(Plan(monthlyCost: 200000), subs, const {});
      expect(c['a'], 100000);
    });

    test('fixed shares leave the remainder unassigned', () {
      final c = splitCost(
        Plan(monthlyCost: 200000, split: CostSplit.fixed),
        subs,
        usage,
      );
      expect(c['a'], 100000);
      expect(c['b'], 60000);
      expect(c[''], 40000);
    });

    test('quota detection', () {
      final s = Subnet(id: 'a', name: 'A', cidr: '10.0.1.0/24', quotaGb: 1);
      expect(overQuota(s, const Traffic(999999999)), isFalse);
      expect(overQuota(s, const Traffic(900000000, 100000000)), isTrue);
    });
  });

  group('ShaperPlan', () {
    ShaperPlan plan({
      String lan = 'br-lan',
      String wan = 'eth0',
      Set<String> over = const {},
    }) => ShaperPlan(
      lanIfs: [lan],
      wanIf: wan,
      overQuota: over,
      subnets: [
        Subnet(
          id: 'a',
          name: r'Bureau"; reboot; $(x)',
          cidr: '192.168.10.0/24',
          downKbps: 8000,
          upKbps: 2000,
          priority: 2,
          quotaAction: QuotaAction.throttle,
        ),
      ],
    );

    test('refuses interface names that could inject commands', () {
      for (final bad in [
        'eth0; reboot',
        r'$(id)',
        'a b',
        '-x',
        '',
        'eth0\nrm',
      ]) {
        expect(ShaperPlan.isValidIface(bad), isFalse, reason: bad);
      }
      expect(plan(lan: 'eth0; reboot').validate(), isNotNull);
      expect(() => plan(wan: '`id`').build(), throwsStateError);
      expect(plan(lan: 'eth0').validate(), isNotNull);
    });

    test('script contains limits but never user-supplied names', () {
      final script = plan().build();
      expect(script, contains('ip saddr 192.168.10.0/24 meta mark set 0x6e10'));
      expect(
        script,
        contains(
          'dev br-lan parent 1: classid 1:10 htb rate 8000kbit ceil 8000kbit prio 1',
        ),
      );
      expect(
        script,
        contains(
          'dev eth0 parent 1: classid 1:10 htb rate 2000kbit ceil 2000kbit prio 1',
        ),
      );
      expect(script, isNot(contains('reboot')));
      expect(script, isNot(contains('Bureau')));
    });

    test('throttles a subnet over quota', () {
      expect(plan(over: {'a'}).build(), contains('ceil 256kbit'));
    });

    test('parses tc statistics', () {
      const out = '''
@dev br-lan
class htb 1:10 root prio 1 rate 8Mbit ceil 8Mbit burst 1600b cburst 1600b
 Sent 5000 bytes 40 pkt (dropped 0, overlimits 0 requeues 0)
class htb 1:fff root prio 7 rate 10Gbit ceil 10Gbit burst 0b cburst 0b
 Sent 99 bytes 1 pkt (dropped 0, overlimits 0 requeues 0)
@dev eth0
class htb 1:10 root prio 1 rate 2Mbit ceil 2Mbit burst 1600b cburst 1600b
 Sent 700 bytes 9 pkt (dropped 0, overlimits 0 requeues 0)
''';
      final r = plan().parseStats(out, 'c1');
      expect(r, hasLength(1));
      expect(r.single.subnetId, 'a');
      expect(r.single.traffic.down, 5000);
      expect(r.single.traffic.up, 700);
    });
  });

  group('recognition', () {
    test('MikroTik by Winbox port', () {
      final f = classify(const Evidence(ports: [22, 80, 8291]));
      expect(f.kind, DeviceKind.router);
      expect(f.connector, ConnectorType.mikrotik);
      expect(f.certain, isTrue);
    });

    test('airOS antenna by web page', () {
      final f = classify(const Evidence(ports: [80], httpTitle: 'airOS'));
      expect(f.kind, DeviceKind.antenna);
      expect(f.connector, ConnectorType.airos);
    });

    test('Pharos antenna and OpenWrt router', () {
      expect(
        classify(const Evidence(ports: [80], httpBody: '<b>PharOS</b>')).kind,
        DeviceKind.antenna,
      );
      final f = classify(
        const Evidence(ports: [80], httpBody: 'LuCI - Lua', isGateway: true),
      );
      expect(f.kind, DeviceKind.router);
      expect(f.connector, ConnectorType.linuxSsh);
    });

    test('gateway defaults to router, unknown stays unknown', () {
      expect(classify(const Evidence(isGateway: true)).kind, DeviceKind.router);
      expect(classify(const Evidence()).kind, DeviceKind.unknown);
      expect(classify(const Evidence(ports: [62078])).kind, DeviceKind.phone);
    });
  });

  group('tools', () {
    test('target validation blocks option and shell injection', () {
      for (final ok in ['192.168.1.1', 'example.mg', '10.0.0.0/24']) {
        expect(isValidTarget(ok), isTrue, reason: ok);
      }
      for (final bad in ['-oN /tmp/x', '1.1.1.1; id', r'$(id)', '', 'a b']) {
        expect(isValidTarget(bad), isFalse, reason: bad);
      }
    });

    test('parses nmap XML', () {
      const xml =
          '<ports><port protocol="tcp" portid="22"><state state="open"/>'
          '<service name="ssh" product="OpenSSH"/></port>'
          '<port protocol="tcp" portid="23"><state state="closed"/></port></ports>';
      final p = parseNmapPorts(xml);
      expect(p, hasLength(1));
      expect(p.single.port, 22);
      expect(p.single.service, 'ssh (OpenSSH)');
    });
  });
}
