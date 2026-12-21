import 'package:netconfig/core/cidr.dart';
import 'package:netconfig/core/models.dart';

/// Where the effective parent of a device comes from.
enum ParentSource {
  /// The user (or a connector) set [Device.parentId] and the chain is sound.
  explicit,

  /// No usable parent: the device hangs under the router serving its subnet.
  subnetRouter,

  /// Top of the tree (router), outside every subnet, or no router at all.
  none,
}

/// True when [d] has a parent and following the parents never meets a
/// missing device or a cycle.
bool hasValidParent(Device d, Map<String, Device> byId) {
  final seen = <String>{d.id};
  var p = d.parentId;
  while (p != null) {
    if (!byId.containsKey(p) || !seen.add(p)) return false;
    p = byId[p]!.parentId;
  }
  return d.parentId != null;
}

/// Devices sorted by address, as everywhere in the tree.
List<Device> sortedByIp(List<Device> devices) =>
    [...devices]..sort((a, b) => compareIp(a.ip, b.ip));

/// Routers without a usable parent, the gateway first.
List<Device> rootRouters(List<Device> sorted, {String? gateway}) {
  final byId = {for (final d in sorted) d.id: d};
  return sorted
      .where((d) => d.kind == DeviceKind.router && !hasValidParent(d, byId))
      .toList()
    ..sort((a, b) => a.ip == gateway ? -1 : (b.ip == gateway ? 1 : 0));
}

/// The router a subnet hangs under: the root router inside its range,
/// otherwise the first root router; null when there is none.
Device? subnetRouterOf(Subnet sub, List<Device> routers) {
  final range = sub.range;
  return routers.where((r) => range?.contains(r.ip) ?? false).firstOrNull ??
      routers.firstOrNull;
}

/// For every device, its effective parent id and where it comes from.
/// Same rules as the network tree: an explicit parent wins when its chain
/// is sound; otherwise a device inside a subnet hangs under that subnet's
/// router; root routers and devices outside every subnet have none.
Map<String, (String?, ParentSource)> effectiveParents(
  List<Device> devices, {
  String? gateway,
  List<Subnet> subnets = const [],
}) {
  final sorted = sortedByIp(devices);
  final byId = {for (final d in sorted) d.id: d};
  final routers = rootRouters(sorted, gateway: gateway);
  final out = <String, (String?, ParentSource)>{};
  for (final d in sorted) {
    if (hasValidParent(d, byId)) {
      out[d.id] = (d.parentId, ParentSource.explicit);
      continue;
    }
    if (d.kind == DeviceKind.router) {
      out[d.id] = (null, ParentSource.none);
      continue;
    }
    final sub = subnets
        .where((s) => s.range?.contains(d.ip) ?? false)
        .firstOrNull;
    final router = sub == null ? null : subnetRouterOf(sub, routers);
    out[d.id] = router == null
        ? (null, ParentSource.none)
        : (router.id, ParentSource.subnetRouter);
  }
  return out;
}
