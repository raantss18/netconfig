import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:netconfig/core/accounting.dart';
import 'package:netconfig/core/groups.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/speed.dart';
import 'package:path_provider/path_provider.dart';

/// Everything netconfig knows, kept on this device only.
class NetData {
  List<Device> devices = [];
  List<Subnet> subnets = [];
  List<Connector> connectors = [];
  Plan plan = Plan();
  UsageLedger ledger = UsageLedger();

  /// Over-quota subnets that were throttled at the last apply.
  Set<String> enforced = {};

  /// Device groups (membership is kept in the group).
  List<DeviceGroup> groups = [];

  /// Journal of the messages sent, oldest first (messages.json, not
  /// state.json).
  List<NetMessage> messages = [];

  /// Speed and latency measurements, oldest first (capped, see
  /// [capMeasurements]).
  List<Measurement> measurements = [];

  /// Settings of the speed tests.
  SpeedSettings speed = const SpeedSettings();

  /// Top-level keys of state.json this version does not know, written back
  /// unchanged so that a newer version loses nothing because of this one.
  Map<String, dynamic> unknownKeys = {};
}

/// Local JSON persistence. Connector credentials live in a separate file
/// readable by the owner only; nothing is ever sent anywhere.
class Store {
  Store(this.dir);

  final Directory dir;

  /// Top-level keys of state.json understood by this version. Every other
  /// key goes to [NetData.unknownKeys]. Completed by each new section.
  static const knownKeys = [
    'devices',
    'subnets',
    'plan',
    'ledger',
    'enforced',
    'groups',
    'measurements',
    'speed',
  ];

  static Future<Store> open() async =>
      Store(await getApplicationSupportDirectory());

  File get _state => File('${dir.path}/state.json');
  File get _secrets => File('${dir.path}/connectors.json');
  File get _messages => File('${dir.path}/messages.json');

  /// Text of messages.json as last read or written: it is rewritten only
  /// when it changes.
  String? _messagesText;

  /// Writes are queued: two saves never overlap.
  Future<void> _chain = Future.value();

  Future<NetData> load() async {
    final d = NetData();
    Map<dynamic, dynamic>? main;
    // (a) Main part of state.json. A failure here keeps the connectors.
    try {
      if (_state.existsSync()) {
        final j = jsonDecode(await _state.readAsString()) as Map;
        List<Map<String, dynamic>> list(String k) =>
            (j[k] as List? ?? []).cast<Map<String, dynamic>>();
        final devices = list('devices').map(Device.fromJson).toList();
        final subnets = list('subnets').map(Subnet.fromJson).toList();
        final plan = Plan.fromJson(
          (j['plan'] as Map?)?.cast<String, dynamic>() ?? {},
        );
        final ledger = UsageLedger.fromJson(
          (j['ledger'] as Map?)?.cast<String, dynamic>() ?? {},
        );
        final enforced = (j['enforced'] as List? ?? []).cast<String>().toSet();
        d
          ..devices = devices
          ..subnets = subnets
          ..plan = plan
          ..ledger = ledger
          ..enforced = enforced
          ..unknownKeys = {
            for (final e in j.entries)
              if (e.key is String && !knownKeys.contains(e.key))
                e.key as String: e.value,
          };
        main = j;
      }
    } on Object {
      await _keepAside(_state);
    }
    // (c) Extension sections, each on its own, after the devices.
    if (main != null) {
      d.groups = pruneGroups(
        section(main, 'groups', (raw) {
          final out = <DeviceGroup>[];
          if (raw is List) {
            for (final e in raw) {
              final g = DeviceGroup.tryFromJson(e);
              if (g != null) out.add(g);
            }
          }
          return out;
        }, <DeviceGroup>[]),
        d.devices.map((x) => x.id),
      );
      d
        ..measurements = section(main, 'measurements', (raw) {
          final out = <Measurement>[];
          if (raw is List) {
            for (final e in raw) {
              final m = Measurement.tryFromJson(e);
              if (m != null) out.add(m);
            }
          }
          return capMeasurements(out);
        }, <Measurement>[])
        ..speed = SpeedSettings.tryFromJson(main['speed']);
    }
    // (b) Connectors, in their own file and their own try.
    try {
      if (_secrets.existsSync()) {
        final j = jsonDecode(await _secrets.readAsString()) as List;
        d.connectors = j
            .cast<Map<String, dynamic>>()
            .map(Connector.fromJson)
            .toList();
      }
    } on Object {
      await _keepAside(_secrets);
    }
    // (d) Message journal, in its own file, read entry by entry. An
    // unreadable file gives an empty journal and no `.corrompu` copy.
    d.messages = [];
    try {
      if (_messages.existsSync()) {
        final raw = jsonDecode(await _messages.readAsString());
        if (raw is List) {
          for (final e in raw) {
            final m = NetMessage.tryFromJson(e);
            if (m != null) d.messages.add(m);
          }
        }
        uniqueMessageIds(d.messages, newId);
        capMessages(d.messages);
        _messagesText = jsonEncode(d.messages);
      } else {
        _messagesText = '[]';
      }
    } on Object {
      d.messages = [];
      _messagesText = null;
    }
    return d;
  }

  /// A corrupted file must not prevent the app from starting; the
  /// unreadable file is kept aside, owner-only, for manual recovery.
  Future<void> _keepAside(File f) async {
    if (!f.existsSync()) return;
    try {
      final copy = File('${f.path}.corrompu');
      if (Platform.isLinux) {
        // Restrict the copy before any byte of the (maybe secret) file goes
        // into it; give up rather than leave a readable copy.
        if (copy.existsSync()) await copy.delete();
        await copy.writeAsString('');
        final r = await Process.run('chmod', ['600', copy.path]);
        if (r.exitCode != 0) {
          await copy.delete();
          return;
        }
      }
      await copy.writeAsBytes(await f.readAsBytes(), flush: true);
    } on Object {
      // Best effort.
    }
  }

  /// Parses an optional extension section of state.json: [parse] receives
  /// the raw value of [key] and must not trust it. Any failure gives
  /// [fallback], without touching the other sections nor keeping a
  /// `.corrompu` copy.
  static T section<T>(
    Map<dynamic, dynamic> j,
    String key,
    T Function(Object? raw) parse,
    T fallback,
  ) {
    try {
      return parse(j[key]);
    } on Object {
      return fallback;
    }
  }

  /// Queues a write of [d]; the returned future completes when this write
  /// is done (and reports its error), later writes run even if it failed.
  Future<void> save(NetData d) {
    final done = _chain.then((_) => _doSave(d));
    _chain = done.catchError((Object _) {});
    return done;
  }

  Future<void> _doSave(NetData d) async {
    await _write(
      _state,
      jsonEncode({
        ...d.unknownKeys,
        'devices': d.devices,
        'subnets': d.subnets,
        'plan': d.plan,
        'ledger': d.ledger,
        'enforced': d.enforced.toList(),
        'groups': d.groups,
        'measurements': capMeasurements(d.measurements),
        'speed': d.speed,
      }),
      private: true,
    );
    await _write(_secrets, jsonEncode(d.connectors), private: true);
    final messages = jsonEncode(capMessages(d.messages));
    if (messages != _messagesText) {
      await _write(_messages, messages, private: true);
      _messagesText = messages;
    }
  }

  /// Writes atomically; a [private] file is restricted before any data is
  /// written into it (chmod right after the temporary file is created).
  Future<void> _write(File f, String text, {bool private = false}) async {
    await dir.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    if (private && Platform.isLinux) {
      // A leftover from an interrupted write may have other permissions:
      // start from a fresh file.
      if (tmp.existsSync()) await tmp.delete();
      await tmp.writeAsString('');
      await Process.run('chmod', ['600', tmp.path]);
    }
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(f.path);
  }
}
