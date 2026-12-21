import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/net/notify.dart';

NetMessage _msg(
  String title,
  String body, {
  MessageUrgency urgency = MessageUrgency.normal,
}) => NetMessage(
  id: 'm0000001',
  createdAt: DateTime(2026),
  title: title,
  body: body,
  urgency: urgency,
  target: const MessageTarget(MessageTargetKind.device, 'pc1', 'PC'),
);

const _hostile = [
  "'; rm -rf / #",
  r'$(touch X)',
  '`id`',
  '-u critical',
  '\n; reboot',
  '"; touch X; "',
  r'\$HOME',
];

final _long = List.generate(500, (i) => r"$'`;|&<>"[i % 8]).join();

/// The script with its four variable parts put back to placeholders.
String _skeleton(String script) => script
    .replaceFirst(
      RegExp(r"^T=\$\(printf '%s' '[^']*'", multiLine: true),
      r"T=$(printf '%s' '@TITLE@'",
    )
    .replaceFirst(
      RegExp(r"^B=\$\(printf '%s' '[^']*'", multiLine: true),
      r"B=$(printf '%s' '@BODY@'",
    )
    .replaceFirst(RegExp("^U='[^']*'", multiLine: true), "U='@URGENCY@'")
    .replaceFirst(RegExp("^R='[^']*'", multiLine: true), "R='@RUNROOT@'");

String? _which(String name) {
  for (final dir in ['/usr/bin', '/bin', '/usr/local/bin']) {
    if (File('$dir/$name').existsSync()) return '$dir/$name';
  }
  return null;
}

void main() {
  group('NotifyScript.build', () {
    for (final text in [..._hostile, _long]) {
      test('hostile text stays out of the script: ${jsonEncode(text)}', () {
        for (final u in MessageUrgency.values) {
          final script = NotifyScript.build(_msg(text, text, urgency: u));
          if (text.trim().length > 2) expect(script, isNot(contains(text)));
          final lits = RegExp(
            r"^[TB]=\$\(printf '%s' '([^']*)'",
            multiLine: true,
          ).allMatches(script).map((m) => m[1]!).toList();
          expect(lits, hasLength(2));
          for (final l in lits) {
            expect(NotifyScript.base64Re.hasMatch(l), isTrue);
          }
          expect(utf8.decode(base64Decode(lits[0])), text);
          expect(
            utf8.decode(base64Decode(lits[1])),
            MessageText.escapeMarkup(text),
          );
          expect(_skeleton(script), NotifyScript.template);
        }
      });
    }

    test('the urgency comes from the enum', () {
      final s = NotifyScript.build(
        _msg('a', 'b', urgency: MessageUrgency.critical),
      );
      expect(s, contains("U='critical'"));
    });

    test('the script reads no environment variable', () {
      final vars = RegExp(r'\$\{?([A-Za-z_][A-Za-z0-9_]*)')
          .allMatches(NotifyScript.template)
          .map((m) => m[1])
          .toSet();
      expect(vars, {
        'T',
        'B',
        'U',
        'R',
        'bus',
        'uid',
        'me',
        'n',
        'f',
        'o',
        'name',
      });
    });

    test('an invalid runRoot is refused', () {
      for (final r in [
        '',
        'run/user',
        "/run/user'; reboot; '",
        r'/run/$(id)',
        '/run/user /tmp',
        '/run/../etc',
      ]) {
        expect(
          () => NotifyScript.build(_msg('a', 'b'), runRoot: r),
          throwsStateError,
          reason: r,
        );
      }
      expect(
        NotifyScript.build(_msg('a', 'b'), runRoot: '/tmp/x-1/run'),
        contains("R='/tmp/x-1/run'"),
      );
    });
  });

  group('NotifyScript.parse', () {
    test('shown in n sessions → sent', () {
      final r = NotifyScript.parse(0, 'NC_SHOWN=2\n');
      expect(r.status, DeliveryStatus.sent);
      expect(r.detail, contains('2'));
    });

    test('no session → skipped', () {
      final r = NotifyScript.parse(0, 'NC_SHOWN=0\n');
      expect(r.status, DeliveryStatus.skipped);
      expect(r.detail, contains('session graphique'));
    });

    test('notify-send failed in every session → failed', () {
      final r = NotifyScript.parse(0, 'NC_FAILED=1\nNC_SHOWN=0\n');
      expect(r.status, DeliveryStatus.failed);
      expect(r.detail, contains('notify-send a échoué'));
    });

    test("only other users' sessions, not root → failed, says root", () {
      final r = NotifyScript.parse(0, 'NC_OTHER_USER=2\nNC_SHOWN=0\n');
      expect(r.status, DeliveryStatus.failed);
      expect(r.detail, contains('autres utilisateurs'));
      expect(r.detail, contains('root'));
    });

    test('shown somewhere, other sessions missed → sent, with a note', () {
      final r = NotifyScript.parse(
        0,
        'NC_FAILED=1\nNC_OTHER_USER=1\nNC_SHOWN=1\n',
      );
      expect(r.status, DeliveryStatus.sent);
      expect(r.detail, contains('notify-send a échoué'));
      expect(r.detail, contains('autres utilisateurs'));
    });

    test('no notify-send → skipped', () {
      final r = NotifyScript.parse(0, 'NC_NO_NOTIFY_SEND\n');
      expect(r.status, DeliveryStatus.skipped);
      expect(r.detail, contains('environnement de bureau'));
    });

    test('no runuser or non-zero exit → failed', () {
      expect(
        NotifyScript.parse(3, 'NC_NO_RUNUSER\n').status,
        DeliveryStatus.failed,
      );
      expect(
        NotifyScript.parse(0, 'NC_NO_RUNUSER\n').status,
        DeliveryStatus.failed,
      );
      expect(
        NotifyScript.parse(1, 'NC_SHOWN=1\n').status,
        DeliveryStatus.failed,
      );
      expect(NotifyScript.parse(0, 'bonjour').status, DeliveryStatus.failed);
    });
  });

  group('hermetic run', () {
    late Directory tmp;
    late Directory bin;
    ServerSocket? bus;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('nc');
      bin = Directory('${tmp.path}/bin')..createSync();
      for (final tool in ['base64', 'touch']) {
        final real = _which(tool);
        if (real != null) Link('${bin.path}/$tool').createSync(real);
      }
      File('${bin.path}/id').writeAsStringSync('#!/bin/sh\necho 1000\n');
      File('${bin.path}/notify-send').writeAsStringSync(
        '#!/bin/sh\n'
        "printf '%s\\0' \"\$@\" > '${tmp.path}/argv'\n"
        "printf '%s' \"\$DBUS_SESSION_BUS_ADDRESS\" > '${tmp.path}/dbus'\n",
      );
      await Process.run('chmod', [
        '755',
        '${bin.path}/id',
        '${bin.path}/notify-send',
      ]);
      Directory('${tmp.path}/run/1000').createSync(recursive: true);
      bus = await ServerSocket.bind(
        InternetAddress(
          '${tmp.path}/run/1000/bus',
          type: InternetAddressType.unix,
        ),
        0,
      );
    });

    tearDown(() async {
      await bus?.close();
      await tmp.delete(recursive: true);
    });

    Future<String> run(NetMessage m) async {
      final p = await Process.start(
        '/bin/sh',
        ['-s'],
        environment: {'PATH': bin.path},
        includeParentEnvironment: false,
        workingDirectory: tmp.path,
      );
      p.stdin.add(
        utf8.encode(NotifyScript.build(m, runRoot: '${tmp.path}/run')),
      );
      await p.stdin.close();
      final out = await p.stdout.transform(utf8.decoder).join();
      await p.stderr.drain<void>();
      expect(await p.exitCode, 0);
      return out;
    }

    for (final text in [..._hostile, _long]) {
      test('exact argv, nothing executed: ${jsonEncode(text)}', () async {
        final out = await run(_msg(text, text));
        expect(NotifyScript.parse(0, out).status, DeliveryStatus.sent);
        expect(out.trim(), 'NC_SHOWN=1');
        final argv = File('${tmp.path}/argv').readAsStringSync().split('\x00')
          ..removeLast();
        expect(argv, [
          '-a',
          'netconfig',
          '-u',
          'normal',
          '--',
          text,
          MessageText.escapeMarkup(text),
        ]);
        expect(
          File('${tmp.path}/dbus').readAsStringSync(),
          'unix:path=${tmp.path}/run/1000/bus',
        );
        expect(File('${tmp.path}/X').existsSync(), isFalse);
        expect(
          tmp.listSync().map(
            (e) => e.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
          ),
          unorderedEquals(['bin', 'run', 'argv', 'dbus']),
        );
      });
    }

    test("another user's session while not root → NC_OTHER_USER", () async {
      File('${bin.path}/id').writeAsStringSync('#!/bin/sh\necho 1001\n');
      final out = await run(_msg('a', 'b'));
      expect(out.trim().split('\n'), ['NC_OTHER_USER=1', 'NC_SHOWN=0']);
      expect(File('${tmp.path}/argv').existsSync(), isFalse);
      final r = NotifyScript.parse(0, out);
      expect(r.status, DeliveryStatus.failed);
      expect(r.detail, contains('root'));
    });

    test('notify-send fails → NC_FAILED', () async {
      File('${bin.path}/notify-send').writeAsStringSync('#!/bin/sh\nexit 1\n');
      final out = await run(_msg('a', 'b'));
      expect(out.trim().split('\n'), ['NC_FAILED=1', 'NC_SHOWN=0']);
      final r = NotifyScript.parse(0, out);
      expect(r.status, DeliveryStatus.failed);
      expect(r.detail, contains('notify-send a échoué'));
    });

    test('without notify-send → NC_NO_NOTIFY_SEND', () async {
      File('${bin.path}/notify-send').deleteSync();
      final out = await run(_msg('a', 'b'));
      expect(out.trim(), 'NC_NO_NOTIFY_SEND');
    });
  }, skip: !Platform.isLinux || _which('base64') == null);

  group('LocalNotifier', () {
    test('exact argv, title after --, body escaped', () async {
      String? exe;
      List<String>? args;
      final n = LocalNotifier(
        has: (_) async => true,
        run: (e, a) async {
          exe = e;
          args = a;
          return ProcessResult(1, 0, '', '');
        },
      );
      final r = await n.send(
        _msg('-titre', '<b>gras</b> & co', urgency: MessageUrgency.low),
      );
      expect(r.status, DeliveryStatus.sent);
      expect(exe, 'notify-send');
      expect(args, [
        '-a',
        'netconfig',
        '-u',
        'low',
        '--',
        '-titre',
        '&lt;b&gt;gras&lt;/b&gt; &amp; co',
      ]);
    });

    test('non-zero exit → failed', () async {
      final n = LocalNotifier(
        has: (_) async => true,
        run: (_, _) async => ProcessResult(1, 2, '', 'pas de bus'),
      );
      final r = await n.send(_msg('a', 'b'));
      expect(r.status, DeliveryStatus.failed);
      expect(r.detail, contains('code 2'));
    });

    test('notify-send missing → failed with a French message', () async {
      var ran = false;
      final n = LocalNotifier(
        has: (_) async => false,
        run: (_, _) async {
          ran = true;
          return ProcessResult(1, 0, '', '');
        },
      );
      final r = await n.send(_msg('a', 'b'));
      expect(r.status, DeliveryStatus.failed);
      expect(r.detail, contains('introuvable'));
      expect(ran, isFalse);
    });
  });
}
