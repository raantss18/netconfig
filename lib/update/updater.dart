/// In-app updates, the same scheme as the sibling projects:
///   1. `release.json` is signed (Ed25519); the public key is in the app;
///   2. the downloaded file must have the SHA-256 written in that signed
///      file, so nothing unsigned is ever installed or executed;
///   3. on Android the system installer also requires the app's signing key.
///
/// The format never changes: every version must be able to read the latest.
/// `{"format":1,"latest":{"build","version","notes":{"fr","en"},
///   "apk":{"url","sha256","bytes"},"appimage":{"url","sha256","bytes"}}}`
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc/bloc.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:netconfig/core/version.dart';

/// Ed25519 public key of netconfig releases. The private key stays in
/// `release-keys/`, outside Git.
const String releasePublicKey = '64LxQ3+KpTyKYBlj34lzyCzExpITUTi/Cp0H+0L/XJk=';

const String releaseUrl = String.fromEnvironment(
  'UPDATE_URL',
  defaultValue:
      'https://github.com/raantss18/netconfig/releases/latest/download',
);

const int _descriptionMax = 64 * 1024;
const int _packageMax = 400 * 1024 * 1024;

class Package {
  Package(Map<String, dynamic> j)
    : url = Uri.parse(j['url'] as String),
      sha256 = (j['sha256'] as String).toLowerCase(),
      bytes = j['bytes'] as int;
  final Uri url;
  final String sha256;
  final int bytes;
}

class Published {
  Published(Map<String, dynamic> j)
    : build = j['build'] as int,
      version = j['version'] as String,
      notes = Map<String, String>.from(j['notes'] as Map),
      apk = j['apk'] == null
          ? null
          : Package(Map<String, dynamic>.from(j['apk'] as Map)),
      appImage = j['appimage'] == null
          ? null
          : Package(Map<String, dynamic>.from(j['appimage'] as Map));

  final int build;
  final String version;
  final Map<String, String> notes;
  final Package? apk;
  final Package? appImage;
}

/// The announced release, or null when the signature or the content is wrong.
Future<Published?> readSigned(
  List<int> body,
  String signatureBase64, {
  String publicKey = releasePublicKey,
}) async {
  try {
    final valid = await Ed25519().verify(
      body,
      signature: Signature(
        base64.decode(signatureBase64.trim()),
        publicKey: SimplePublicKey(
          base64.decode(publicKey),
          type: KeyPairType.ed25519,
        ),
      ),
    );
    if (!valid) return null;
    final json = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
    if (json['format'] != 1) return null;
    return Published(Map<String, dynamic>.from(json['latest'] as Map));
  } on Object {
    return null;
  }
}

enum UpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  downloading,

  /// Android: the system installer was opened.
  installing,

  /// Linux: the AppImage was replaced; a restart runs the new version.
  restartNeeded,
  failed,
}

class UpdateState {
  const UpdateState({
    this.phase = UpdatePhase.idle,
    this.published,
    this.progress = 0,
    this.message,
    this.auto = true,
  });

  final UpdatePhase phase;
  final Published? published;
  final double progress;
  final String? message;

  /// Whether netconfig looks for a new version by itself at startup.
  final bool auto;

  UpdateState copy({
    UpdatePhase? phase,
    Published? published,
    double? progress,
    String? message,
    bool? auto,
  }) => UpdateState(
    phase: phase ?? this.phase,
    published: published ?? this.published,
    progress: progress ?? this.progress,
    message: message,
    auto: auto ?? this.auto,
  );
}

class UpdateCubit extends Cubit<UpdateState> {
  UpdateCubit({
    required this.dataDir,
    required this.cacheDir,
    this.url = releaseUrl,
    this.publicKey = releasePublicKey,
    this.currentBuild,
    this.appImagePath,
    this.allowInsecure = false,
  }) : super(const UpdateState());

  /// Where the preference and the time of the last check are kept.
  final Directory? dataDir;
  final Directory? cacheDir;
  final String url;
  final String publicKey;

  /// Overridable for tests; defaults to the build of [appVersion].
  final int? currentBuild;

  /// Path of the running AppImage; defaults to the `APPIMAGE` variable.
  final String? appImagePath;

  /// Tests serve files over plain HTTP on localhost.
  final bool allowInsecure;

  static const _channel = MethodChannel('netconfig/systeme');

  int get _build => currentBuild ?? buildOf(appVersion) ?? 0;
  String? get _appImage => appImagePath ?? Platform.environment['APPIMAGE'];
  File? get _prefs =>
      dataDir == null ? null : File('${dataDir!.path}/update.json');

  /// True when this install can replace itself (APK, or a writable AppImage).
  bool get canSelfUpdate {
    if (Platform.isAndroid) return true;
    final path = _appImage;
    if (!Platform.isLinux || path == null) return false;
    try {
      final dir = File(path).parent;
      return File(path).existsSync() &&
          (dir.statSync().mode & 0x92) != 0; // some write bit on the folder
    } on Object {
      return false;
    }
  }

  /// Loads the preference and, when allowed, checks at most once a day.
  Future<void> start() async {
    var auto = true;
    DateTime? last;
    try {
      final f = _prefs;
      if (f != null && f.existsSync()) {
        final j = jsonDecode(await f.readAsString()) as Map;
        auto = j['auto'] as bool? ?? true;
        last = DateTime.tryParse(j['last'] as String? ?? '');
      }
    } on Object {
      // Unreadable preference: keep the defaults.
    }
    if (isClosed) return;
    emit(state.copy(auto: auto));
    final due =
        last == null || DateTime.now().difference(last).inHours.abs() >= 24;
    if (auto && due) await check(silent: true);
  }

  Future<void> setAuto({required bool value}) async {
    emit(state.copy(auto: value));
    await _savePrefs();
  }

  Future<void> _savePrefs({bool checked = false}) async {
    final f = _prefs;
    if (f == null) return;
    try {
      String? last;
      if (!checked && f.existsSync()) {
        last = (jsonDecode(await f.readAsString()) as Map)['last'] as String?;
      }
      await f.parent.create(recursive: true);
      await f.writeAsString(
        jsonEncode({
          'auto': state.auto,
          'last': checked ? DateTime.now().toIso8601String() : last,
        }),
      );
    } on Object {
      // Not being able to remember the check is harmless.
    }
  }

  void _checkUrl(Uri u) {
    if (allowInsecure) return;
    if (!u.isScheme('https') || u.host != 'github.com') {
      throw const FormatException('adresse de téléchargement inattendue');
    }
  }

  Future<List<int>> _read(HttpClient client, String address) async {
    final uri = Uri.parse(address);
    _checkUrl(uri);
    final req = await client.getUrl(uri);
    final res = await req.close().timeout(const Duration(seconds: 20));
    if (res.statusCode != HttpStatus.ok) {
      throw HttpException('statut ${res.statusCode}');
    }
    final bytes = <int>[];
    await for (final chunk in res.timeout(const Duration(seconds: 20))) {
      bytes.addAll(chunk);
      if (bytes.length > _descriptionMax) {
        throw const FormatException('description trop grande');
      }
    }
    return bytes;
  }

  /// Looks for a newer release. With [silent], failures (no Internet…) leave
  /// the state untouched instead of showing an error.
  Future<void> check({bool silent = false}) async {
    const busy = [UpdatePhase.checking, UpdatePhase.downloading];
    if (busy.contains(state.phase)) return;
    final before = state;
    if (!silent) emit(state.copy(phase: UpdatePhase.checking));
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final body = await _read(client, '$url/release.json');
      final sig = await _read(client, '$url/release.json.sig');
      final published = await readSigned(
        body,
        utf8.decode(sig),
        publicKey: publicKey,
      );
      if (isClosed) return;
      if (published == null) {
        throw const FormatException('signature de la version invalide');
      }
      await _savePrefs(checked: true);
      emit(
        published.build > _build
            ? state.copy(phase: UpdatePhase.available, published: published)
            : state.copy(phase: UpdatePhase.upToDate),
      );
    } on Object catch (e) {
      if (isClosed) return;
      emit(
        silent
            ? before
            : state.copy(
                phase: UpdatePhase.failed,
                message: 'Vérification impossible : ${_explain(e)}',
              ),
      );
    } finally {
      client.close(force: true);
    }
  }

  static String _explain(Object e) => switch (e) {
    SocketException() => 'pas de connexion à Internet',
    TimeoutException() => 'le serveur ne répond pas',
    FormatException(:final message) => message,
    HttpException(:final message) => message,
    FileSystemException(:final message) => message,
    _ => '$e',
  };

  /// Downloads the package, checks its SHA-256 against the signed
  /// description, then installs it.
  Future<void> install() async {
    final published = state.published;
    if (published == null || state.phase == UpdatePhase.downloading) return;
    final package = Platform.isAndroid ? published.apk : published.appImage;
    if (package == null || !canSelfUpdate) {
      emit(
        state.copy(
          phase: UpdatePhase.failed,
          message:
              'Cette installation ne peut pas se mettre à jour seule : '
              'téléchargez la nouvelle version depuis le site.',
        ),
      );
      return;
    }
    emit(state.copy(phase: UpdatePhase.downloading, progress: 0));
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    File? file;
    try {
      _checkUrl(package.url);
      if (package.bytes <= 0 || package.bytes > _packageMax) {
        throw const FormatException('taille annoncée invalide');
      }
      // Android: private cache shared with the installer through a
      // FileProvider. Linux: next to the AppImage, to rename atomically.
      if (Platform.isAndroid) {
        final dir = Directory('${cacheDir!.path}/updates');
        if (dir.existsSync()) dir.deleteSync(recursive: true);
        dir.createSync(recursive: true);
        file = File('${dir.path}/netconfig-${published.build}.apk');
      } else {
        file = File('${_appImage!}.nouveau');
      }
      final req = await client.getUrl(package.url);
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != HttpStatus.ok) {
        throw HttpException('statut ${res.statusCode}');
      }
      final out = file.openWrite();
      final sink = _DigestSink();
      final hash = crypto.sha256.startChunkedConversion(sink);
      var received = 0;
      var shown = 0.0;
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 60))) {
          received += chunk.length;
          if (received > package.bytes) {
            throw const FormatException('fichier plus grand qu’annoncé');
          }
          out.add(chunk);
          hash.add(chunk);
          final p = received / package.bytes;
          if (p - shown >= 0.01 && !isClosed) {
            shown = p;
            emit(state.copy(progress: p));
          }
        }
      } finally {
        await out.close();
      }
      hash.close();
      if (received != package.bytes || '${sink.value}' != package.sha256) {
        throw const FormatException(
          'le fichier téléchargé ne correspond pas à la version signée',
        );
      }
      if (isClosed) return;
      if (Platform.isAndroid) {
        final launched = await _channel.invokeMethod<bool>('installer', {
          'chemin': file.path,
        });
        emit(
          launched ?? false
              ? state.copy(phase: UpdatePhase.installing)
              : state.copy(
                  phase: UpdatePhase.available,
                  message:
                      'Autorisez netconfig à installer des applications, '
                      'puis relancez la mise à jour.',
                ),
        );
      } else {
        await Process.run('chmod', ['755', file.path]);
        await file.rename(_appImage!);
        emit(state.copy(phase: UpdatePhase.restartNeeded));
      }
    } on Object catch (e) {
      try {
        if (file != null && file.existsSync()) file.deleteSync();
      } on Object {
        // Nothing to clean.
      }
      if (isClosed) return;
      emit(
        state.copy(
          phase: UpdatePhase.failed,
          message: 'Mise à jour impossible : ${_explain(e)}',
        ),
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Linux: starts the new AppImage and leaves this process.
  Future<void> restart() async {
    final path = _appImage;
    if (path == null) return;
    await Process.start(path, const [], mode: ProcessStartMode.detached);
    exit(0);
  }
}

class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}
