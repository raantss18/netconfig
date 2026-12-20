/// IPv4 CIDR arithmetic used for subnet management.
class Cidr {
  const Cidr(this.network, this.prefix);

  final int network;
  final int prefix;

  static int? ipToInt(String ip) {
    final parts = ip.trim().split('.');
    if (parts.length != 4) return null;
    var value = 0;
    for (final part in parts) {
      final n = int.tryParse(part);
      if (n == null || n < 0 || n > 255) return null;
      value = (value << 8) | n;
    }
    return value;
  }

  static String intToIp(int v) =>
      '${(v >> 24) & 255}.${(v >> 16) & 255}.${(v >> 8) & 255}.${v & 255}';

  static int maskOf(int prefix) =>
      prefix == 0 ? 0 : (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF;

  /// Parses `a.b.c.d/n`. The address is normalised to its network address.
  static Cidr? tryParse(String text) {
    final parts = text.trim().split('/');
    if (parts.length != 2) return null;
    final ip = ipToInt(parts[0]);
    final prefix = int.tryParse(parts[1]);
    if (ip == null || prefix == null || prefix < 0 || prefix > 32) return null;
    return Cidr(ip & maskOf(prefix), prefix);
  }

  int get mask => maskOf(prefix);
  int get broadcast => network | (~mask & 0xFFFFFFFF);
  String get netmask => intToIp(mask);

  /// Number of usable host addresses.
  int get hostCount {
    if (prefix >= 31) return prefix == 32 ? 1 : 2;
    return (1 << (32 - prefix)) - 2;
  }

  int get firstHost => prefix >= 31 ? network : network + 1;
  int get lastHost => prefix >= 31 ? broadcast : broadcast - 1;

  bool contains(String ip) {
    final v = ipToInt(ip);
    return v != null && (v & mask) == network;
  }

  bool overlaps(Cidr other) {
    final p = prefix < other.prefix ? prefix : other.prefix;
    final m = maskOf(p);
    return (network & m) == (other.network & m);
  }

  Iterable<String> hosts() sync* {
    for (var v = firstHost; v <= lastHost; v++) {
      yield intToIp(v);
    }
  }

  @override
  String toString() => '${intToIp(network)}/$prefix';
}

int compareIp(String a, String b) =>
    (Cidr.ipToInt(a) ?? 0).compareTo(Cidr.ipToInt(b) ?? 0);
