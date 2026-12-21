import 'dart:math' as math;

/// Mean Earth radius (IUGG), in meters.
const earthRadiusM = 6371008.8;

/// Latitude limit of the Web Mercator projection.
const maxMercatorLat = 85.0511;

/// A point on Earth, in degrees. Only valid values can be built: finite,
/// |lat| ≤ 90 and |lon| ≤ 180.
class LatLon {
  const LatLon._(this.lat, this.lon);

  /// Null unless both values are finite and in range.
  static LatLon? tryCreate(double lat, double lon) {
    if (!lat.isFinite || !lon.isFinite) return null;
    if (lat.abs() > 90 || lon.abs() > 180) return null;
    return LatLon._(lat, lon);
  }

  final double lat;
  final double lon;

  @override
  String toString() => '${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}';
}

double _rad(double deg) => deg * math.pi / 180;
double _deg(double rad) => rad * 180 / math.pi;

/// Great-circle distance in meters.
double haversineM(LatLon a, LatLon b) {
  final dLat = _rad(b.lat - a.lat);
  final dLon = _rad(b.lon - a.lon);
  final h =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(_rad(a.lat)) *
          math.cos(_rad(b.lat)) *
          math.pow(math.sin(dLon / 2), 2);
  return 2 * earthRadiusM * math.asin(math.min(1, math.sqrt(h)));
}

/// Initial true bearing from [a] to [b], in degrees from 0 (north) to 360.
double bearingDeg(LatLon a, LatLon b) {
  final p1 = _rad(a.lat);
  final p2 = _rad(b.lat);
  final dl = _rad(b.lon - a.lon);
  final y = math.sin(dl) * math.cos(p2);
  final x =
      math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl);
  return (_deg(math.atan2(y, x)) + 360) % 360;
}

/// The point reached from [from] after [distanceM] meters on the true
/// bearing [bearing] (degrees).
LatLon destination(LatLon from, double bearing, double distanceM) {
  final d = distanceM / earthRadiusM;
  final t = _rad(bearing);
  final p1 = _rad(from.lat);
  final l1 = _rad(from.lon);
  final p2 = math.asin(
    (math.sin(p1) * math.cos(d) + math.cos(p1) * math.sin(d) * math.cos(t))
        .clamp(-1.0, 1.0),
  );
  final l2 =
      l1 +
      math.atan2(
        math.sin(t) * math.sin(d) * math.cos(p1),
        math.cos(d) - math.sin(p1) * math.sin(p2),
      );
  var lon = _deg(l2);
  lon = ((lon + 540) % 360) - 180;
  return LatLon._(_deg(p2).clamp(-90.0, 90.0), lon);
}

/// Radius in meters of the first Fresnel zone at the middle of a link of
/// [distanceM] meters at [freqMHz] MHz.
double fresnelRadiusM(double distanceM, double freqMHz) {
  final lambda = 299792458 / (freqMHz * 1e6);
  final d1 = distanceM / 2;
  return math.sqrt(lambda * d1 * d1 / distanceM);
}

/// Elevation angle in degrees to aim from an antenna at [fromAltM] to one
/// at [toAltM], [distanceM] meters away (straight line, Earth curvature
/// neglected: below 0.03° under 5 km).
double elevationDeg(double distanceM, double fromAltM, double toAltM) =>
    _deg(math.atan2(toAltM - fromAltM, distanceM));

/// Web Mercator x of [lon], from 0 (−180°) to 1 (+180°).
double mercatorX(double lon) => (lon + 180) / 360;

/// Web Mercator y of [lat], from 0 (north) to 1 (south); the latitude is
/// clamped to ±[maxMercatorLat].
double mercatorY(double lat) {
  final l = _rad(lat.clamp(-maxMercatorLat, maxMercatorLat));
  return (1 - math.log(math.tan(l) + 1 / math.cos(l)) / math.pi) / 2;
}

double lonFromX(double x) => x * 360 - 180;

double latFromY(double y) =>
    _deg(math.atan(_sinh(math.pi * (1 - 2 * y))))
        .clamp(-maxMercatorLat, maxMercatorLat);

double _sinh(double x) => (math.exp(x) - math.exp(-x)) / 2;

/// Ground meters covered by one pixel at [lat] and [zoom] (256 px tiles).
double metersPerPixel(double lat, double zoom) =>
    2 * math.pi * 6378137 * math.cos(_rad(lat)) / (256 * math.pow(2, zoom));

/// « 850 m », « 3,2 km », « 42 km » (French decimal comma).
String formatDistance(double m) {
  if (!m.isFinite) return '—';
  if (m < 10) return '${m.toStringAsFixed(1).replaceAll('.', ',')} m';
  if (m < 1000) return '${m.toStringAsFixed(0)} m';
  if (m < 10000) {
    return '${(m / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
  }
  return '${(m / 1000).toStringAsFixed(0)} km';
}

const _cardinals = [
  'N',
  'NNE',
  'NE',
  'ENE',
  'E',
  'ESE',
  'SE',
  'SSE',
  'S',
  'SSO',
  'SO',
  'OSO',
  'O',
  'ONO',
  'NO',
  'NNO',
];

/// One of the 16 French compass points for a bearing in degrees.
String cardinalFr(double deg) {
  final d = ((deg % 360) + 360) % 360;
  return _cardinals[((d / 22.5) + 0.5).floor() % 16];
}

/// « 47° NE ».
String formatBearing(double deg) {
  final d = ((deg % 360) + 360) % 360;
  final rounded = d.round() % 360;
  return '$rounded° ${cardinalFr(d)}';
}

/// Longest text [parseCoordinates] accepts.
const maxCoordinatesLength = 64;

String _coordPattern(String dec, {required bool prefix}) {
  const sign = '([+-])?';
  final n = r'(\d{1,3}(?:' + dec + r'\d+)?)';
  final m = r'(\d{1,2}(?:' + dec + r'\d+)?)';
  final dms = r'(?:\s*°(?:\s*' + m + r"\s*'(?:\s*" + m + r'\s*")?)?)?';
  final body = '$sign$n$dms';
  return prefix ? r'([NSEOW])\s*' + body : body + r'(?:\s*([NSEOW]))?';
}

final List<RegExp> _coordForms = [
  for (final prefix in [false, true])
    for (final (dec, sep) in [
      ('[.,]', r'\s*;\s*'),
      (r'\.', r'\s*,\s*'),
      ('[.,]', r'\s+'),
    ])
      RegExp(
        '^${_coordPattern(dec, prefix: prefix)}$sep'
        '${_coordPattern(dec, prefix: prefix)}\$',
      ),
];

/// One value read by [parseCoordinates], before ordering.
class _Part {
  _Part(this.value, this.letter);
  final double value;
  final String? letter;
}

_Part? _part(List<String?> g, {required bool prefix}) {
  // Groups: [letter?] sign, degrees, minutes, seconds, [letter?].
  final letter = prefix ? g[0] : g[5 - 1];
  final o = prefix ? 1 : 0;
  final sign = g[o];
  double? num(String? s) =>
      s == null ? null : double.tryParse(s.replaceAll(',', '.'));
  final deg = num(g[o + 1]);
  final min = num(g[o + 2]);
  final sec = num(g[o + 3]);
  if (deg == null) return null;
  if (min != null) {
    if (g[o + 1]!.contains(RegExp('[.,]')) || min >= 60) return null;
  }
  if (sec != null) {
    if (g[o + 2]!.contains(RegExp('[.,]')) || sec >= 60) return null;
  }
  if (letter != null && sign != null) return null;
  final v = deg + (min ?? 0) / 60 + (sec ?? 0) / 3600;
  final negative =
      sign == '-' || letter == 'S' || letter == 'O' || letter == 'W';
  return _Part(negative ? -v : v, letter);
}

/// Reads « lat, lon » typed by the user. Accepted forms (64 characters at
/// most, nothing else around):
/// - decimal with a point: `-18.9137, 47.5361`, `-18.9137 47.5361`;
/// - decimal with a comma only when the separator is a space or a
///   semicolon: `-18,9137 47,5361`, `-18,9137; 47,5361`;
/// - a single comma and no space separates two values: `18,47` → (18, 47);
///   several commas without space are refused;
/// - degrees, minutes (DDM) and seconds (DMS): `18°54'49" S 47°32'10" E`,
///   with ′ ″ ’ and non-breaking spaces accepted; minutes or seconds of 60
///   or more are refused;
/// - letters N/S/E/O/W (before or after every value) fix the order; both
///   values on the same axis are refused, as is a letter with a sign.
/// Null when the text is not understood or out of range.
LatLon? parseCoordinates(String text) {
  if (text.runes.length > maxCoordinatesLength) return null;
  final s = text
      .replaceAll(RegExp('[   ]'), ' ')
      .replaceAll(RegExp('[′’‘]'), "'")
      .replaceAll(RegExp('[″“”]'), '"')
      .replaceAll("''", '"')
      .replaceAll(RegExp('[º˚]'), '°')
      .replaceAll('−', '-')
      .trim()
      .toUpperCase();
  for (final (i, form) in _coordForms.indexed) {
    final m = form.firstMatch(s);
    if (m == null) continue;
    final prefix = i >= 3;
    final groups = [for (var k = 1; k <= m.groupCount; k++) m.group(k)];
    final a = _part(groups.sublist(0, 5), prefix: prefix);
    final b = _part(groups.sublist(5, 10), prefix: prefix);
    if (a == null || b == null) return null;
    bool isLat(String? l) => l == 'N' || l == 'S';
    bool isLon(String? l) => l == 'E' || l == 'O' || l == 'W';
    if (isLat(a.letter) && isLat(b.letter)) return null;
    if (isLon(a.letter) && isLon(b.letter)) return null;
    final swap = isLon(a.letter) || isLat(b.letter);
    return swap
        ? LatLon.tryCreate(b.value, a.value)
        : LatLon.tryCreate(a.value, b.value);
  }
  return null;
}

/// An altitude typed by the user, in meters (« 1300 », « 1 270,5 »); null
/// unless finite and between -500 and 9000.
double? parseAltitude(String text) {
  final t = text.trim().replaceAll(RegExp(r'[\s  ]'), '');
  if (t.isEmpty || t.length > 12) return null;
  final v = double.tryParse(t.replaceAll(',', '.'));
  if (v == null || !v.isFinite) return null;
  if (v < minAltitudeM || v > maxAltitudeM) return null;
  return v;
}

/// An altitude written for the input field, without rounding to whole
/// meters (« 1270,5 », « 1300 »), up to the millimeter; '' for null.
/// [parseAltitude] reads it back.
String formatAltitudeInput(double? m) {
  if (m == null || !m.isFinite) return '';
  var s = m.toStringAsFixed(3);
  s = s.replaceFirst(RegExp(r'\.?0+$'), '');
  if (s == '-0') s = '0';
  return s.replaceAll('.', ',');
}

const minAltitudeM = -500.0;
const maxAltitudeM = 9000.0;

/// Frequency of a link read from a device detail (« 5800 MHz »,
/// « 5,8 GHz »), in MHz; null unless between 100 and 100 000 MHz.
double? parseFrequencyMHz(String? text) {
  if (text == null || text.length > 24) return null;
  final m = RegExp(r'^\s*(\d{1,6}(?:[.,]\d{1,3})?)\s*(MHZ|GHZ)?\s*$')
      .firstMatch(text.toUpperCase());
  if (m == null) return null;
  var v = double.parse(m.group(1)!.replaceAll(',', '.'));
  if (m.group(2) == 'GHZ') v *= 1000;
  if (v < 100 || v > 100000) return null;
  return v;
}
