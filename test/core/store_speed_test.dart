import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/speed.dart';
import 'package:netconfig/core/store.dart';

void main() {
  late Directory dir;
  late File state;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('netconfig_speed_');
    state = File('${dir.path}/state.json');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Map<String, dynamic> fixture() =>
      jsonDecode(File('test/fixtures/state_v011.json').readAsStringSync())
          as Map<String, dynamic>;

  test('corrupted measurements leave devices and subnets intact', () async {
    state.writeAsStringSync(
      jsonEncode(
        fixture()
          ..['measurements'] = [
            'une chaîne',
            42,
            {'id': 'ok000001', 'at': '2026-12-01T10:00:00Z', 'down': 'x'},
            {
              'id': 'ok000002',
              'at': '2026-12-02T10:00:00Z',
              'kind': 'lan',
              'down': 5000,
              'details': [1, 2],
            },
            {'id': 'bad', 'at': 'demain'},
          ]
          ..['speed'] = {'base': 'http://8.8.8.8/', 'streams': 'six'},
      ),
    );
    final d = await Store(dir).load();
    expect(d.devices, hasLength(4));
    expect(d.subnets, isNotEmpty);
    expect(d.measurements.map((m) => m.id), ['ok000001', 'ok000002']);
    expect(d.measurements.first.downKbps, isNull);
    expect(d.measurements.last.details, isEmpty);
    expect(d.speed.base, '');
    expect(d.speed.streams, 4);
    expect(File('${state.path}.corrompu').existsSync(), isFalse);
  });

  test('a measurements section that is not a list gives none', () async {
    state.writeAsStringSync(
      jsonEncode(
        fixture()
          ..['measurements'] = {'a': 1}
          ..['speed'] = 'rapide',
      ),
    );
    final d = await Store(dir).load();
    expect(d.devices, hasLength(4));
    expect(d.measurements, isEmpty);
    expect(d.speed.profile, SpeedProfile.standard);
  });

  test('caps of 500 measurements, 100 of them from a browser', () async {
    final base = DateTime.utc(2026);
    state.writeAsStringSync(
      jsonEncode(
        fixture()
          ..['measurements'] = [
            for (var i = 0; i < 650; i++)
              {
                'id': 'm$i',
                'at': base.add(Duration(minutes: i)).toIso8601String(),
                'kind': i < 200 ? 'browser' : 'local',
              },
          ],
      ),
    );
    final store = Store(dir);
    final d = await store.load();
    expect(d.measurements, hasLength(maxMeasurements));
    expect(
      d.measurements.where((m) => m.kind == MeasureKind.browser),
      hasLength(50),
    );
    await store.save(d);
    final saved = jsonDecode(state.readAsStringSync()) as Map;
    expect(saved['measurements'], hasLength(maxMeasurements));
    expect((saved['speed'] as Map)['profile'], 'standard');
  });

  test('the browser cap applies before the total one', () async {
    final base = DateTime.utc(2026);
    state.writeAsStringSync(
      jsonEncode(
        fixture()
          ..['measurements'] = [
            for (var i = 0; i < 300; i++)
              {
                'id': 'm$i',
                'at': base.add(Duration(minutes: i)).toIso8601String(),
                'kind': 'browser',
              },
          ],
      ),
    );
    final d = await Store(dir).load();
    expect(d.measurements, hasLength(maxBrowserMeasurements));
    expect(d.measurements.last.id, 'm299');
  });
}
