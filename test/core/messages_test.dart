import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/demo.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/models.dart';

NetMessage _msg({String title = 'Titre', String body = ''}) => NetMessage(
  id: 'm0000001',
  createdAt: DateTime(2026, 12, 21, 10),
  title: title,
  body: body,
  target: const MessageTarget(MessageTargetKind.device, 'pc1', 'PC'),
);

void main() {
  group('MessageText.clean', () {
    test('removes controls and invisible characters', () {
      expect(MessageText.cleanTitle('a\u0000b\u0007c\u007F'), 'abc');
      expect(MessageText.cleanTitle('a\u0085b\u009Fc'), 'abc');
      expect(MessageText.cleanTitle('co\u00ADde'), 'code');
      expect(MessageText.cleanTitle('a\u061Cb'), 'ab');
      expect(MessageText.cleanTitle('a\u200Bb\u200Fc'), 'abc');
      expect(MessageText.cleanTitle('a\u202Eb\u202Ac'), 'abc');
      expect(MessageText.cleanTitle('a\u2066b\u2069c\u2060'), 'abc');
      expect(MessageText.cleanTitle('\uFEFFabc'), 'abc');
    });

    test('a title is one line, a body keeps its lines', () {
      expect(MessageText.cleanTitle('un\ndeux\r\ntrois'), 'un deux trois');
      expect(MessageText.cleanTitle('un\u2028deux'), 'un deux');
      expect(MessageText.cleanBody('un\r\ndeux\u2029trois'), 'un\ndeux\ntrois');
      expect(MessageText.cleanBody('  a   b  '), 'a b');
    });

    test('U+2028 counts as a line', () {
      final body = MessageText.cleanBody(List.filled(9, 'l').join('\u2028'));
      expect(body.split('\n'), hasLength(9));
      expect(MessageText.validateBody(body), isNotNull);
    });
  });

  group('MessageText.validate', () {
    test('title of 1 to 60 code points (emoji count once)', () {
      expect(MessageText.validateTitle(''), isNotNull);
      expect(MessageText.validateTitle('a'), isNull);
      expect(MessageText.validateTitle('😀' * 60), isNull);
      expect(MessageText.validateTitle('😀' * 61), isNotNull);
    });

    test('body of at most 500 characters and 8 lines, may be empty', () {
      expect(MessageText.validateBody(''), isNull);
      expect(MessageText.validateBody('a' * 500), isNull);
      expect(MessageText.validateBody('a' * 501), isNotNull);
      expect(MessageText.validateBody(List.filled(8, 'l').join('\n')), isNull);
      expect(
        MessageText.validateBody(List.filled(9, 'l').join('\n')),
        isNotNull,
      );
      expect(MessageText.validate('Titre', ''), isNull);
      expect(MessageText.validate('', 'x'), isNotNull);
    });
  });

  test('escapeMarkup escapes & < > only', () {
    expect(MessageText.escapeMarkup('<b>&"x\''), '&lt;b&gt;&amp;"x\'');
  });

  test('the title is never escaped', () {
    final script = NotifyScript.build(_msg(title: '<b>&', body: '<i>'));
    expect(script, contains(base64Encode(utf8.encode('<b>&'))));
    expect(script, contains(base64Encode(utf8.encode('&lt;i&gt;'))));
  });

  group('JSON', () {
    test('round trip', () {
      final m = _msg(title: 'Coupure', body: 'ligne 1\nligne 2')
        ..deliveries.add(
          Delivery(
            deviceId: 'pc1',
            deviceLabel: 'PC',
            channel: MessageChannel.sshDesktop,
            status: DeliveryStatus.skipped,
            detail: 'x' * 300,
          ),
        );
      expect(m.deliveries.single.detail.length, Delivery.maxDetail);
      final back = NetMessage.tryFromJson(jsonDecode(jsonEncode(m)))!;
      expect(jsonEncode(back), jsonEncode(m));
      expect(back.createdAt, m.createdAt);
      expect(back.target.kind, MessageTargetKind.device);
    });

    test('unknown enums and unreadable date fall back', () {
      final back = NetMessage.tryFromJson({
        'id': 'x',
        'at': 'hier',
        'title': 'T',
        'urgency': 'extrême',
        'target': {'kind': 'planète', 'id': 'p'},
        'deliveries': [
          {'channel': 'pigeon', 'status': 'perdu'},
          42,
          'texte',
        ],
      })!;
      expect(back.createdAt, DateTime.fromMillisecondsSinceEpoch(0));
      expect(back.urgency, MessageUrgency.normal);
      expect(back.target.kind, MessageTargetKind.unknown);
      expect(back.target.kind.label, 'Cible inconnue');
      expect(back.deliveries.single.channel, MessageChannel.none);
      expect(back.deliveries.single.status, DeliveryStatus.failed);
      expect(NetMessage.tryFromJson('pas un objet'), isNull);
      expect(NetMessage.tryFromJson({'title': 3})!.title, '');
    });
  });

  group('capMessages', () {
    NetMessage withDeliveries(int i, int n) => NetMessage(
      id: '$i',
      createdAt: DateTime(2026),
      title: 'm$i',
      target: const MessageTarget(MessageTargetKind.device, 'a', 'a'),
      deliveries: [
        for (var k = 0; k < n; k++)
          Delivery(
            deviceId: 'd$k',
            deviceLabel: 'd',
            channel: MessageChannel.none,
            status: DeliveryStatus.skipped,
          ),
      ],
    );

    test('keeps the 200 newest messages', () {
      final list = [for (var i = 0; i < 230; i++) withDeliveries(i, 1)];
      capMessages(list);
      expect(list, hasLength(maxMessages));
      expect(list.first.id, '30');
      expect(list.last.id, '229');
    });

    test('keeps at most 5000 deliveries, oldest removed first', () {
      final list = [for (var i = 0; i < 6; i++) withDeliveries(i, 1000)];
      capMessages(list);
      expect(list.map((m) => m.id), ['1', '2', '3', '4', '5']);
      final big = [withDeliveries(0, 6000)];
      capMessages(big);
      expect(big.single.deliveries, hasLength(maxDeliveries));
    });
  });

  group('resolveRecipients', () {
    final data = demoData();
    List<String> ids(MessageTarget t) => [
      for (final d in resolveRecipients(t, data)) d.id,
    ];

    test('subnet bureau', () {
      expect(
        ids(const MessageTarget(MessageTargetKind.subnet, 'bureau', 'Bureau')),
        ['gw', 'sw', 'pc1', 'srv', 'imp'],
      );
    });

    test('group a1000002', () {
      expect(
        ids(const MessageTarget(MessageTargetKind.group, 'a1000002', 'C'))
            .toSet(),
        {'pc1', 'srv', 'imp'},
      );
    });

    test('a device, without duplicates', () {
      expect(ids(const MessageTarget(MessageTargetKind.device, 'tv', 'TV')), [
        'tv',
      ]);
    });

    test('unknown id or kind → empty', () {
      for (final k in MessageTargetKind.values) {
        expect(ids(MessageTarget(k, 'inconnu', '?')), isEmpty);
      }
      expect(
        ids(const MessageTarget(MessageTargetKind.unknown, 'pc1', '?')),
        isEmpty,
      );
    });
  });

  group('channelFor', () {
    final d = Device(id: 'pc', ip: '192.168.1.5', connectorId: 'c1');
    Connector conn(ConnectorType type, String host) =>
        Connector(id: 'c1', name: 'c', type: type, host: host);

    test('local address: local only when localNotify', () {
      expect(
        channelFor(d, [], {'192.168.1.5'}, localNotify: true).channel,
        MessageChannel.local,
      );
      final off = channelFor(d, [], {'192.168.1.5'}, localNotify: false);
      expect(off.channel, MessageChannel.none);
      expect(off.reason, isNotEmpty);
    });

    test('linuxSsh with host == ip → sshDesktop', () {
      final c = conn(ConnectorType.linuxSsh, '192.168.1.5');
      final r = channelFor(d, [c], {}, localNotify: true);
      expect(r.channel, MessageChannel.sshDesktop);
      expect(r.connector, same(c));
      expect(r.accessKey, 'c1');
    });

    test('an invalid connector host is never used', () {
      final c = conn(ConnectorType.linuxSsh, '-oProxyCommand=x');
      final hostile = Device(id: 'h', ip: '-oProxyCommand=x');
      expect(
        channelFor(hostile, [c], {}, localNotify: true).channel,
        MessageChannel.none,
      );
    });

    test('other connector types and connectorId alone → none', () {
      expect(
        channelFor(
          d,
          [conn(ConnectorType.mikrotik, '192.168.1.5')],
          {},
          localNotify: true,
        ).channel,
        MessageChannel.none,
      );
      expect(
        channelFor(
          d,
          [conn(ConnectorType.linuxSsh, '192.168.1.99')],
          {},
          localNotify: true,
        ).channel,
        MessageChannel.none,
      );
    });
  });
}
