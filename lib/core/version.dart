/// Version of this build. Must equal the one in pubspec.yaml (a test checks
/// it); `tool/version_suivante.py` gives the next one.
const String appVersion = '0.1.2';

/// X.Y.Z with digits from 0 to 9 → the number XYZ, used to compare versions
/// and as build number. Returns null for anything else.
int? buildOf(String version) {
  final m = RegExp(r'^(\d)\.(\d)\.(\d)$').firstMatch(version.trim());
  if (m == null) return null;
  return int.parse('${m[1]}${m[2]}${m[3]}');
}
