import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/store.dart';

NetMessage _msg(int i, {int deliveries = 1}) => NetMessage(
  id: 'm$i',
  createdAt: DateTime(2026).add(Duration(minutes: i)),
  title: 'Message $i',
  target: const MessageTarget(MessageTargetKind.subnet, 'bureau', 'Bureau'),
  deliveries: [
    for (var k = 0; k < deliveries; k++)
      Delivery(
        deviceId: 'd$k',
        deviceLabel: 'Appareil $k',
        channel: MessageChannel.local,
        status: DeliveryStatus.sent,
      ),
  ],
);

void main() {
  late Directory dir;
  File file(String name) => File('${dir.path}/$name');

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('nc_msg');
    file('state.json').writeAsStringSync(
      jsonEncode({
        'devices': [
          {'id': 'pc1', 'ip': '192.168.10.21', 'name': 'Poste'},
        ],
      }),
    );
    file('connectors.json').writeAsStringSync(
      jsonEncode([
        {'id': '9b0e7a21', 'name': 'Passerelle', 'type': 'linuxSsh'},
      ]),
    );
  });
  tearDown(() => dir.delete(recursive: true));

  for (final (name, content) in [
    ('a Map', '{"messages": []}'),
    ('a String', '"texte"'),
    ('a list of numbers', '[1, 2, 3]'),
    ('broken JSON', '[{"id": '),
  ]) {
    test('messages.json being $name → empty journal, rest intact', () async {
      file('messages.json').writeAsStringSync(content);
      final d = await Store(dir).load();
      expect(d.messages, isEmpty);
      expect(d.devices.single.id, 'pc1');
      expect(d.connectors.single.id, '9b0e7a21');
      expect(
        dir.listSync().where((e) => e.path.endsWith('.corrompu')),
        isEmpty,
      );
    });
  }

  test('a bad entry is skipped, the others kept', () async {
    file('messages.json').writeAsStringSync(
      jsonEncode([jsonDecode(jsonEncode(_msg(1))), 7, 'x', null]),
    );
    final d = await Store(dir).load();
    expect(d.messages.single.id, 'm1');
  });

  test(
    'missing or repeated ids get a fresh one, unique ids are kept',
    () async {
      file('messages.json').writeAsStringSync(
        jsonEncode([
          {'title': 'a'},
          {'title': 'b'},
          {'id': 'm7', 'title': 'c'},
          {'id': 'm7', 'title': 'd'},
          {'id': 42, 'title': 'e'},
        ]),
      );
      final d = await Store(dir).load();
      final ids = d.messages.map((m) => m.id).toList();
      expect(d.messages.map((m) => m.title), ['a', 'b', 'c', 'd', 'e']);
      expect(ids.toSet(), hasLength(5));
      expect(ids[2], 'm7');
      for (final i in [0, 1, 3, 4]) {
        expect(
          RegExp(r'^[0-9a-f]{8}$').hasMatch(ids[i]),
          isTrue,
          reason: ids[i],
        );
      }
    },
  );

  test('round trip; state.json does not get the messages', () async {
    final store = Store(dir);
    final d = await store.load();
    d.messages.addAll([_msg(1), _msg(2)]);
    await store.save(d);
    final state = jsonDecode(file('state.json').readAsStringSync()) as Map;
    expect(state.containsKey('messages'), isFalse);
    final back = await Store(dir).load();
    expect(back.messages.map((m) => m.id), ['m1', 'm2']);
    expect(jsonEncode(back.messages), jsonEncode(d.messages));
  });

  test('no messages.json is created while the journal is empty', () async {
    final store = Store(dir);
    await store.save(await store.load());
    expect(file('messages.json').existsSync(), isFalse);
  });

  test('messages.json is rewritten only when it changes', () async {
    final store = Store(dir);
    final d = await store.load();
    d.messages.add(_msg(1));
    await store.save(d);
    final f = file('messages.json');
    final stamp = DateTime(2020);
    f.setLastModifiedSync(stamp);
    await store.save(d);
    expect(f.lastModifiedSync(), stamp);
    d.messages.add(_msg(2));
    await store.save(d);
    expect(f.lastModifiedSync(), isNot(stamp));
  });

  test('caps: 200 messages, 5000 deliveries, oldest first', () async {
    file('messages.json')
        .writeAsStringSync(jsonEncode([for (var i = 0; i < 250; i++) _msg(i)]));
    final d = await Store(dir).load();
    expect(d.messages, hasLength(200));
    expect(d.messages.first.id, 'm50');

    final store = Store(dir);
    final e = await store.load();
    e.messages
      ..clear()
      ..addAll([for (var i = 0; i < 8; i++) _msg(i, deliveries: 1000)]);
    await store.save(e);
    final back = await Store(dir).load();
    expect(back.messages.map((m) => m.id), ['m3', 'm4', 'm5', 'm6', 'm7']);
    expect(back.messages.fold<int>(0, (n, m) => n + m.deliveries.length), 5000);
  });

  test('messages.json is owner-only', () async {
    final store = Store(dir);
    final d = await store.load();
    d.messages.add(_msg(1));
    await store.save(d);
    expect(file('messages.json').statSync().modeString(), 'rw-------');
  }, skip: !Platform.isLinux);

  test('a corrupted state.json keeps the journal', () async {
    file('messages.json').writeAsStringSync(jsonEncode([_msg(1)]));
    file('state.json').writeAsStringSync('{pas du json');
    final d = await Store(dir).load();
    expect(d.messages.single.id, 'm1');
    expect(d.devices, isEmpty);
    expect(d.connectors.single.type, ConnectorType.linuxSsh);
  });
}
