import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/geo.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/store.dart';

void main() {
  late Directory dir;
  late NetCubit cubit;
  late Device d;

  File state() => File('${dir.path}/state.json');

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('netconfig_pos_');
    cubit = NetCubit(Store(dir));
    d = Device(id: 'aa000001', ip: '192.168.1.9');
    await cubit.saveDevice(d);
  });
  tearDown(() async {
    await cubit.close();
    dir.deleteSync(recursive: true);
  });

  final at = LatLon.tryCreate(-18.9, 47.5)!;

  test('placeDevice with a NaN altitude changes nothing', () async {
    final before = state().readAsStringSync();
    final rev = cubit.state.rev;
    expect(await cubit.placeDevice(d, at, altM: double.nan), isFalse);
    expect(d.position, isNull);
    expect(cubit.state.rev, rev);
    expect(state().readAsStringSync(), before);
    await cubit.saveDevice(d);
    final j = jsonDecode(state().readAsStringSync()) as Map;
    expect((j['devices'] as List).single, isNot(contains('pos')));
  });

  test('placeDevice on the sketch stores an approximate position', () async {
    expect(await cubit.placeDevice(d, at, sketchAccuracyM: 48), isTrue);
    expect(d.position!.sketch, isTrue);
    expect(d.position!.accuracyM, 48);
    expect(d.position!.source, PositionSource.manual);
    final j = jsonDecode(state().readAsStringSync()) as Map;
    final pos = ((j['devices'] as List).single as Map)['pos'] as Map;
    expect(pos['sketch'], isTrue);
    expect(pos['lat'], -18.9);
    final back = await Store(dir).load();
    expect(back.devices.single.position!.at.lon, 47.5);
  });

  test('a sketch never replaces a typed position', () async {
    final typed = GeoPos.tryCreate(-18.91, 47.53, altM: 1300)!;
    expect(await cubit.setPosition(d, typed), isTrue);
    final before = state().readAsStringSync();
    expect(await cubit.placeDevice(d, at, sketchAccuracyM: 40), isFalse);
    expect(d.position!.sketch, isFalse);
    expect(d.position!.altM, 1300);
    expect(d.position!.at.lat, -18.91);
    expect(state().readAsStringSync(), before);
  });

  test('moving a sketch keeps its altitude', () async {
    final sk = GeoPos.tryCreate(-18.91, 47.53, altM: 1250.5, sketch: true)!;
    expect(await cubit.setPosition(d, sk), isTrue);
    expect(await cubit.placeDevice(d, at, sketchAccuracyM: 40), isTrue);
    expect(d.position!.sketch, isTrue);
    expect(d.position!.at.lat, -18.9);
    expect(d.position!.altM, 1250.5);
  });

  test('placeDevice refuses a negative sketch accuracy', () async {
    expect(await cubit.placeDevice(d, at, sketchAccuracyM: -1), isFalse);
    expect(d.position, isNull);
  });

  test(
    'setPosition refuses an estimated position, clearPosition clears',
    () async {
      final est = GeoPos.tryCreate(
        -18.9,
        47.5,
        source: PositionSource.estimated,
      )!;
      expect(await cubit.setPosition(d, est), isFalse);
      expect(d.position, isNull);
      final typed = GeoPos.tryCreate(-18.9, 47.5, altM: 1300)!;
      expect(await cubit.setPosition(d, typed), isTrue);
      expect(d.position!.altM, 1300);
      await cubit.clearPosition(d);
      expect(d.position, isNull);
      final j = jsonDecode(state().readAsStringSync()) as Map;
      expect((j['devices'] as List).single, isNot(contains('pos')));
    },
  );

  test('an unknown device is refused', () async {
    final other = Device(id: 'aa000002', ip: '192.168.1.10');
    expect(await cubit.placeDevice(other, at), isFalse);
    expect(other.position, isNull);
  });
}
