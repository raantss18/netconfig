import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/version.dart';
import 'package:netconfig/update/updater.dart';

void main() {
  late SimpleKeyPair key;
  late String publicKey;

  Future<String> sign(List<int> body) async =>
      base64.encode((await Ed25519().sign(body, keyPair: key)).bytes);

  List<int> describe({
    required int build,
    String url = 'https://github.com/x/y/releases/download/t/a.AppImage',
    String sha = '00',
    int bytes = 1,
  }) => utf8.encode(
    jsonEncode({
      'format': 1,
      'latest': {
        'build': build,
        'version': '9.9.9',
        'notes': {'fr': 'Nouveautés', 'en': 'News'},
        'apk': {'url': url, 'sha256': sha, 'bytes': bytes},
        'appimage': {'url': url, 'sha256': sha, 'bytes': bytes},
      },
    }),
  );

  setUpAll(() async {
    key = await Ed25519().newKeyPair();
    publicKey = base64.encode((await key.extractPublicKey()).bytes);
  });

  test('version in code matches pubspec and follows the digit rule', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final m = RegExp(r'^version: (\S+)\+(\d+)$', multiLine: true)
        .firstMatch(pubspec)!;
    expect(m[1], appVersion);
    expect(int.parse(m[2]!), buildOf(appVersion));
    expect(buildOf('0.1.9'), 19);
    expect(buildOf('1.0.0'), 100);
    expect(buildOf('0.10.0'), isNull);
    expect(buildOf('1.2'), isNull);
  });

  test('embedded release key is a 32-byte Ed25519 key', () {
    expect(base64.decode(releasePublicKey), hasLength(32));
  });

  test('accepts a signed description, rejects any alteration', () async {
    final body = describe(build: 999);
    final sig = await sign(body);
    final ok = await readSigned(body, sig, publicKey: publicKey);
    expect(ok?.build, 999);
    expect(ok?.appImage?.bytes, 1);

    final altered = describe(build: 1000);
    expect(await readSigned(altered, sig, publicKey: publicKey), isNull);
    expect(await readSigned(body, sig), isNull, reason: 'wrong public key');
    expect(await readSigned(body, 'AAAA', publicKey: publicKey), isNull);
    expect(await readSigned(body, '', publicKey: publicKey), isNull);
    final badFormat = utf8.encode('{"format":2,"latest":{}}');
    expect(
      await readSigned(badFormat, await sign(badFormat), publicKey: publicKey),
      isNull,
    );
  });

  group('against a local release server', () {
    late HttpServer server;
    late Directory tmp;
    late File appImage;
    late Map<String, List<int>> files;
    const oldContent = 'ancienne version';
    final newContent = utf8.encode('#!/bin/sh\necho nouvelle version\n');

    Future<void> publish({
      required int build,
      List<int>? served,
      String? sha,
      String? url,
    }) async {
      final body = describe(
        build: build,
        url: url ?? 'http://127.0.0.1:${server.port}/pkg',
        sha: sha ?? '${crypto.sha256.convert(newContent)}',
        bytes: newContent.length,
      );
      files = {
        '/release.json': body,
        '/release.json.sig': utf8.encode(await sign(body)),
        '/pkg': served ?? newContent,
      };
    }

    UpdateCubit cubit({bool insecure = true}) => UpdateCubit(
      dataDir: tmp,
      cacheDir: tmp,
      url: 'http://127.0.0.1:${server.port}',
      publicKey: publicKey,
      currentBuild: 10,
      appImagePath: appImage.path,
      allowInsecure: insecure,
    );

    setUp(() async {
      // The Flutter test binding answers 400 to every request: use the real
      // HTTP client to reach the local server.
      HttpOverrides.global = null;
      tmp = await Directory.systemTemp.createTemp('netconfig-update');
      appImage = File('${tmp.path}/netconfig.AppImage')
        ..writeAsStringSync(oldContent);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final data = files[req.uri.path];
        if (data == null) {
          req.response.statusCode = 404;
        } else {
          req.response.add(data);
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      await tmp.delete(recursive: true);
    });

    test('finds a newer version, downloads it and replaces the AppImage',
        () async {
      await publish(build: 11);
      final c = cubit();
      await c.check();
      expect(c.state.phase, UpdatePhase.available);
      expect(c.state.published?.version, '9.9.9');
      await c.install();
      expect(c.state.phase, UpdatePhase.restartNeeded, reason: c.state.message);
      expect(appImage.readAsBytesSync(), newContent);
      expect(appImage.statSync().modeString(), startsWith('rwx'));
      expect(File('${appImage.path}.nouveau').existsSync(), isFalse);
      await c.close();
    }, skip: !Platform.isLinux);

    test('same or older version is reported as up to date', () async {
      await publish(build: 10);
      final c = cubit();
      await c.check();
      expect(c.state.phase, UpdatePhase.upToDate);
      await c.close();
    });

    test('a tampered package is refused and the AppImage is untouched',
        () async {
      await publish(build: 11, served: utf8.encode('#!/bin/sh\nrm -rf ~\n'));
      final c = cubit();
      await c.check();
      await c.install();
      expect(c.state.phase, UpdatePhase.failed);
      expect(c.state.message, contains('ne correspond pas'));
      expect(appImage.readAsStringSync(), oldContent);
      expect(File('${appImage.path}.nouveau').existsSync(), isFalse);
      await c.close();
    }, skip: !Platform.isLinux);

    test('a description signed by another key is ignored', () async {
      await publish(build: 11);
      final other = await Ed25519().newKeyPair();
      files['/release.json.sig'] = utf8.encode(
        base64.encode(
          (await Ed25519().sign(files['/release.json']!, keyPair: other)).bytes,
        ),
      );
      final c = cubit();
      await c.check();
      expect(c.state.phase, UpdatePhase.failed);
      expect(c.state.message, contains('signature'));
      expect(c.state.published, isNull);
      await c.close();
    });

    test('outside tests, only https://github.com addresses are fetched',
        () async {
      await publish(build: 11);
      final c = cubit(insecure: false);
      await c.check();
      expect(c.state.phase, UpdatePhase.failed);
      expect(c.state.message, contains('adresse'));
      await c.close();
    });

    test('automatic check is silent when offline and can be turned off',
        () async {
      await publish(build: 11);
      final c = cubit();
      await c.setAuto(value: false);
      await c.start();
      expect(c.state.phase, UpdatePhase.idle);
      await c.setAuto(value: true);
      await server.close(force: true);
      await c.start();
      expect(c.state.phase, UpdatePhase.idle, reason: 'no error when offline');
      await c.close();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    });
  });
}
