import 'dart:async';
import 'dart:io';

import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/text.dart';
import 'package:netconfig/net/net_tools.dart';

typedef ProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> args,
);

/// Desktop notification on this machine (Linux), through `notify-send`.
/// The title and body are separate arguments placed after `--`: no shell,
/// and nothing typed can be read as an option.
class LocalNotifier {
  LocalNotifier({ProcessRunner? run, Future<bool> Function(String)? has})
    : _run = run ?? Process.run,
      _has = has ?? hasCommand;

  final ProcessRunner _run;
  final Future<bool> Function(String) _has;

  /// Arguments of notify-send for [m]; the body is escaped, the title not.
  static List<String> argsFor(NetMessage m) => [
    '-a',
    'netconfig',
    '-u',
    m.urgency.arg,
    '--',
    m.title,
    MessageText.escapeMarkup(m.body),
  ];

  Future<SendResult> send(NetMessage m) async {
    if (!await _has('notify-send')) {
      return const SendResult(
        DeliveryStatus.failed,
        'notify-send est introuvable : installez libnotify '
        '(paquet libnotify-bin ou libnotify).',
      );
    }
    try {
      final r = await _run(
        'notify-send',
        argsFor(m),
      ).timeout(const Duration(seconds: 15));
      if (r.exitCode != 0) {
        final err = cleanBanner('${r.stderr}');
        return SendResult(
          DeliveryStatus.failed,
          'notify-send a échoué (code ${r.exitCode})'
          '${err.isEmpty ? '' : ' : $err'}',
        );
      }
      return const SendResult(
        DeliveryStatus.sent,
        'Notification affichée sur cette machine.',
      );
    } on TimeoutException {
      return const SendResult(
        DeliveryStatus.failed,
        'notify-send ne répond pas.',
      );
    } on Object catch (e) {
      return SendResult(
        DeliveryStatus.failed,
        'notify-send n’a pas pu être lancé : ${cleanBanner('$e')}',
      );
    }
  }
}
