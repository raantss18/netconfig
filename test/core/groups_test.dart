import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/demo.dart';
import 'package:netconfig/core/groups.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/store.dart';

DeviceGroup _g(String id, String name, [Set<String>? members]) =>
    DeviceGroup(id: id, name: name, memberIds: members);

Device _d(String id, String ip) => Device(id: id, ip: ip);

void main() {
  group('DeviceGroup JSON', () {
    test('round trip, members sorted', () {
      final g = DeviceGroup(
        id: 'abcd1234',
        name: 'Famille',
        kind: GroupKind.family,
        colorIndex: 5,
        notes: 'deux\nlignes',
        memberIds: {'zz', 'aa'},
      );
      final j = jsonDecode(jsonEncode(g)) as Map<String, dynamic>;
      expect(j['members'], ['aa', 'zz']);
      final back = DeviceGroup.tryFromJson(j)!;
      expect(back.id, 'abcd1234');
      expect(back.name, 'Famille');
      expect(back.kind, GroupKind.family);
      expect(back.colorIndex, 5);
      expect(back.notes, 'deux\nlignes');
      expect(back.memberIds, {'aa', 'zz'});
      expect(back.toJson(), g.toJson());
    });

    test('rejects what is not a group', () {
      expect(DeviceGroup.tryFromJson(42), isNull);
      expect(DeviceGroup.tryFromJson({'id': 1}), isNull);
      expect(DeviceGroup.tryFromJson({'id': 'xyz'}), isNull);
      expect(DeviceGroup.tryFromJson({'id': 'ABCD1234'}), isNull);
      expect(DeviceGroup.tryFromJson({'id': 'abcd12345'}), isNull);
    });

    test('wrong types give default values', () {
      final g = DeviceGroup.tryFromJson({
        'id': 'abcd1234',
        'color': 1.5,
        'name': 7,
        'kind': 3,
        'notes': [1],
        'members': 'pc1',
      })!;
      expect(g.colorIndex, 0);
      expect(g.name, '');
      expect(g.kind, GroupKind.other);
      expect(g.notes, '');
      expect(g.memberIds, isEmpty);
    });

    test('color is bounded, unknown keys ignored, members filtered', () {
      final g = DeviceGroup.tryFromJson({
        'id': 'abcd1234',
        'name': 'A',
        'color': 42,
        'futur': {'x': 1},
        'members': ['pc1', 3, null, 'tv'],
      })!;
      expect(g.colorIndex, 7);
      expect(
        DeviceGroup.tryFromJson({'id': 'abcd1234', 'color': -3})!.colorIndex,
        0,
      );
      expect(g.memberIds, {'pc1', 'tv'});
      expect(g.toJson().containsKey('futur'), isFalse);
    });

    test('name and notes are cleaned and truncated at load', () {
      final g = DeviceGroup.tryFromJson({
        'id': 'abcd1234',
        'name': 'Fami\u202Elle\u200B ${'x' * 60}',
        'notes': 'n' * 300,
      })!;
      expect(g.name.contains('\u202E'), isFalse);
      expect(g.name.contains('\u200B'), isFalse);
      expect(g.name, startsWith('Famille '));
      expect(g.name.runes.length, maxGroupNameLength);
      expect(g.notes.runes.length, maxGroupNotesLength);
    });
  });

  group('validateGroupName', () {
    final groups = [_g('a0000001', 'Famille'), _g('a0000002', 'Bureau')];

    test('empty or blank', () {
      expect(validateGroupName('', groups), isNotNull);
      expect(validateGroupName('  \u200B ', groups), isNotNull);
    });

    test('40 runes pass, 41 do not (accents and emoji)', () {
      final forty = 'é' * 38 + '📡😀';
      expect(forty.runes.length, 40);
      expect(validateGroupName(forty, groups), isNull);
      expect(validateGroupName('${forty}x', groups), isNotNull);
    });

    test('duplicate ignores case, except for the group itself', () {
      expect(validateGroupName('famille', groups), isNotNull);
      expect(validateGroupName(' FAMILLE ', groups), isNotNull);
      expect(validateGroupName('famille', groups, selfId: 'a0000001'), isNull);
      expect(validateGroupName('Clients', groups), isNull);
    });

    test('validateGroupCount', () {
      expect(validateGroupCount(99), isNull);
      expect(validateGroupCount(100), isNotNull);
    });
  });

  group('filters and sections', () {
    final devices = [
      _d('srv', '10.0.0.10'),
      _d('pc1', '10.0.0.2'),
      _d('tv', '10.0.1.5'),
      _d('free', '10.0.0.99'),
    ];
    final a = _g('aaaaaaaa', 'Alpha', {'srv', 'pc1'});
    final b = _g('bbbbbbbb', 'beta', {'srv', 'tv'});
    final groups = [b, a];
    Device dev(String id) => devices.firstWhere((d) => d.id == id);

    test('matchesGroupFilter', () {
      bool m(String id, Set<String> f) =>
          matchesGroupFilter(dev(id), f, groups);
      expect(devices.every((d) => matchesGroupFilter(d, {}, groups)), isTrue);
      expect(m('pc1', {a.id}), isTrue);
      expect(m('tv', {a.id}), isFalse);
      expect(m('free', {a.id}), isFalse);
      expect(m('tv', {a.id, b.id}), isTrue);
      expect(m('free', {noGroupKey}), isTrue);
      expect(m('pc1', {noGroupKey}), isFalse);
      expect(m('pc1', {a.id, noGroupKey}), isTrue);
      expect(m('free', {a.id, noGroupKey}), isTrue);
      expect(m('tv', {a.id, noGroupKey}), isFalse);
    });

    test('groupSections', () {
      final sections = groupSections(devices, groups);
      expect(sections.map((x) => x.$1?.name), ['Alpha', 'beta', null]);
      expect(sections[0].$2.map((d) => d.id), ['pc1', 'srv']);
      expect(sections[1].$2.map((d) => d.id), ['srv', 'tv']);
      expect(sections[2].$2.map((d) => d.id), ['free']);
      final noLoose = groupSections(
        devices.where((d) => d.id != 'free').toList(),
        groups,
      );
      expect(noLoose.map((x) => x.$1?.name), ['Alpha', 'beta']);
    });

    test('sortedGroups ignores case and accents', () {
      expect(nameSortKey('Équipe Ça'), 'equipe ca');
      final sorted = sortedGroups([
        _g('a0000001', 'famille'),
        _g('a0000002', 'Équipements'),
        _g('a0000003', 'Bureau'),
      ]);
      expect(sorted.map((g) => g.name), ['Bureau', 'Équipements', 'famille']);
    });

    test('groupsContaining', () {
      expect(groupsContaining(dev('srv'), groups).map((g) => g.name), [
        'Alpha',
        'beta',
      ]);
      expect(groupsContaining(dev('free'), groups), isEmpty);
    });

    test('subnetsOfGroup without duplicates', () {
      final subnets = [
        Subnet(id: 's1', name: 'Un', cidr: '10.0.0.0/24'),
        Subnet(id: 's2', name: 'Deux', cidr: '10.0.1.0/24'),
        Subnet(id: 's3', name: 'Trois', cidr: '10.0.2.0/24'),
      ];
      expect(subnetsOfGroup(a, devices, subnets).map((s) => s.id), ['s1']);
      expect(subnetsOfGroup(b, devices, subnets).map((s) => s.id), [
        's1',
        's2',
      ]);
    });

    test('pruneGroups', () {
      final many = [
        for (var i = 0; i < 120; i++)
          _g(i.toRadixString(16).padLeft(8, '0'), 'G$i'),
      ];
      expect(pruneGroups(many, const []), hasLength(maxGroups));

      final pruned = pruneGroups(
        [
          _g('aaaaaaaa', 'Un', {'pc1', 'inconnu'}),
          _g('aaaaaaaa', 'Doublon'),
          _g('bbbbbbbb', ''),
          _g('cccccccc', 'un'),
        ],
        ['pc1'],
      );
      expect(pruned.map((g) => g.id), ['aaaaaaaa', 'bbbbbbbb', 'cccccccc']);
      expect(pruned[0].name, 'Un');
      expect(pruned[0].memberIds, {'pc1'});
      expect(pruned[1].name, 'Groupe bbbbbbbb');
      expect(pruned[2].name, 'Groupe cccccccc');

      final clash = pruneGroups([
        _g('aaaaaaaa', 'Groupe bbbbbbbb'),
        _g('cccccccc', 'Groupe bbbbbbbb (2)'),
        _g('bbbbbbbb', ''),
      ], const []);
      expect(clash.map((g) => g.name), [
        'Groupe bbbbbbbb',
        'Groupe bbbbbbbb (2)',
        'Groupe bbbbbbbb (3)',
      ]);
      for (final g in clash) {
        expect(validateGroupName(g.name, clash, selfId: g.id), isNull);
      }
    });
  });

  group('Store', () {
    late Directory dir;
    late File state;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('netconfig_groups_');
      state = File('${dir.path}/state.json');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Map<String, dynamic> fixture() =>
        jsonDecode(File('test/fixtures/state_v011.json').readAsStringSync())
            as Map<String, dynamic>;

    void writeConnectors() => File('${dir.path}/connectors.json')
        .writeAsStringSync(
          jsonEncode([
            {'id': '9b0e7a21', 'name': 'MikroTik', 'type': 'mikrotik'},
          ]),
        );

    test('bad group entries do not lose anything else', () async {
      final j = fixture()
        ..['groups'] = [
          42,
          {'id': 1},
          {
            'id': 'abcd1234',
            'name': 'Bureau',
            'members': ['3fa1c2d4', 'disparu'],
          },
        ];
      state.writeAsStringSync(jsonEncode(j));
      writeConnectors();
      final d = await Store(dir).load();
      expect(d.devices, hasLength(4));
      expect(d.ledger.days, isNotEmpty);
      expect(d.connectors.single.id, '9b0e7a21');
      expect(d.groups.single.name, 'Bureau');
      expect(d.groups.single.memberIds, {'3fa1c2d4'});
      expect(d.unknownKeys, isEmpty);
      expect(File('${state.path}.corrompu').existsSync(), isFalse);
    });

    for (final bad in <Object>[
      'texte',
      <String, Object>{'a': 1},
    ]) {
      test('groups of the wrong type give [] ($bad)', () async {
        state.writeAsStringSync(jsonEncode(fixture()..['groups'] = bad));
        final d = await Store(dir).load();
        expect(d.groups, isEmpty);
        expect(d.devices, hasLength(4));
        expect(File('${state.path}.corrompu').existsSync(), isFalse);
      });
    }

    test('an old file without groups gives []', () async {
      state.writeAsStringSync(jsonEncode(fixture()));
      final d = await Store(dir).load();
      expect(d.groups, isEmpty);
    });

    test('groups survive a save and a load', () async {
      state.writeAsStringSync(jsonEncode(fixture()));
      final d = await Store(dir).load();
      d.groups = [
        _g('abcd1234', 'Bureau', {'3fa1c2d4', 'c0ffee01'}),
      ];
      await Store(dir).save(d);
      final again = await Store(dir).load();
      expect(again.groups.single.memberIds, {'3fa1c2d4', 'c0ffee01'});
      // Devices are written as before: membership is kept in the group.
      final saved = jsonDecode(state.readAsStringSync()) as Map;
      expect(saved['devices'], fixture()['devices']);
    });
  });

  test('demo groups are valid', () {
    final d = demoData();
    final ids = {for (final x in d.devices) x.id};
    expect(d.groups.map((g) => g.id), [
      'a1000001',
      'a1000002',
      'a1000003',
      'a1000004',
    ]);
    for (final g in d.groups) {
      expect(groupIdPattern.hasMatch(g.id), isTrue);
      expect(ids.containsAll(g.memberIds), isTrue, reason: g.name);
      expect(
        validateGroupName(g.name, d.groups.where((o) => o.id != g.id).toList()),
        isNull,
      );
    }
    expect(d.groups.where((g) => g.contains('srv')), hasLength(2));
  });
}
