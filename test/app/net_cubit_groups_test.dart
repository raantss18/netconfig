import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/models.dart';

void main() {
  late NetCubit cubit;
  late String devicesJson;

  String dump() => jsonEncode(cubit.state.data.devices);
  Device dev(String id) =>
      cubit.state.data.devices.firstWhere((d) => d.id == id);
  DeviceGroup grp(String id) => cubit.state.groupById(id)!;

  setUp(() {
    cubit = NetCubit(null)..enterDemo();
    devicesJson = dump();
  });
  tearDown(() async {
    // Groups never touch the devices themselves.
    expect(dump(), devicesJson);
    await cubit.close();
  });

  test('saveGroup refuses an empty name', () async {
    final before = cubit.state.data.groups.length;
    final rev = cubit.state.rev;
    final error = await cubit.saveGroup(DeviceGroup(id: 'b0000001', name: ''));
    expect(error, isNotNull);
    expect(cubit.state.data.groups, hasLength(before));
    expect(cubit.state.rev, rev);
  });

  test('saveGroup refuses a duplicate name and a bad id', () async {
    expect(
      await cubit.saveGroup(DeviceGroup(id: 'b0000001', name: 'comptabilité')),
      isNotNull,
    );
    expect(
      await cubit.saveGroup(DeviceGroup(id: 'pas-un-id', name: 'Neuf')),
      isNotNull,
    );
    expect(cubit.state.data.groups, hasLength(4));
  });

  test('saveGroup creates, cleans and bumps rev', () async {
    final rev = cubit.state.rev;
    final error = await cubit.saveGroup(
      DeviceGroup(
        id: 'b0000001',
        name: '  Salle​ de réunion ',
        colorIndex: 12,
        memberIds: {'pc1', 'inconnu'},
      ),
    );
    expect(error, isNull);
    expect(cubit.state.rev, greaterThan(rev));
    final g = grp('b0000001');
    expect(g.name, 'Salle de réunion');
    expect(g.colorIndex, 7);
    expect(g.memberIds, {'pc1'});
  });

  test('saveGroup renames an existing group', () async {
    final g = grp('a1000002');
    final error = await cubit.saveGroup(
      DeviceGroup(id: g.id, name: 'COMPTABILITÉ', memberIds: g.memberIds),
    );
    expect(error, isNull);
    expect(grp('a1000002').name, 'COMPTABILITÉ');
    expect(cubit.state.data.groups, hasLength(4));
  });

  test('saveGroup refuses a new group past the maximum', () async {
    for (var i = 0; i < 96; i++) {
      final id = 'c${i.toRadixString(16).padLeft(7, '0')}';
      expect(await cubit.saveGroup(DeviceGroup(id: id, name: 'G$i')), isNull);
    }
    expect(cubit.state.data.groups, hasLength(100));
    expect(
      await cubit.saveGroup(DeviceGroup(id: 'dddddddd', name: 'De trop')),
      isNotNull,
    );
    // Editing an existing group is still possible.
    expect(
      await cubit.saveGroup(DeviceGroup(id: 'a1000001', name: 'Famille')),
      isNull,
    );
  });

  test('deleteGroup keeps every device', () async {
    final count = cubit.state.data.devices.length;
    await cubit.deleteGroup('a1000003');
    expect(cubit.state.groupById('a1000003'), isNull);
    expect(cubit.state.data.devices, hasLength(count));
  });

  test('addToGroup ignores unknown ids and reports the count', () async {
    await cubit.addToGroup('a1000004', ['tel1', 'tel2', 'fantome']);
    expect(grp('a1000004').memberIds, {'tel1', 'tel2'});
    expect(cubit.state.alert, '1 appareil(s) ajouté(s) à Client invité');
  });

  test('removeFromGroup', () async {
    await cubit.removeFromGroup('a1000002', ['pc1', 'tv']);
    expect(grp('a1000002').memberIds, {'srv', 'imp'});
  });

  test('setGroupsOf syncs exactly the requested set', () async {
    final srv = dev('srv');
    await cubit.setGroupsOf(srv, {'a1000001', 'a1000003'});
    expect(cubit.state.groupsOf(srv).map((g) => g.id), [
      'a1000003',
      'a1000001',
    ]);
    expect(grp('a1000002').contains('srv'), isFalse);
    await cubit.setGroupsOf(srv, {});
    expect(cubit.state.groupsOf(srv), isEmpty);
  });

  test('deleteDevice removes it from the groups', () async {
    await cubit.deleteDevice(dev('srv'));
    expect(cubit.state.data.groups.any((g) => g.contains('srv')), isFalse);
    devicesJson = dump();
  });
}
