import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/drivers.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/net/notify.dart';

void main() {
  late NetCubit cubit;
  late List<String> calls;
  late Future<SendResult> Function(Connector c, NetMessage m) sender;

  const subnet = MessageTarget(MessageTargetKind.subnet, 'lan', 'LAN');

  setUp(() {
    calls = [];
    sender = (c, m) async => const SendResult(DeliveryStatus.sent, 'ok');
    var processes = 0;
    cubit = NetCubit(
      null,
      localNotify: false,
      notifier: LocalNotifier(
        has: (_) async => true,
        run: (_, _) async => throw StateError('process ${++processes}'),
      ),
      sshSender: (c, m) {
        calls.add(c.id);
        return sender(c, m);
      },
    );
    cubit.state.data
      ..subnets = [Subnet(id: 'lan', name: 'LAN', cidr: '10.0.0.0/24')]
      ..devices = [
        Device(id: 'a', ip: '10.0.0.1', name: 'Alpha'),
        Device(id: 'b', ip: '10.0.0.2', name: 'Bravo'),
        Device(id: 'c', ip: '10.0.0.3', name: 'Charlie'),
        Device(id: 'a2', ip: '10.0.0.1', name: 'Alpha bis'),
      ]
      ..connectors = [
        Connector(
          id: 'c1',
          name: 'A',
          type: ConnectorType.linuxSsh,
          host: '10.0.0.1',
        ),
        Connector(
          id: 'c2',
          name: 'B',
          type: ConnectorType.linuxSsh,
          host: '10.0.0.2',
        ),
      ];
  });
  tearDown(() => cubit.close());

  Map<String, DeliveryStatus> statuses(NetMessage m) => {
    for (final d in m.deliveries) d.deviceId: d.status,
  };

  test('planDelivery has no side effect and marks the same host', () {
    final plan = cubit.planDelivery(subnet);
    expect(plan.map((p) => p.device.id), ['a', 'b', 'c', 'a2']);
    expect(plan[0].choice.channel, MessageChannel.sshDesktop);
    expect(plan[2].choice.channel, MessageChannel.none);
    expect(plan[3].sameHostAs, 'Alpha');
    expect(plan[3].reachable, isFalse);
    expect(calls, isEmpty);
    expect(cubit.state.data.messages, isEmpty);
  });

  test('mixed statuses with fake senders', () async {
    sender = (c, m) async {
      if (c.id == 'c2') throw DriverException('Identifiants SSH refusés.');
      return const SendResult(DeliveryStatus.sent, 'Affiché');
    };
    final m = (await cubit.sendMessage(target: subnet, title: '  Coupure '))!;
    expect(m.title, 'Coupure');
    expect(statuses(m), {
      'a': DeliveryStatus.sent,
      'b': DeliveryStatus.failed,
      'c': DeliveryStatus.skipped,
      'a2': DeliveryStatus.skipped,
    });
    expect(m.deliveries[1].detail, 'Identifiants SSH refusés.');
    expect(m.deliveries[3].detail, contains('Même hôte que Alpha'));
    expect(cubit.state.data.messages.single, same(m));
    expect(cubit.state.busy, isNull);
    expect(cubit.state.alert, contains('1 envoyé(s)'));
  });

  test('two devices on the same host → one call', () async {
    await cubit.sendMessage(target: subnet, title: 'T');
    expect(calls, ['c1', 'c2']);
  });

  test('cancel: the remaining deliveries are skipped', () async {
    sender = (c, m) async {
      cubit.cancelMessage();
      return const SendResult(DeliveryStatus.sent, 'ok');
    };
    final m = (await cubit.sendMessage(target: subnet, title: 'T'))!;
    expect(calls, ['c1']);
    expect(m.deliveries[1].status, DeliveryStatus.skipped);
    expect(m.deliveries[1].detail, 'Annulé');
    expect(m.deliveries[2].detail, 'Annulé');
  });

  test('empty title → ArgumentError, nothing sent', () async {
    await expectLater(
      cubit.sendMessage(target: subnet, title: ' ​ '),
      throwsArgumentError,
    );
    await expectLater(
      cubit.sendMessage(target: subnet, title: 'T', body: 'x' * 501),
      throwsArgumentError,
    );
    expect(calls, isEmpty);
    expect(cubit.state.data.messages, isEmpty);
  });

  test('refused while busy', () async {
    final first = cubit.sendMessage(target: subnet, title: 'Un');
    expect(cubit.state.busy, isNotNull);
    expect(await cubit.sendMessage(target: subnet, title: 'Deux'), isNull);
    await first;
    expect(cubit.state.data.messages, hasLength(1));
  });

  test('busy always cleared even if the fake sender throws', () async {
    sender = (c, m) async => throw StateError('panne');
    final m = (await cubit.sendMessage(target: subnet, title: 'T'))!;
    expect(cubit.state.busy, isNull);
    expect(m.deliveries.first.status, DeliveryStatus.failed);
    expect(m.deliveries.first.detail, contains('panne'));
  });

  test('demo → simulated, no call', () async {
    final demo = NetCubit(
      null,
      localNotify: true,
      sshSender: (c, m) async {
        calls.add(c.id);
        return const SendResult(DeliveryStatus.sent, '');
      },
    )..enterDemo();
    addTearDown(demo.close);
    final before = demo.state.data.messages.length;
    final m = (await demo.sendMessage(
      target: const MessageTarget(MessageTargetKind.subnet, 'bureau', 'B'),
      title: 'Démo',
    ))!;
    expect(calls, isEmpty);
    expect(
      m.deliveries.firstWhere((d) => d.deviceId == 'pc1').status,
      DeliveryStatus.simulated,
    );
    expect(
      m.deliveries.firstWhere((d) => d.deviceId == 'gw').status,
      DeliveryStatus.skipped,
    );
    expect(demo.state.data.messages, hasLength(before + 1));
    expect(demo.state.busy, isNull);
  });

  test('without localNotify, this machine is never proposed', () {
    final demo = NetCubit(null, localNotify: false)..enterDemo();
    addTearDown(demo.close);
    final plan = demo.planDelivery(
      const MessageTarget(MessageTargetKind.subnet, 'bureau', 'B'),
    );
    expect(plan.any((p) => p.choice.channel == MessageChannel.local), isFalse);
  });

  test('deleteMessage and clearMessages', () async {
    await cubit.sendMessage(target: subnet, title: 'Un');
    await cubit.sendMessage(target: subnet, title: 'Deux');
    final first = cubit.state.data.messages.first;
    await cubit.deleteMessage(first.id);
    expect(cubit.state.data.messages.single.title, 'Deux');
    await cubit.clearMessages();
    expect(cubit.state.data.messages, isEmpty);
  });
}
