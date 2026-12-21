import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/geo.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/store.dart';

LatLon ll(double lat, double lon) => LatLon.tryCreate(lat, lon)!;

void expectAt(LatLon? p, double lat, double lon, {double tol = 1e-6}) {
  expect(p, isNotNull);
  expect(p!.lat, closeTo(lat, tol));
  expect(p.lon, closeTo(lon, tol));
}

void main() {
  group('LatLon', () {
    test('accepts the full range and refuses the rest', () {
      expect(LatLon.tryCreate(90, 180), isNotNull);
      expect(LatLon.tryCreate(-90, -180), isNotNull);
      expect(LatLon.tryCreate(90.0001, 0), isNull);
      expect(LatLon.tryCreate(0, 180.0001), isNull);
      expect(LatLon.tryCreate(double.nan, 0), isNull);
      expect(LatLon.tryCreate(0, double.infinity), isNull);
    });
  });

  group('distances and bearings', () {
    test('1° along the equator', () {
      expect(haversineM(ll(0, 0), ll(0, 1)), closeTo(111195, 5));
    });

    test('Paris – London', () {
      final d = haversineM(ll(48.8566, 2.3522), ll(51.5074, -0.1278));
      expect(d, closeTo(343500, 1500));
    });

    test('same point and antipodes', () {
      expect(haversineM(ll(-18.9, 47.5), ll(-18.9, 47.5)), 0);
      expect(
        haversineM(ll(10, 20), ll(-10, -160)),
        closeTo(math.pi * earthRadiusM, 1),
      );
    });

    test('bearings N, E, S, O and the way back', () {
      expect(bearingDeg(ll(0, 0), ll(1, 0)), closeTo(0, 1e-9));
      expect(bearingDeg(ll(0, 0), ll(0, 1)), closeTo(90, 1e-9));
      expect(bearingDeg(ll(1, 0), ll(0, 0)), closeTo(180, 1e-9));
      expect(bearingDeg(ll(0, 1), ll(0, 0)), closeTo(270, 1e-9));
      final a = ll(-18.912, 47.537);
      final b = ll(-18.925509, 47.563862);
      final back = bearingDeg(b, a);
      expect((back - bearingDeg(a, b) - 180).abs(), lessThan(0.05));
    });

    test('destination round trip', () {
      final a = ll(-18.9137, 47.5361);
      final b = destination(a, 123, 4500);
      expect(haversineM(a, b), closeTo(4500, 0.01));
      expect(bearingDeg(a, b), closeTo(123, 1e-6));
      final c = destination(ll(0, 179.99), 90, 5000);
      expect(c.lon, lessThan(-179.9));
    });

    test('Fresnel radius at 5800 MHz', () {
      expect(fresnelRadiusM(5000, 5800), closeTo(8.04, 0.01));
      expect(fresnelRadiusM(3200, 5800), closeTo(6.43, 0.01));
    });

    test('elevation', () {
      expect(elevationDeg(1000, 0, 1000), closeTo(45, 1e-9));
      expect(elevationDeg(3200, 1300, 1270), closeTo(-0.537, 0.001));
      expect(elevationDeg(100, 50, 50), 0);
    });
  });

  group('Mercator', () {
    test('round trip and clamping', () {
      for (final lat in [-85.0, -18.9137, 0.0, 45.0, 85.0]) {
        expect(latFromY(mercatorY(lat)), closeTo(lat, 1e-9));
      }
      for (final lon in [-180.0, -47.5, 0.0, 47.5361, 180.0]) {
        expect(lonFromX(mercatorX(lon)), closeTo(lon, 1e-9));
      }
      expect(mercatorY(90), mercatorY(maxMercatorLat));
      expect(mercatorY(-90), mercatorY(-maxMercatorLat));
      expect(mercatorY(0), closeTo(0.5, 1e-12));
      expect(latFromY(-1), maxMercatorLat);
    });

    test('meters per pixel', () {
      expect(metersPerPixel(0, 0), closeTo(156543.03, 0.01));
      expect(metersPerPixel(60, 1), closeTo(156543.03 / 4, 0.01));
    });
  });

  group('formats', () {
    test('distance with a French decimal comma', () {
      expect(formatDistance(6.43), '6,4 m');
      expect(formatDistance(850), '850 m');
      expect(formatDistance(3200), '3,2 km');
      expect(formatDistance(42400), '42 km');
      expect(formatDistance(double.nan), '—');
    });

    test('16 compass points and bearings', () {
      expect(cardinalFr(0), 'N');
      expect(cardinalFr(359), 'N');
      expect(cardinalFr(22.5), 'NNE');
      expect(cardinalFr(90), 'E');
      expect(cardinalFr(202.5), 'SSO');
      expect(cardinalFr(270), 'O');
      expect(cardinalFr(-45), 'NO');
      expect(formatBearing(118.2), '118° ESE');
      expect(formatBearing(359.7), '0° N');
    });
  });

  group('parseCoordinates', () {
    test('decimal with a point', () {
      expectAt(parseCoordinates('-18.9137, 47.5361'), -18.9137, 47.5361);
      expectAt(parseCoordinates('-18.9137 47.5361'), -18.9137, 47.5361);
      expectAt(parseCoordinates('  +18.5,-47.25 '), 18.5, -47.25);
    });

    test('decimal comma with a space or a semicolon', () {
      expectAt(parseCoordinates('-18,9137 47,5361'), -18.9137, 47.5361);
      expectAt(parseCoordinates('-18,9137; 47,5361'), -18.9137, 47.5361);
      expectAt(parseCoordinates('-18,9137;47,5361'), -18.9137, 47.5361);
    });

    test('one comma without space separates; several are refused', () {
      expectAt(parseCoordinates('18,47'), 18, 47);
      expect(parseCoordinates('-18,9137,47,5361'), isNull);
      expect(parseCoordinates('18,5,47'), isNull);
    });

    test('DMS, DDM, primes and non-breaking spaces', () {
      expectAt(
        parseCoordinates('18°54\'49" S 47°32\'10" E'),
        -(18 + 54 / 60 + 49 / 3600),
        47 + 32 / 60 + 10 / 3600,
      );
      expectAt(
        parseCoordinates("18°54.82' S, 47°32.17' E"),
        -(18 + 54.82 / 60),
        47 + 32.17 / 60,
      );
      expectAt(
        parseCoordinates('18°54′49″ S 47°32′10″ E'),
        -(18 + 54 / 60 + 49 / 3600),
        47 + 32 / 60 + 10 / 3600,
      );
      expectAt(
        parseCoordinates('18°54’49,5" S 47°32’10" E'),
        -(18 + 54 / 60 + 49.5 / 3600),
        47 + 32 / 60 + 10 / 3600,
      );
      expectAt(parseCoordinates('-18.9 47.5'), -18.9, 47.5);
      expectAt(parseCoordinates('-18.9 47.5'), -18.9, 47.5);
    });

    test('letters fix the order; O is west', () {
      expectAt(parseCoordinates('47.5 E 18.9 S'), -18.9, 47.5);
      expectAt(parseCoordinates('S 18.9 E 47.5'), -18.9, 47.5);
      expectAt(parseCoordinates('48.85 N 2.35 O'), 48.85, -2.35);
      expectAt(parseCoordinates('48.85 N 2.35 W'), 48.85, -2.35);
      expectAt(parseCoordinates('18.9 s 47.5 e'), -18.9, 47.5);
    });

    test('refusals', () {
      expect(parseCoordinates("18°60' S 47 E"), isNull);
      expect(parseCoordinates('18°54\'60" S 47 E'), isNull);
      expect(parseCoordinates("18.5°30' S 47 E"), isNull);
      expect(parseCoordinates('18 N 47 S'), isNull);
      expect(parseCoordinates('18 E 47 O'), isNull);
      expect(parseCoordinates('S -18 E 47'), isNull);
      expect(parseCoordinates('91 0'), isNull);
      expect(parseCoordinates('0 181'), isNull);
      expect(parseCoordinates('NaN NaN'), isNull);
      expect(parseCoordinates('1e400 1'), isNull);
      expect(parseCoordinates('-18.9; rm -rf /'), isNull);
      expect(parseCoordinates('-18.9'), isNull);
      expect(parseCoordinates(''), isNull);
      expect(parseCoordinates('abc'), isNull);
      // 65 characters, otherwise valid.
      const long =
          '-18.9137000000000000000000000, 47.5361000000000000000000000000000';
      expect(long.length, 65);
      expect(parseCoordinates(long), isNull);
      expect(parseCoordinates(long.substring(1)), isNotNull);
    });
  });

  group('parseAltitude', () {
    test('formatAltitudeInput keeps decimals and reads back', () {
      expect(formatAltitudeInput(null), '');
      expect(formatAltitudeInput(1300), '1300');
      expect(formatAltitudeInput(1270.5), '1270,5');
      expect(formatAltitudeInput(-12.25), '-12,25');
      expect(formatAltitudeInput(-0.0001), '0');
      for (final v in [1270.5, -499.875, 9000.0, 0.001]) {
        expect(parseAltitude(formatAltitudeInput(v)), v);
      }
    });

    test('accepts finite values in range', () {
      expect(parseAltitude('1300'), 1300);
      expect(parseAltitude(' 1 270,5 '), 1270.5);
      expect(parseAltitude('-500'), -500);
      expect(parseAltitude('9000'), 9000);
    });

    test('refuses NaN, infinities, out of range and garbage', () {
      expect(parseAltitude('NaN'), isNull);
      expect(parseAltitude('Infinity'), isNull);
      expect(parseAltitude('-Infinity'), isNull);
      expect(parseAltitude('1e400'), isNull);
      expect(parseAltitude('-501'), isNull);
      expect(parseAltitude('9001'), isNull);
      expect(parseAltitude(''), isNull);
      expect(parseAltitude('12 m'), isNull);
      expect(parseAltitude('1234567890123'), isNull);
    });
  });

  group('parseFrequencyMHz', () {
    test('MHz, GHz and range', () {
      expect(parseFrequencyMHz('5800 MHz'), 5800);
      expect(parseFrequencyMHz('5,8 GHz'), 5800);
      expect(parseFrequencyMHz('2412'), 2412);
      expect(parseFrequencyMHz('99 MHz'), isNull);
      expect(parseFrequencyMHz('100001 MHz'), isNull);
      expect(parseFrequencyMHz('canal 36'), isNull);
      expect(parseFrequencyMHz(null), isNull);
    });
  });

  group('GeoPos and Device JSON', () {
    Map<String, dynamic> deviceJson([Object? pos]) => {
      'id': 'aa000001',
      'ip': '192.168.1.9',
      'pos': ?pos,
    };

    test('a device without pos has no position, and writes none', () {
      final d = Device.fromJson(deviceJson());
      expect(d.position, isNull);
      expect(d.toJson().containsKey('pos'), isFalse);
    });

    test('round trip', () {
      final p = GeoPos.tryCreate(
        -18.912,
        47.537,
        altM: 1300,
        accuracyM: 12,
        source: PositionSource.gps,
        sketch: true,
        updated: DateTime.utc(2026, 12, 1, 10),
      )!;
      final d = Device(id: 'aa000001', ip: '10.0.0.1', position: p);
      final back = Device.fromJson(
        jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>,
      ).position!;
      expect(back.at.lat, -18.912);
      expect(back.at.lon, 47.537);
      expect(back.altM, 1300);
      expect(back.accuracyM, 12);
      expect(back.source, PositionSource.gps);
      expect(back.sketch, isTrue);
      expect(back.updated, DateTime.utc(2026, 12, 1, 10));
    });

    test('invalid pos gives null without throwing', () {
      const ok = {'lat': -18.9, 'lon': 47.5, 'src': 'manual'};
      expect(GeoPos.tryFromJson(ok), isNotNull);
      for (final bad in <Object?>[
        'x',
        42,
        [1, 2],
        {...ok, 'lat': 200},
        {...ok, 'lon': -181},
        {...ok, 'lat': '18'},
        {...ok, 'src': 'estimated'},
        {...ok, 'src': 'satellite'},
        {'lat': -18.9, 'lon': 47.5},
        {...ok, 'alt': double.nan},
        {...ok, 'alt': 9001},
        {...ok, 'alt': '1300'},
        {...ok, 'acc': -1},
        {...ok, 'acc': double.infinity},
        {...ok, 'sketch': 'oui'},
      ]) {
        expect(GeoPos.tryFromJson(bad), isNull, reason: '$bad');
        expect(Device.fromJson(deviceJson(bad)).position, isNull);
      }
    });

    test('GeoPos.tryCreate validates altitude and accuracy', () {
      expect(GeoPos.tryCreate(0, 0, altM: double.nan), isNull);
      expect(GeoPos.tryCreate(0, 0, altM: -501), isNull);
      expect(GeoPos.tryCreate(0, 0, accuracyM: -0.1), isNull);
      expect(GeoPos.tryCreate(0, 0, accuracyM: double.nan), isNull);
      expect(GeoPos.tryCreate(91, 0), isNull);
      expect(GeoPos.tryCreate(0, 0, altM: 9000, accuracyM: 0), isNotNull);
    });

    test('the 0.1.1 state.json loads without position nor .corrompu', () async {
      final dir = Directory.systemTemp.createTempSync('netconfig_geo_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('test/fixtures/state_v011.json').copySync('${dir.path}/state.json');
      final d = await Store(dir).load();
      expect(d.devices, isNotEmpty);
      expect(d.devices.every((x) => x.position == null), isTrue);
      expect(File('${dir.path}/state.json.corrompu').existsSync(), isFalse);
    });
  });
}
