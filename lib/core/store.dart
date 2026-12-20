import 'dart:convert';
import 'dart:io';

import 'package:netconfig/core/accounting.dart';
import 'package:netconfig/core/models.dart';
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
}

/// Local JSON persistence. Connector credentials live in a separate file
/// readable by the owner only; nothing is ever sent anywhere.
class Store {
  Store(this.dir);

  final Directory dir;

  static Future<Store> open() async =>
      Store(await getApplicationSupportDirectory());

  File get _state => File('${dir.path}/state.json');
  File get _secrets => File('${dir.path}/connectors.json');

  Future<NetData> load() async {
    final d = NetData();
    try {
      if (_state.existsSync()) {
        final j = jsonDecode(await _state.readAsString()) as Map;
        List<Map<String, dynamic>> list(String k) =>
            (j[k] as List? ?? []).cast<Map<String, dynamic>>();
        d
          ..devices = list('devices').map(Device.fromJson).toList()
          ..subnets = list('subnets').map(Subnet.fromJson).toList()
          ..plan = Plan.fromJson(
            (j['plan'] as Map?)?.cast<String, dynamic>() ?? {},
          )
          ..ledger = UsageLedger.fromJson(
            (j['ledger'] as Map?)?.cast<String, dynamic>() ?? {},
          )
          ..enforced = (j['enforced'] as List? ?? []).cast<String>().toSet();
      }
      if (_secrets.existsSync()) {
        final j = jsonDecode(await _secrets.readAsString()) as List;
        d.connectors = j
            .cast<Map<String, dynamic>>()
            .map(Connector.fromJson)
            .toList();
      }
    } on Object {
      // A corrupted file must not prevent the app from starting; the
      // unreadable file is kept aside for manual recovery.
      for (final f in [_state, _secrets]) {
        if (f.existsSync()) {
          try {
            f.copySync('${f.path}.corrompu');
          } on Object {
            // Best effort.
          }
        }
      }
    }
    return d;
  }

  Future<void> save(NetData d) async {
    await _write(
      _state,
      jsonEncode({
        'devices': d.devices,
        'subnets': d.subnets,
        'plan': d.plan,
        'ledger': d.ledger,
        'enforced': d.enforced.toList(),
      }),
    );
    await _write(_secrets, jsonEncode(d.connectors), private: true);
  }

  /// Writes atomically; a [private] file is restricted before any secret
  /// is written into it.
  Future<void> _write(File f, String text, {bool private = false}) async {
    await dir.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    if (private && Platform.isLinux) {
      await tmp.writeAsString('');
      await Process.run('chmod', ['600', tmp.path]);
    }
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(f.path);
  }
}
