import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/core/store.dart';

const _connectors = [
  {
    'id': '9b0e7a21',
    'name': 'MikroTik bureau',
    'type': 'mikrotik',
    'host': '192.168.1.1',
    'port': null,
    'username': 'admin',
    'password': 'motdepasse-de-test',
    'tls': true,
    'allowSelfSigned': true,
    'lanIf': '',
    'wanIf': '',
    'linkDownKbps': null,
    'linkUpKbps': null,
    'hostKey': null,
    'applied': <String>[],
  },
];

void main() {
  late Directory dir;
  late File state;
  late File secrets;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('netconfig_store_');
    state = File('${dir.path}/state.json');
    secrets = File('${dir.path}/connectors.json');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void writeFixture() {
    File('test/fixtures/state_v011.json').copySync(state.path);
    secrets.writeAsStringSync(jsonEncode(_connectors));
  }

  Object? read(File f) => jsonDecode(f.readAsStringSync());

  test('a 0.1.1 state.json loads entirely and saves back unchanged', () async {
    writeFixture();
    final original = read(state)! as Map<String, dynamic>;
    // This version adds empty 'groups' and 'measurements' lists and the
    // default speed settings; 0.1.1 ignores them.
    final saved = {
      ...original,
      'groups': <Object>[],
      'measurements': <Object>[],
      'speed': const SpeedSettings().toJson(),
    };
    final d = await Store(dir).load();
    expect(d.devices.map((x) => x.id), [
      '3fa1c2d4',
      '77ab01ce',
      'c0ffee01',
      'c0ffee02',
    ]);
    expect(d.devices[2].parentId, '3fa1c2d4');
    expect(d.devices[0].extra['Système'], 'MikroTik RouterOS');
    expect(d.subnets.map((s) => s.cidr), ['192.168.1.0/24', '192.168.2.0/24']);
    expect(d.subnets[1].quotaAction, QuotaAction.throttle);
    expect(d.plan.monthlyCost, 250000);
    expect(d.plan.billingDay, 5);
    expect(d.ledger.days['2026-11-29']!['bureau'], [3200000000, 540000000]);
    expect(d.enforced, {'5e1f0a9b'});
    expect(d.connectors.single.name, 'MikroTik bureau');
    expect(d.connectors.single.type, ConnectorType.mikrotik);
    expect(d.unknownKeys, isEmpty);
    expect(File('${state.path}.corrompu').existsSync(), isFalse);
    expect(File('${secrets.path}.corrompu').existsSync(), isFalse);

    await Store(dir).save(d);
    expect(read(state), saved);
    expect(read(secrets), jsonDecode(jsonEncode(_connectors)));

    final again = await Store(dir).load();
    await Store(dir).save(again);
    expect(read(state), saved);
  });

  test('an unreadable state.json keeps the connectors', () async {
    writeFixture();
    state.writeAsStringSync('{');
    final d = await Store(dir).load();
    expect(d.devices, isEmpty);
    expect(d.connectors.single.id, '9b0e7a21');
    final copy = File('${state.path}.corrompu');
    expect(copy.readAsStringSync(), '{');
    if (Platform.isLinux) {
      expect(copy.statSync().modeString(), 'rw-------');
    }
    expect(File('${secrets.path}.corrompu').existsSync(), isFalse);
  });

  test('an unreadable connectors.json keeps the devices', () async {
    writeFixture();
    secrets.writeAsStringSync('[{"id": 3');
    final d = await Store(dir).load();
    expect(d.devices, hasLength(4));
    expect(d.subnets, hasLength(2));
    expect(d.connectors, isEmpty);
    final copy = File('${secrets.path}.corrompu');
    expect(copy.readAsStringSync(), '[{"id": 3');
    if (Platform.isLinux) {
      expect(copy.statSync().modeString(), 'rw-------');
    }
    expect(File('${state.path}.corrompu').existsSync(), isFalse);
  });

  test(
    'a stale world-readable .corrompu copy is replaced owner-only',
    () async {
      writeFixture();
      final copy = File('${secrets.path}.corrompu')..writeAsStringSync('vieux');
      if (Platform.isLinux) await Process.run('chmod', ['644', copy.path]);
      await Process.run('chmod', ['644', secrets.path]);
      secrets.writeAsStringSync('[{"id": 3');
      await Store(dir).load();
      expect(copy.readAsStringSync(), '[{"id": 3');
      if (Platform.isLinux) {
        expect(copy.statSync().modeString(), 'rw-------');
      }
    },
  );

  test('a wrongly typed state.json is kept aside', () async {
    state.writeAsStringSync('{"devices": [{"id": 1}]}');
    final d = await Store(dir).load();
    expect(d.devices, isEmpty);
    expect(File('${state.path}.corrompu').existsSync(), isTrue);
  });

  test('unknown top-level keys survive a load and a save', () async {
    writeFixture();
    final j = read(state)! as Map<String, dynamic>;
    j['futur'] = {'a': 1};
    j['devices'] = <Object>[];
    state.writeAsStringSync(jsonEncode(j));
    final d = await Store(dir).load();
    expect(d.unknownKeys, {
      'futur': {'a': 1},
    });
    await Store(dir).save(d);
    final saved = read(state)! as Map<String, dynamic>;
    expect(saved['futur'], {'a': 1});
    expect(saved['subnets'], hasLength(2));
  });

  test('known keys win over unknown ones of the same name', () async {
    final d = NetData()
      ..unknownKeys = {'devices': 'ancien', 'autre': true}
      ..enforced = {'x'};
    await Store(dir).save(d);
    final saved = read(state)! as Map<String, dynamic>;
    expect(saved['devices'], isEmpty);
    expect(saved['autre'], isTrue);
    expect(saved['enforced'], ['x']);
  });

  test('knownKeys lists every key written by save', () async {
    await Store(dir).save(NetData());
    final saved = read(state)! as Map<String, dynamic>;
    expect(saved.keys.toSet(), Store.knownKeys.toSet());
  });

  test('two saves without await leave the last version, valid', () async {
    final store = Store(dir);
    final first = NetData()..devices = [Device(id: 'aaaaaaaa', ip: '10.0.0.1')];
    final second = NetData()
      ..devices = [
        Device(id: 'bbbbbbbb', ip: '10.0.0.2'),
        Device(id: 'cccccccc', ip: '10.0.0.3'),
      ];
    final a = store.save(first);
    final b = store.save(second);
    await Future.wait([a, b]);
    final saved = read(state)! as Map<String, dynamic>;
    expect((saved['devices'] as List).map((e) => (e as Map)['id']), [
      'bbbbbbbb',
      'cccccccc',
    ]);
    expect(File('${state.path}.tmp').existsSync(), isFalse);
  });

  test('a failed save does not block the next ones', () async {
    final store = Store(dir);
    // A directory where state.json.tmp should be makes the write fail.
    Directory('${state.path}.tmp').createSync();
    await expectLater(store.save(NetData()), throwsA(anything));
    Directory('${state.path}.tmp').deleteSync();
    await store.save(NetData()..enforced = {'ok'});
    expect((read(state)! as Map)['enforced'], ['ok']);
  });

  test('state.json and connectors.json are owner-only', () async {
    await Store(dir).save(NetData());
    expect(state.statSync().modeString(), 'rw-------');
    expect(secrets.statSync().modeString(), 'rw-------');
  }, skip: !Platform.isLinux);

  group('Store.section', () {
    final j = {
      'nombres': [1, 2],
      'texte': 'x',
    };

    test('returns the parsed value', () {
      expect(Store.section(j, 'nombres', (raw) => (raw! as List).length, 0), 2);
    });

    test('falls back on any failure', () {
      expect(Store.section(j, 'texte', (raw) => (raw! as List).length, -1), -1);
      expect(
        Store.section(j, 'absent', (raw) => (raw! as List).length, -1),
        -1,
      );
    });
  });
}
