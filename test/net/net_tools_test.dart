import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/net/net_tools.dart';

void main() {
  test('hasCommand finds sh in PATH', () async {
    expect(await hasCommand('sh'), isTrue);
    expect(await hasCommand('netconfig-absent-${pid}x'), isFalse);
  }, skip: !Platform.isLinux);

  test('hasCommand rejects anything but a plain program name', () async {
    for (final bad in [
      '',
      'a;b',
      'a b',
      'sh;true',
      r'$(id)',
      '`id`',
      '/bin/sh',
      '../sh',
      '.',
      '..',
      'a|b',
      'a&b',
      'é',
      'x' * 65,
    ]) {
      expect(await hasCommand(bad), isFalse, reason: bad);
      expect(isValidCommandName(bad), isFalse, reason: bad);
    }
  });

  test('isValidCommandName accepts usual program names', () {
    for (final ok in ['sh', 'nmap', 'iperf3', 'notify-send', 'g++', 'a.b_c']) {
      expect(isValidCommandName(ok), isTrue, reason: ok);
    }
  });
}
