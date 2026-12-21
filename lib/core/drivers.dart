import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/shaper.dart';
import 'package:netconfig/net/net_tools.dart';

/// Error with a message meant to be shown to the user.
class DriverException implements Exception {
  DriverException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ClientSeen {
  ClientSeen(this.ip, {this.mac = '', this.hostname = '', this.extra});
  final String ip;
  final String mac;
  final String hostname;
  final Map<String, String>? extra;
}

/// What to enforce on a shaping-capable device.
class ShapeRequest {
  const ShapeRequest({
    required this.subnets,
    this.overQuota = const {},
    this.throttleKbps = 256,
  });
  final List<Subnet> subnets;
  final Set<String> overQuota;
  final int throttleKbps;
}

abstract class Driver {
  Driver(this.c);
  final Connector c;

  /// Identity and health of the device; also used as connection test.
  Future<Map<String, String>> info();

  Future<List<ClientSeen>> clients() async => [];

  /// Cumulative traffic counters attributed to [subnets].
  Future<List<CounterReading>> counters(List<Subnet> subnets) async => [];

  /// Human-readable configuration of the device (secrets masked).
  Future<String> configDump() async => 'Non disponible pour ce connecteur.';

  /// Exact description of what [apply] will change, shown before applying.
  String preview(ShapeRequest r) =>
      throw DriverException('Ce connecteur ne gère pas les limites de débit.');

  Future<void> apply(ShapeRequest r) async => preview(r);

  /// Removes everything netconfig installed on the device.
  Future<void> remove(ShapeRequest r) async => preview(r);

  static Driver of(Connector c) => switch (c.type) {
    ConnectorType.mikrotik => MikrotikDriver(c),
    ConnectorType.linuxSsh || ConnectorType.linuxLocal => LinuxDriver(c),
    ConnectorType.omada => OmadaDriver(c),
    ConnectorType.airos => AirosDriver(c),
    ConnectorType.web => WebDriver(c),
  };
}

// ---------------------------------------------------------------- HTTP ----

/// Minimal JSON-over-HTTP client. TLS certificates are verified unless the
/// user explicitly allowed a self-signed certificate for this one host.
class JsonHttp {
  JsonHttp(this.base, {this.allowSelfSigned = false, this.headers = const {}});

  final Uri base;
  final bool allowSelfSigned;
  final Map<String, String> headers;
  final _cookies = <String, String>{};
  static const _maxBody = 8 * 1024 * 1024;

  Future<dynamic> send(
    String method,
    String path, {
    Object? body,
    Map<String, String> extra = const {},
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    if (allowSelfSigned) {
      client.badCertificateCallback = (_, host, _) => host == base.host;
    }
    try {
      final uri = base.resolve(path);
      final req = await client.openUrl(method, uri);
      req.followRedirects = false;
      ({...headers, ...extra}).forEach(req.headers.set);
      if (_cookies.isNotEmpty) {
        req.headers.set(
          'cookie',
          _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
        );
      }
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close().timeout(const Duration(seconds: 15));
      for (final ck in res.cookies) {
        _cookies[ck.name] = ck.value;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res) {
        bytes.add(chunk);
        if (bytes.length > _maxBody) {
          throw DriverException('Réponse trop volumineuse.');
        }
      }
      final text = utf8.decode(bytes.takeBytes(), allowMalformed: true);
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw DriverException('Identifiants refusés (${res.statusCode}).');
      }
      if (res.statusCode >= 400) {
        throw DriverException(
          'Erreur ${res.statusCode} : '
          '${text.length > 200 ? text.substring(0, 200) : text}',
        );
      }
      if (text.isEmpty) return null;
      try {
        return jsonDecode(text);
      } on FormatException {
        throw DriverException("Réponse inattendue de l'équipement.");
      }
    } on HandshakeException {
      throw DriverException(
        'Certificat TLS non reconnu. Si vous faites confiance à cet '
        'équipement, autorisez son certificat auto-signé.',
      );
    } on SocketException catch (e) {
      throw DriverException('Connexion impossible : ${e.message}');
    } on TimeoutException {
      throw DriverException("L'équipement ne répond pas.");
    } finally {
      client.close(force: true);
    }
  }
}

// ------------------------------------------------------------ MikroTik ----

/// RouterOS 7 REST API. Limits are simple queues named `netconfig-<id>`;
/// their byte counters give the usage per subnet.
class MikrotikDriver extends Driver {
  MikrotikDriver(super.c);

  static const _prefix = 'netconfig-';

  late final JsonHttp _http = JsonHttp(
    Uri(
      scheme: c.tls ? 'https' : 'http',
      host: c.host,
      port: c.port ?? (c.tls ? 443 : 80),
      path: '/rest/',
    ),
    allowSelfSigned: c.allowSelfSigned,
    headers: {
      'authorization':
          'Basic ${base64Encode(utf8.encode('${c.username}:${c.password}'))}',
    },
  );

  @override
  Future<Map<String, String>> info() async {
    final res = await _http.send('GET', 'system/resource') as Map;
    final id = await _http.send('GET', 'system/identity') as Map;
    return {
      'Nom': '${id['name'] ?? ''}',
      'Modèle': '${res['board-name'] ?? ''}',
      'RouterOS': '${res['version'] ?? ''}',
      'Disponibilité': '${res['uptime'] ?? ''}',
      'Charge CPU': '${res['cpu-load'] ?? '?'} %',
    };
  }

  @override
  Future<List<ClientSeen>> clients() async {
    final leases = await _http.send('GET', 'ip/dhcp-server/lease') as List;
    return [
      for (final l in leases.cast<Map<dynamic, dynamic>>())
        if (l['address'] != null)
          ClientSeen(
            '${l['address']}',
            mac: '${l['mac-address'] ?? ''}'.toUpperCase(),
            hostname: '${l['host-name'] ?? ''}',
            extra: {'Bail DHCP': '${l['status'] ?? ''}'},
          ),
    ];
  }

  Future<List<Map<dynamic, dynamic>>> _queues() async {
    final all = await _http.send('GET', 'queue/simple') as List;
    return all
        .cast<Map<dynamic, dynamic>>()
        .where((q) => '${q['name']}'.startsWith(_prefix))
        .toList();
  }

  @override
  Future<List<CounterReading>> counters(List<Subnet> subnets) async {
    final out = <CounterReading>[];
    for (final q in await _queues()) {
      final id = '${q['name']}'.substring(_prefix.length);
      if (!subnets.any((s) => s.id == id)) continue;
      // Simple queue counters are "upload/download" from the target's view.
      final parts = '${q['bytes'] ?? '0/0'}'.split('/');
      if (parts.length != 2) continue;
      out.add(
        CounterReading(
          '${c.id}:$id',
          id,
          Traffic(int.tryParse(parts[1]) ?? 0, int.tryParse(parts[0]) ?? 0),
        ),
      );
    }
    return out;
  }

  Map<String, String> _desired(Subnet s, ShapeRequest r) {
    var down = (s.downKbps ?? 0) * 1000;
    var up = (s.upKbps ?? 0) * 1000;
    if (r.overQuota.contains(s.id) && s.quotaAction == QuotaAction.throttle) {
      final t = r.throttleKbps * 1000;
      down = down == 0 || down > t ? t : down;
      up = up == 0 || up > t ? t : up;
    }
    final p = s.priority.clamp(1, 8);
    return {
      'name': '$_prefix${s.id}',
      'target': s.range.toString(),
      'max-limit': '$up/$down',
      'priority': '$p/$p',
      'comment': 'netconfig: ${s.name.replaceAll(RegExp('[^ -~]'), '?')}',
    };
  }

  @override
  String preview(ShapeRequest r) {
    final b = StringBuffer()
      ..writeln('Files simples créées ou mises à jour sur ${c.host} :')
      ..writeln();
    for (final s in r.subnets) {
      final d = _desired(s, r);
      b.writeln(
        '• ${d['name']}  cible ${d['target']}  '
        'max-limit ${d['max-limit']} bit/s (montant/descendant)  '
        'priorité ${s.priority}',
      );
    }
    b
      ..writeln()
      ..writeln('Les files « $_prefix* » sans sous-réseau sont supprimées.')
      ..writeln(
        'Remarque : le FastTrack doit être désactivé pour que les files '
        "simples s'appliquent.",
      );
    return b.toString();
  }

  @override
  Future<void> apply(ShapeRequest r) async {
    for (final s in r.subnets) {
      if (s.range == null) {
        throw DriverException('Sous-réseau invalide : ${s.name}');
      }
    }
    final existing = await _queues();
    for (final s in r.subnets) {
      final body = _desired(s, r);
      final q = existing.where((q) => q['name'] == body['name']).firstOrNull;
      if (q == null) {
        await _http.send('PUT', 'queue/simple', body: body);
      } else {
        await _http.send('PATCH', 'queue/simple/${q['.id']}', body: body);
      }
    }
    for (final q in existing) {
      final id = '${q['name']}'.substring(_prefix.length);
      if (!r.subnets.any((s) => s.id == id)) {
        await _http.send('DELETE', 'queue/simple/${q['.id']}');
      }
    }
  }

  @override
  Future<void> remove(ShapeRequest r) async {
    for (final q in await _queues()) {
      await _http.send('DELETE', 'queue/simple/${q['.id']}');
    }
  }

  @override
  Future<String> configDump() async {
    const sections = [
      'ip/address',
      'interface',
      'ip/route',
      'ip/dhcp-server/network',
      'queue/simple',
    ];
    final b = StringBuffer();
    const enc = JsonEncoder.withIndent('  ');
    for (final s in sections) {
      b
        ..writeln('### /$s')
        ..writeln(enc.convert(await _http.send('GET', s)))
        ..writeln();
    }
    return b.toString();
  }
}

// --------------------------------------------------------------- Shell ----

class ShellResult {
  ShellResult(this.exitCode, this.output);
  final int exitCode;
  final String output;
}

/// Runs a script on the device over SSH. The host key is pinned at first
/// connection and any later change is refused.
Future<ShellResult> sshRun(Connector c, String script) async {
  SSHClient? client;
  String? seen;
  try {
    final socket = await SSHSocket.connect(
      c.host,
      c.port ?? 22,
      timeout: const Duration(seconds: 8),
    );
    client = SSHClient(
      socket,
      username: c.username,
      onPasswordRequest: () => c.password,
      onVerifyHostKey: (type, fingerprint) {
        seen = utf8.decode(fingerprint, allowMalformed: true);
        return c.hostKey == null || c.hostKey == seen;
      },
    );
    final session = await client.execute('sh -s');
    final out = BytesBuilder(copy: false);
    final sub1 = session.stdout.listen(out.add);
    final sub2 = session.stderr.listen(out.add);
    session.stdin.add(Uint8List.fromList(utf8.encode(script)));
    await session.stdin.close();
    await session.done.timeout(const Duration(seconds: 60));
    await sub1.cancel();
    await sub2.cancel();
    c.hostKey ??= seen;
    return ShellResult(
      session.exitCode ?? 0,
      utf8.decode(out.takeBytes(), allowMalformed: true),
    );
  } on SSHHostkeyError {
    throw DriverException(
      "La clé SSH de ${c.host} a changé ($seen). Si l'équipement a été "
      'réinstallé, oubliez l’ancienne clé dans le connecteur ; sinon, '
      'quelqu’un intercepte peut-être la connexion.',
    );
  } on SSHAuthFailError {
    throw DriverException('Identifiants SSH refusés.');
  } on SocketException catch (e) {
    throw DriverException('Connexion SSH impossible : ${e.message}');
  } on TimeoutException {
    throw DriverException("L'équipement ne répond pas en SSH.");
  } finally {
    client?.close();
  }
}

/// Linux gateway (this machine, a remote server or an OpenWrt router).
class LinuxDriver extends Driver {
  LinuxDriver(super.c);

  bool get _local => c.type == ConnectorType.linuxLocal;

  Future<String> _sh(String script, {bool root = false}) async {
    final ShellResult r;
    if (_local) {
      final p = await Process.run(
        root ? 'pkexec' : 'sh',
        root ? ['sh', '-c', script] : ['-c', script],
      ).timeout(const Duration(seconds: 120));
      r = ShellResult(p.exitCode, '${p.stdout}${p.stderr}');
    } else {
      r = await sshRun(c, script);
    }
    if (r.exitCode != 0) {
      if (root && _local && (r.exitCode == 126 || r.exitCode == 127)) {
        throw DriverException('Autorisation administrateur refusée.');
      }
      throw DriverException(
        'La commande a échoué (code ${r.exitCode}) :\n${r.output.trim()}',
      );
    }
    return r.output;
  }

  ShaperPlan _plan(ShapeRequest r) => ShaperPlan(
    lanIfs: c.lanIfs,
    wanIf: c.wanIf.trim(),
    subnets: r.subnets,
    overQuota: r.overQuota,
    throttleKbps: r.throttleKbps,
    linkDownKbps: c.linkDownKbps,
    linkUpKbps: c.linkUpKbps,
  );

  @override
  Future<Map<String, String>> info() async {
    final out = await _sh(
      'uname -srm; '
      '(. /etc/openwrt_release 2>/dev/null && echo "\$DISTRIB_DESCRIPTION") '
      '|| true; cat /proc/loadavg; '
      'command -v tc >/dev/null && echo tc=ok || echo tc=absent; '
      'command -v nft >/dev/null && echo nft=ok || echo nft=absent',
    );
    final lines = out.trim().split('\n');
    return {
      'Système': lines.isEmpty ? '' : lines.first,
      if (lines.any((l) => l.contains('OpenWrt')))
        'Distribution': lines.firstWhere((l) => l.contains('OpenWrt')),
      'tc': out.contains('tc=ok') ? 'disponible' : 'absent',
      'nftables': out.contains('nft=ok') ? 'disponible' : 'absent',
      if (!_local) 'Clé SSH': c.hostKey ?? '',
    };
  }

  @override
  Future<List<ClientSeen>> clients() async {
    final out = await _sh(
      'cat /tmp/dhcp.leases /var/lib/misc/dnsmasq.leases 2>/dev/null; '
      'echo @neigh; ip -4 neigh show',
    );
    final seen = <String, ClientSeen>{};
    final ipRe = RegExp(r'^\d+\.\d+\.\d+\.\d+$');
    var neigh = false;
    for (final line in out.split('\n')) {
      if (line.startsWith('@neigh')) {
        neigh = true;
        continue;
      }
      final f = line.trim().split(RegExp(r'\s+'));
      if (!neigh && f.length >= 4 && ipRe.hasMatch(f[2])) {
        seen[f[2]] = ClientSeen(
          f[2],
          mac: f[1].toUpperCase(),
          hostname: f[3] == '*' ? '' : f[3],
        );
      } else if (neigh && f.length >= 5 && ipRe.hasMatch(f[0])) {
        final i = f.indexOf('lladdr');
        if (i > 0 && i + 1 < f.length && !seen.containsKey(f[0])) {
          seen[f[0]] = ClientSeen(f[0], mac: f[i + 1].toUpperCase());
        }
      }
    }
    return seen.values.toList();
  }

  @override
  Future<List<CounterReading>> counters(List<Subnet> subnets) async {
    // Classes are numbered in the order used at the last apply.
    final ordered = [
      for (final id in c.applied)
        if (subnets.any((s) => s.id == id))
          subnets.firstWhere((s) => s.id == id)
        else
          Subnet(id: id, name: id, cidr: '0.0.0.0/32'),
    ];
    if (ordered.isEmpty) return [];
    final plan = _plan(ShapeRequest(subnets: ordered));
    if (plan.validate() != null) return [];
    final out = await _sh(plan.statsCommand());
    return plan
        .parseStats(out, c.id)
        .where((r) => subnets.any((s) => s.id == r.subnetId))
        .toList();
  }

  @override
  String preview(ShapeRequest r) {
    final plan = _plan(r);
    final error = plan.validate();
    if (error != null) throw DriverException(error);
    return 'Script exécuté en root sur '
        '${_local ? 'cette machine' : c.host}. Il remplace la discipline '
        'de file (qdisc) des interfaces ${[...c.lanIfs, c.wanIf].join(', ')} '
        ': une configuration QoS/SQM existante sur ces interfaces sera '
        'écrasée.\n\n${plan.build()}';
  }

  @override
  Future<void> apply(ShapeRequest r) async {
    final plan = _plan(r);
    final error = plan.validate();
    if (error != null) throw DriverException(error);
    await _sh(plan.build(), root: true);
    c.applied = [for (final s in r.subnets) s.id];
  }

  @override
  Future<void> remove(ShapeRequest r) async {
    final plan = _plan(r);
    final error = plan.validate();
    if (error != null) throw DriverException(error);
    await _sh(plan.buildRemove(), root: true);
    c.applied = [];
  }

  /// Desktop notification on the SSH host, in every open graphical
  /// session. The script is constant (see [NotifyScript]); it does not run
  /// as root through netconfig.
  Future<SendResult> notify(NetMessage m) async {
    if (_local) {
      throw DriverException(
        'Pour cette machine, la notification passe par notify-send.',
      );
    }
    if (!isValidTarget(c.host)) {
      throw DriverException('Adresse du connecteur invalide : ${c.host}');
    }
    final r = await sshRun(c, NotifyScript.build(m));
    return NotifyScript.parse(r.exitCode, r.output);
  }

  @override
  Future<String> configDump() {
    final devs = [
      ...c.lanIfs,
      c.wanIf.trim(),
    ].where(ShaperPlan.isValidIface).join(' ');
    // Wi-Fi keys and passwords are masked before leaving the device.
    const head = r'''
echo "### Adresses"; ip -br addr 2>/dev/null || ip addr
echo; echo "### Routes"; ip route
if command -v uci >/dev/null; then
  for f in network dhcp wireless firewall; do
    echo; echo "### uci $f"
    uci export "$f" 2>/dev/null | sed -E "s/(option (key|password|psk|sae_password|wpa_passphrase)) .*/\1 '********'/"
  done
fi
echo; echo "### tc"
''';
    return _sh(
      '${head}for d in $devs; do tc -s class show dev "\$d" 2>/dev/null; '
      'done\ntrue\n',
    );
  }
}

// --------------------------------------------------------------- Omada ----

/// TP-Link Omada software/hardware controller (v5 API). Read-only: devices,
/// clients and their traffic. Experimental — the API differs by version.
class OmadaDriver extends Driver {
  OmadaDriver(super.c);

  late final JsonHttp _http = JsonHttp(
    Uri(scheme: 'https', host: c.host, port: c.port ?? 8043, path: '/'),
    allowSelfSigned: c.allowSelfSigned,
  );
  String? _cid;
  String? _token;

  static final _idRe = RegExp(r'^[A-Za-z0-9]+$');

  dynamic _result(dynamic res) {
    if (res is! Map || res['errorCode'] != 0) {
      final msg = res is Map ? res['msg'] : null;
      throw DriverException('Omada : ${msg ?? 'réponse inattendue'}');
    }
    return res['result'];
  }

  Future<void> _login() async {
    if (_token != null) return;
    final info = _result(await _http.send('GET', 'api/info')) as Map;
    final cid = '${info['omadacId'] ?? ''}';
    if (!_idRe.hasMatch(cid)) {
      throw DriverException('Omada : identifiant de contrôleur inattendu.');
    }
    _cid = cid;
    final login = _result(
      await _http.send(
        'POST',
        '$cid/api/v2/login',
        body: {'username': c.username, 'password': c.password},
      ),
    ) as Map;
    _token = '${login['token']}';
  }

  Future<dynamic> _get(String path) async {
    await _login();
    return _result(
      await _http.send(
        'GET',
        '$_cid/api/v2/$path',
        extra: {'csrf-token': _token!},
      ),
    );
  }

  Future<List<String>> _sites() async {
    final res = await _get('sites?currentPage=1&currentPageSize=100') as Map;
    return [
      for (final s
          in (res['data'] as List? ?? []).cast<Map<dynamic, dynamic>>())
        if (_idRe.hasMatch('${s['id']}')) '${s['id']}',
    ];
  }

  Future<List<Map<dynamic, dynamic>>> _clients() async {
    final out = <Map<dynamic, dynamic>>[];
    for (final site in await _sites()) {
      final res = await _get(
        'sites/$site/clients?currentPage=1&currentPageSize=1000'
        '&filters.active=true',
      ) as Map;
      out.addAll((res['data'] as List? ?? []).cast<Map<dynamic, dynamic>>());
    }
    return out;
  }

  @override
  Future<Map<String, String>> info() async {
    final sites = await _sites();
    var devices = 0;
    for (final site in sites) {
      devices += (await _get('sites/$site/devices') as List? ?? []).length;
    }
    return {
      'Contrôleur': _cid ?? '',
      'Sites': '${sites.length}',
      'Équipements': '$devices',
    };
  }

  @override
  Future<List<ClientSeen>> clients() async => [
    for (final cl in await _clients())
      if (cl['ip'] != null && '${cl['ip']}'.isNotEmpty)
        ClientSeen(
          '${cl['ip']}',
          mac: '${cl['mac'] ?? ''}'.replaceAll('-', ':').toUpperCase(),
          hostname: '${cl['name'] ?? ''}',
          extra: {
            if (cl['apName'] != null) "Point d'accès": '${cl['apName']}',
            if (cl['ssid'] != null) 'SSID': '${cl['ssid']}',
            if (cl['rssi'] != null) 'Signal': '${cl['rssi']} dBm',
          },
        ),
  ];

  @override
  Future<List<CounterReading>> counters(List<Subnet> subnets) async {
    final out = <CounterReading>[];
    for (final cl in await _clients()) {
      final ip = '${cl['ip'] ?? ''}';
      final s = subnets
          .where((s) => s.range?.contains(ip) ?? false)
          .firstOrNull;
      if (s == null) continue;
      out.add(
        CounterReading(
          '${c.id}:${cl['mac']}',
          s.id,
          Traffic(
            (cl['trafficDown'] as num?)?.toInt() ?? 0,
            (cl['trafficUp'] as num?)?.toInt() ?? 0,
          ),
        ),
      );
    }
    return out;
  }
}

// ------------------------------------------------------- airOS and web ----

/// Ubiquiti airOS antennas over SSH (read-only radio status).
class AirosDriver extends Driver {
  AirosDriver(super.c);

  @override
  Future<Map<String, String>> info() async {
    final r = await sshRun(c, 'mca-status');
    final kv = <String, String>{};
    for (final part in r.output.split(RegExp('[\n,]'))) {
      final i = part.indexOf('=');
      if (i > 0) kv[part.substring(0, i).trim()] = part.substring(i + 1).trim();
    }
    if (kv.isEmpty) {
      throw DriverException("mca-status n'a rien renvoyé : est-ce airOS ?");
    }
    String v(String k, [String unit = '']) =>
        kv[k] == null ? '' : '${kv[k]}$unit';
    return {
      'Nom': v('deviceName'),
      'Modèle': v('platform'),
      'Firmware': v('firmwareVersion'),
      'Mode': v('wlanOpmode'),
      'SSID': v('essid'),
      'Signal': v('signal', ' dBm'),
      'Bruit': v('noise', ' dBm'),
      'CCQ': v('ccq'),
      'Fréquence': v('freq', ' MHz'),
      'Débit TX': v('wlanTxRate', ' Mbit/s'),
      'Débit RX': v('wlanRxRate', ' Mbit/s'),
    }..removeWhere((_, value) => value.isEmpty);
  }

  @override
  Future<List<ClientSeen>> clients() async {
    final r = await sshRun(c, 'wstalist');
    try {
      final list = jsonDecode(r.output) as List;
      return [
        for (final s in list.cast<Map<dynamic, dynamic>>())
          if ('${s['lastip'] ?? ''}'.contains('.'))
            ClientSeen(
              '${s['lastip']}',
              mac: '${s['mac'] ?? ''}'.toUpperCase(),
              hostname: '${s['name'] ?? ''}',
              extra: {
                if (s['signal'] != null) 'Signal': '${s['signal']} dBm',
                if (s['ccq'] != null) 'CCQ': '${s['ccq']}',
              },
            ),
      ];
    } on Object {
      return [];
    }
  }
}

/// Devices managed only through their own web interface (TP-Link Pharos…).
class WebDriver extends Driver {
  WebDriver(super.c);

  @override
  Future<Map<String, String>> info() async {
    try {
      final s = await Socket.connect(
        c.host,
        c.port ?? 80,
        timeout: const Duration(seconds: 4),
      );
      s.destroy();
      return {'Interface web': 'joignable', 'Adresse': c.webUrl ?? ''};
    } on Object {
      throw DriverException("L'interface web de ${c.host} ne répond pas.");
    }
  }
}
