import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/net/net_tools.dart';

void main() {
  test('hasCommand finds sh in PATH', () async {
    expect(await hasCommand('sh'), isTrue);
    expect(await hasCommand('netconfig-absent-${pid}x'), isFalse);
  }, skip: !Platform.isLinux);

  test('hasCommand needs an executable regular file', () async {
    final dir = Directory.systemTemp.createTempSync('netconfig_path_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/outil')..writeAsStringSync('#!/bin/sh\n');
    Directory('${dir.path}/dossier').createSync();
    await Process.run('chmod', ['644', f.path]);
    expect(await hasCommand('outil', path: dir.path), isFalse);
    expect(await hasCommand('dossier', path: dir.path), isFalse);
    await Process.run('chmod', ['755', f.path]);
    expect(await hasCommand('outil', path: dir.path), isTrue);
    await Process.run('chmod', ['744', f.path]);
    expect(await hasCommand('outil', path: '::${dir.path}'), isTrue);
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
