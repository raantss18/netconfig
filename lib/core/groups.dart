/// Device groups: validation, filtering and sorting rules, without Flutter.
library;

import 'dart:math';

import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/text.dart';

/// Longest group name, in code points.
const maxGroupNameLength = 40;

/// Longest group notes, in code points.
const maxGroupNotesLength = 200;

/// Most groups kept; more are dropped at load time and refused on creation.
const maxGroups = 100;

/// Number of colors a group can take ([DeviceGroup.colorIndex]).
const groupColorCount = 8;

/// Key of the « Sans groupe » entry of a group filter.
const noGroupKey = '_none';

/// Group ids: 8 lowercase hex digits, as made by `newId()`.
final groupIdPattern = RegExp(r'^[0-9a-f]{8}$');

/// A fresh id: 8 lowercase hex digits from [Random.secure].
String newId() {
  final r = Random.secure();
  return List.generate(8, (_) => r.nextInt(16).toRadixString(16)).join();
}

/// A group name on one line, without control or invisible characters.
String cleanGroupName(String s) => cleanUserText(s);

/// Group notes, several lines allowed, at most [maxGroupNotesLength].
String cleanGroupNotes(String s) =>
    truncateRunes(cleanUserText(s, multiline: true), maxGroupNotesLength);

/// Error message for [name] (cleaned first), or null when it is valid.
/// The comparison with the other [groups] ignores case; the group being
/// renamed ([selfId]) does not count as a duplicate.
String? validateGroupName(
  String name,
  List<DeviceGroup> groups, {
  String? selfId,
}) {
  final n = cleanGroupName(name);
  if (n.isEmpty) return 'Donnez un nom au groupe.';
  if (runeLength(n) > maxGroupNameLength) {
    return 'Au plus $maxGroupNameLength caractères.';
  }
  final lower = n.toLowerCase();
  if (groups.any((g) => g.id != selfId && g.name.toLowerCase() == lower)) {
    return 'Un groupe porte déjà ce nom.';
  }
  return null;
}

/// Error message when no group can be added to [count] existing ones.
String? validateGroupCount(int count) =>
    count >= maxGroups ? 'Au plus $maxGroups groupes.' : null;

/// Groups containing [d], sorted by name.
List<DeviceGroup> groupsContaining(Device d, List<DeviceGroup> groups) =>
    sortedGroups(groups.where((g) => g.contains(d.id)).toList());

const _accents = 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿ';
const _plain = 'aaaaaaceeeeiiiinooooouuuuyy';

/// Sort key of a name: lower case, common Latin accents removed, so that
/// « Équipements » comes before « Famille ».
String nameSortKey(String s) {
  final b = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    final c = String.fromCharCode(r);
    final i = _accents.indexOf(c);
    b.write(i < 0 ? c : _plain[i]);
  }
  return b.toString();
}

/// [groups] sorted by name, case and accents ignored.
List<DeviceGroup> sortedGroups(List<DeviceGroup> groups) =>
    [...groups]..sort((a, b) {
      final k = nameSortKey(a.name).compareTo(nameSortKey(b.name));
      return k != 0 ? k : a.name.compareTo(b.name);
    });

/// True when [d] passes the group [filter]: an empty filter lets every
/// device through; otherwise [d] must belong to one of the selected groups,
/// or to no group at all when [noGroupKey] is selected.
bool matchesGroupFilter(
  Device d,
  Set<String> filter,
  List<DeviceGroup> groups,
) {
  if (filter.isEmpty) return true;
  final mine = groups.where((g) => g.contains(d.id));
  if (mine.isEmpty) return filter.contains(noGroupKey);
  return mine.any((g) => filter.contains(g.id));
}

/// One section per group (sorted by name), with its members among
/// [devices] sorted by address, then a null section « Sans groupe » for the
/// devices in no group, omitted when empty. A device in two groups appears
/// in both sections.
List<(DeviceGroup?, List<Device>)> groupSections(
  List<Device> devices,
  List<DeviceGroup> groups,
) {
  final sorted = [...devices]..sort((a, b) => compareIp(a.ip, b.ip));
  final out = <(DeviceGroup?, List<Device>)>[
    for (final g in sortedGroups(groups))
      (g, sorted.where((d) => g.contains(d.id)).toList()),
  ];
  final loose = sorted
      .where((d) => !groups.any((g) => g.contains(d.id)))
      .toList();
  if (loose.isNotEmpty) out.add((null, loose));
  return out;
}

/// Subnets holding at least one member of [g], in the order of [subnets],
/// each once.
List<Subnet> subnetsOfGroup(
  DeviceGroup g,
  List<Device> devices,
  List<Subnet> subnets,
) {
  final ips = [
    for (final d in devices)
      if (g.contains(d.id)) d.ip,
  ];
  return subnets
      .where((s) => ips.any((ip) => s.range?.contains(ip) ?? false))
      .toList();
}

/// Makes loaded groups consistent: at most [maxGroups], each id once (the
/// first wins), members limited to [deviceIds], and a group whose name is
/// empty or already taken renamed « Groupe `id` » (numbered if that is
/// taken too), so names stay unique.
List<DeviceGroup> pruneGroups(
  List<DeviceGroup> groups,
  Iterable<String> deviceIds,
) {
  final known = deviceIds.toSet();
  final seen = <String>{};
  final out = <DeviceGroup>[];
  for (final g in groups) {
    if (out.length >= maxGroups) break;
    if (!seen.add(g.id)) continue;
    g.memberIds.retainWhere(known.contains);
    if (validateGroupName(g.name, out, selfId: g.id) != null) {
      // « Groupe `id` » may itself be taken by an earlier group: add a
      // number until the name is free.
      var name = 'Groupe ${g.id}';
      for (var k = 2; validateGroupName(name, out, selfId: g.id) != null; k++) {
        name = 'Groupe ${g.id} ($k)';
      }
      g.name = name;
    }
    out.add(g);
  }
  return out;
}
