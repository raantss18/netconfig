/// Messages sent to a device, a subnet or a group: model, validation,
/// recipients, channels and the remote notification script.
///
/// No text of a message, nor any device name, ever enters a command: the
/// local notification passes them as separate arguments, and the remote
/// script receives them as base64 literals checked against the base64
/// alphabet.
library;

import 'dart:convert';

import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/store.dart';
import 'package:netconfig/core/text.dart';
import 'package:netconfig/net/net_tools.dart';

// ------------------------------------------------------------ text ----

abstract final class MessageText {
  static const titleMax = 60;
  static const bodyMax = 500;
  static const bodyMaxLines = 8;

  /// A title is one line: line breaks become spaces.
  static String cleanTitle(String s) => cleanUserText(s);

  /// The body keeps its line breaks (U+2028 and U+2029 count as breaks).
  static String cleanBody(String s) => cleanUserText(s, multiline: true);

  /// Error shown under the title field, or null. Counted in code points.
  static String? validateTitle(String title) {
    final n = runeLength(title);
    if (n == 0) return 'Saisissez un titre.';
    if (n > titleMax) return 'Titre trop long ($n / $titleMax).';
    return null;
  }

  /// Error shown under the body field, or null. An empty body is allowed.
  static String? validateBody(String body) {
    final n = runeLength(body);
    if (n > bodyMax) return 'Message trop long ($n / $bodyMax).';
    if (body.isNotEmpty && '\n'.allMatches(body).length + 1 > bodyMaxLines) {
      return 'Au plus $bodyMaxLines lignes.';
    }
    return null;
  }

  /// First error of a cleaned title and body, or null.
  static String? validate(String title, String body) =>
      validateTitle(title) ?? validateBody(body);

  /// notify-send reads the body as simple markup: only `&`, `<` and `>`
  /// are escaped (quotes stay as typed). The title is never escaped.
  static String escapeMarkup(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
}

// ----------------------------------------------------------- enums ----

enum MessageTargetKind {
  device('Appareil'),
  subnet('Sous-réseau'),
  group('Groupe'),
  unknown('Cible inconnue');

  MessageTargetKind(this.label);
  final String label;
}

enum MessageChannel {
  local('Cette machine', 'Notification sur cet ordinateur'),
  sshDesktop(
    'Notification de bureau via SSH',
    'Notification de bureau via SSH (si une session graphique est ouverte) '
        '— non essayé sur matériel réel',
  ),
  peer('netconfig sur l’appareil', 'Pas encore disponible'),
  portal('Page d’accueil', 'Pas encore disponible'),
  none('Aucun canal', 'Aucun moyen de joindre ces appareils');

  MessageChannel(this.label, this.description);
  final String label;
  final String description;

  bool get reachable => this == local || this == sshDesktop;
}

enum DeliveryStatus {
  sent('Envoyé'),
  failed('Échec'),
  skipped('Ignoré'),
  simulated('Simulé (démo)');

  DeliveryStatus(this.label);
  final String label;
}

enum MessageUrgency {
  low('Basse', 'low'),
  normal('Normale', 'normal'),
  critical('Critique', 'critical');

  MessageUrgency(this.label, this.arg);
  final String label;

  /// Value of `notify-send -u`, never taken from typed text.
  final String arg;
}

T _byName<T extends Enum>(List<T> values, Object? name, T fallback) =>
    values.where((v) => v.name == name).firstOrNull ?? fallback;

String _str(Object? v, {int max = 200}) =>
    v is String ? truncateRunes(v, max) : '';

// ----------------------------------------------------------- model ----

class MessageTarget {
  const MessageTarget(this.kind, this.id, this.label);

  MessageTarget.device(Device d)
    : this(MessageTargetKind.device, d.id, d.label);
  MessageTarget.subnet(Subnet s) : this(MessageTargetKind.subnet, s.id, s.name);
  MessageTarget.group(DeviceGroup g)
    : this(MessageTargetKind.group, g.id, g.name);

  static MessageTarget? tryFromJson(Object? j) {
    if (j is! Map) return null;
    return MessageTarget(
      _byName(MessageTargetKind.values, j['kind'], MessageTargetKind.unknown),
      _str(j['id'], max: 64),
      _str(j['label'], max: 100),
    );
  }

  final MessageTargetKind kind;
  final String id;

  /// Name of the target when the message was sent.
  final String label;

  String get description => '${kind.label} « $label »';

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'id': id,
    'label': label,
  };
}

/// Outcome of one delivery attempt.
class SendResult {
  const SendResult(this.status, this.detail);
  final DeliveryStatus status;
  final String detail;
}

class Delivery {
  Delivery({
    required this.deviceId,
    required this.deviceLabel,
    required this.channel,
    required this.status,
    String detail = '',
  }) : detail = truncateRunes(detail, maxDetail);

  static const maxDetail = 200;

  static Delivery? tryFromJson(Object? j) {
    if (j is! Map) return null;
    return Delivery(
      deviceId: _str(j['device'], max: 64),
      deviceLabel: _str(j['label'], max: 100),
      channel: _byName(
        MessageChannel.values,
        j['channel'],
        MessageChannel.none,
      ),
      status: _byName(
        DeliveryStatus.values,
        j['status'],
        DeliveryStatus.failed,
      ),
      detail: _str(j['detail']),
    );
  }

  final String deviceId;
  final String deviceLabel;
  final MessageChannel channel;
  final DeliveryStatus status;
  final String detail;

  Map<String, dynamic> toJson() => {
    'device': deviceId,
    'label': deviceLabel,
    'channel': channel.name,
    'status': status.name,
    'detail': detail,
  };
}

class NetMessage {
  NetMessage({
    required this.id,
    required this.createdAt,
    required this.title,
    required this.target,
    this.body = '',
    this.urgency = MessageUrgency.normal,
    List<Delivery>? deliveries,
  }) : deliveries = deliveries ?? [];

  /// Never throws: anything unreadable gives a default value, and an entry
  /// that is not an object gives null.
  static NetMessage? tryFromJson(Object? j) {
    if (j is! Map) return null;
    final at = j['at'];
    final deliveries = <Delivery>[];
    final raw = j['deliveries'];
    if (raw is List) {
      for (final e in raw) {
        final d = Delivery.tryFromJson(e);
        if (d != null) deliveries.add(d);
      }
    }
    return NetMessage(
      id: _str(j['id'], max: 64),
      createdAt:
          (at is String ? DateTime.tryParse(at) : null) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      title: MessageText.cleanTitle(_str(j['title'])),
      body: MessageText.cleanBody(_str(j['body'], max: 2000)),
      urgency: _byName(
        MessageUrgency.values,
        j['urgency'],
        MessageUrgency.normal,
      ),
      target:
          MessageTarget.tryFromJson(j['target']) ??
          const MessageTarget(MessageTargetKind.unknown, '', ''),
      deliveries: deliveries,
    );
  }

  final String id;
  final DateTime createdAt;
  final String title;
  final String body;
  final MessageUrgency urgency;
  final MessageTarget target;
  final List<Delivery> deliveries;

  int count(DeliveryStatus s) => deliveries.where((d) => d.status == s).length;

  /// One line: « 2 envoyé(s) · 1 échec(s) · 3 ignoré(s) ».
  String get summary {
    final parts = [
      if (count(DeliveryStatus.sent) > 0)
        '${count(DeliveryStatus.sent)} envoyé(s)',
      if (count(DeliveryStatus.simulated) > 0)
        '${count(DeliveryStatus.simulated)} simulé(s)',
      if (count(DeliveryStatus.failed) > 0)
        '${count(DeliveryStatus.failed)} échec(s)',
      if (count(DeliveryStatus.skipped) > 0)
        '${count(DeliveryStatus.skipped)} ignoré(s)',
    ];
    return parts.isEmpty ? 'Aucun destinataire' : parts.join(' · ');
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': createdAt.toIso8601String(),
    'title': title,
    'body': body,
    'urgency': urgency.name,
    'target': target,
    'deliveries': deliveries,
  };
}

/// Gives every message of [list] whose id is empty or already used by an
/// earlier message a fresh id from [newId], so that deleting one message
/// never deletes another. Changes [list] in place and returns it.
List<NetMessage> uniqueMessageIds(
  List<NetMessage> list,
  String Function() newId,
) {
  final seen = <String>{};
  for (var i = 0; i < list.length; i++) {
    final m = list[i];
    if (m.id.isNotEmpty && seen.add(m.id)) continue;
    var id = newId();
    while (id.isEmpty || seen.contains(id) || list.any((o) => o.id == id)) {
      id = newId();
    }
    seen.add(id);
    list[i] = NetMessage(
      id: id,
      createdAt: m.createdAt,
      title: m.title,
      body: m.body,
      urgency: m.urgency,
      target: m.target,
      deliveries: m.deliveries,
    );
  }
  return list;
}

/// Limits of the message journal (messages.json).
const maxMessages = 200;
const maxDeliveries = 5000;

/// Keeps the journal within [maxMessages] messages and [maxDeliveries]
/// deliveries in all, removing the oldest messages first. [list] is in
/// sending order (oldest first) and is changed in place.
List<NetMessage> capMessages(List<NetMessage> list) {
  int total() => list.fold(0, (n, m) => n + m.deliveries.length);
  while (list.length > 1 &&
      (list.length > maxMessages || total() > maxDeliveries)) {
    list.removeAt(0);
  }
  if (list.length == 1 && list.first.deliveries.length > maxDeliveries) {
    list.first.deliveries.removeRange(
      maxDeliveries,
      list.first.deliveries.length,
    );
  }
  return list;
}

// ------------------------------------------------------ recipients ----

/// Devices aimed at by [t], without duplicates, in the order of the
/// devices list. An unknown target or id gives an empty list.
List<Device> resolveRecipients(MessageTarget t, NetData data) {
  bool aimed(Device d) {
    switch (t.kind) {
      case MessageTargetKind.device:
        return d.id == t.id;
      case MessageTargetKind.subnet:
        final s = data.subnets.where((s) => s.id == t.id).firstOrNull;
        return s?.range?.contains(d.ip) ?? false;
      case MessageTargetKind.group:
        final g = data.groups.where((g) => g.id == t.id).firstOrNull;
        return g?.memberIds.contains(d.id) ?? false;
      case MessageTargetKind.unknown:
        return false;
    }
  }

  final seen = <String>{};
  return [
    for (final d in data.devices)
      if (aimed(d) && seen.add(d.id)) d,
  ];
}

/// How a device can be reached, and why not when it cannot.
class ChannelChoice {
  const ChannelChoice(this.channel, {this.connector, this.reason = ''});
  final MessageChannel channel;

  /// The SSH connector used for [MessageChannel.sshDesktop].
  final Connector? connector;

  /// Explanation shown for [MessageChannel.none].
  final String reason;

  /// Devices sharing an access point are reached once.
  String? get accessKey => switch (channel) {
    MessageChannel.local => 'local',
    MessageChannel.sshDesktop => connector?.id,
    _ => null,
  };
}

/// Chooses the channel for [d]. This machine only when [localNotify] (Linux
/// with notify-send); a desktop notification over SSH only through a Linux
/// SSH connector whose host is exactly the address of [d] and is a valid
/// target. [Device.connectorId] alone is not enough.
ChannelChoice channelFor(
  Device d,
  List<Connector> connectors,
  Set<String> localIps, {
  required bool localNotify,
}) {
  final isLocal = localIps.contains(d.ip);
  if (isLocal && localNotify) return const ChannelChoice(MessageChannel.local);
  final ssh = connectors
      .where(
        (c) =>
            c.type == ConnectorType.linuxSsh &&
            c.host == d.ip &&
            isValidTarget(c.host),
      )
      .firstOrNull;
  if (ssh != null) {
    return ChannelChoice(MessageChannel.sshDesktop, connector: ssh);
  }
  return ChannelChoice(
    MessageChannel.none,
    reason: isLocal
        ? 'Les notifications de cette machine ne sont pas prises en charge '
              'sur ce système.'
        : 'Aucun connecteur « Passerelle Linux / OpenWrt (SSH) » pour '
              '${d.ip}.',
  );
}

// ---------------------------------------------------- remote script ----

/// Shell script sent over SSH (`sh -s`) that shows a desktop notification
/// in every graphical session of the host. The script is a constant: only
/// base64 literals, the urgency taken from an enum and a checked run
/// directory are put into it. It reads no environment variable.
abstract final class NotifyScript {
  static final base64Re = RegExp(r'^[A-Za-z0-9+/=]*$');
  static final runRootRe = RegExp(r'^/[A-Za-z0-9._/-]+$');

  /// The skeleton; `@TITLE@`, `@BODY@`, `@URGENCY@` and `@RUNROOT@` are the
  /// only parts that change.
  static const template = r'''
T=$(printf '%s' '@TITLE@' | base64 -d)
B=$(printf '%s' '@BODY@' | base64 -d)
U='@URGENCY@'
R='@RUNROOT@'
if ! command -v notify-send >/dev/null 2>&1; then
  echo NC_NO_NOTIFY_SEND
  exit 0
fi
me=$(id -u)
n=0
f=0
o=0
for bus in "$R"/*/bus; do
  [ -S "$bus" ] || continue
  uid=${bus#"$R"/}
  uid=${uid%/bus}
  case "$uid" in ''|*[!0-9]*) continue ;; esac
  if [ "$uid" = "$me" ]; then
    if DBUS_SESSION_BUS_ADDRESS="unix:path=$bus" notify-send -a netconfig -u "$U" -- "$T" "$B"; then n=$((n+1)); else f=$((f+1)); fi
  elif [ "$me" = 0 ]; then
    if ! command -v runuser >/dev/null 2>&1; then
      echo NC_NO_RUNUSER
      exit 3
    fi
    name=$(id -nu "$uid" 2>/dev/null) || continue
    case "$name" in ''|-*) continue ;; esac
    if runuser -u "$name" -- env "DBUS_SESSION_BUS_ADDRESS=unix:path=$bus" notify-send -a netconfig -u "$U" -- "$T" "$B"; then n=$((n+1)); else f=$((f+1)); fi
  else
    o=$((o+1))
  fi
done
[ "$f" = 0 ] || echo "NC_FAILED=$f"
[ "$o" = 0 ] || echo "NC_OTHER_USER=$o"
echo "NC_SHOWN=$n"
''';

  /// Builds the script for [m]. Throws [StateError] when [runRoot] or a
  /// literal is not what is expected.
  static String build(NetMessage m, {String runRoot = '/run/user'}) {
    if (!runRootRe.hasMatch(runRoot) || runRoot.contains('..')) {
      throw StateError('Dossier de sessions invalide.');
    }
    final title = base64Encode(utf8.encode(m.title));
    final body = base64Encode(utf8.encode(MessageText.escapeMarkup(m.body)));
    for (final lit in [title, body, m.urgency.arg]) {
      if (!base64Re.hasMatch(lit)) throw StateError('Littéral invalide.');
    }
    return template
        .replaceFirst('@TITLE@', title)
        .replaceFirst('@BODY@', body)
        .replaceFirst('@URGENCY@', m.urgency.arg)
        .replaceFirst('@RUNROOT@', runRoot);
  }

  /// Reads the outcome of the script.
  static SendResult parse(int exitCode, String output) {
    if (output.contains('NC_NO_RUNUSER')) {
      return const SendResult(
        DeliveryStatus.failed,
        'runuser est introuvable : impossible d’ouvrir la session des '
        'utilisateurs.',
      );
    }
    if (exitCode != 0) {
      final out = output.trim();
      return SendResult(
        DeliveryStatus.failed,
        'Le script a échoué (code $exitCode)'
        '${out.isEmpty ? '' : ' : ${cleanBanner(out)}'}',
      );
    }
    if (output.contains('NC_NO_NOTIFY_SEND')) {
      return const SendResult(
        DeliveryStatus.skipped,
        'Pas d’environnement de bureau (notify-send absent).',
      );
    }
    final m = RegExp(r'NC_SHOWN=(\d+)').firstMatch(output);
    final n = m == null ? null : int.tryParse(m[1]!);
    if (n == null) {
      return const SendResult(
        DeliveryStatus.failed,
        'Réponse inattendue de l’appareil.',
      );
    }
    int marker(String name) =>
        int.tryParse(
          RegExp('$name=(\\d+)').firstMatch(output)?.group(1) ?? '',
        ) ??
        0;
    final failed = marker('NC_FAILED');
    final other = marker('NC_OTHER_USER');
    final failedText = 'notify-send a échoué dans $failed session(s)';
    final otherText =
        '$other session(s) d’autres utilisateurs : connectez-vous en root '
        'pour les atteindre';
    if (n == 0) {
      if (failed > 0) {
        return SendResult(
          DeliveryStatus.failed,
          '$failedText.${other > 0 ? ' $otherText.' : ''}',
        );
      }
      if (other > 0) return SendResult(DeliveryStatus.failed, '$otherText.');
      return const SendResult(
        DeliveryStatus.skipped,
        'Aucune session graphique ouverte.',
      );
    }
    return SendResult(
      DeliveryStatus.sent,
      'Affiché dans $n session(s) graphique(s).'
      '${failed > 0 ? ' $failedText.' : ''}'
      '${other > 0 ? ' $otherText.' : ''}',
    );
  }
}
