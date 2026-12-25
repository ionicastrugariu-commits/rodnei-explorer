import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:rodnei_explorer/geo.dart';
import 'package:rodnei_explorer/gpx.dart';
import 'package:rodnei_explorer/map_data.dart';
import 'package:rodnei_explorer/navigator_model.dart';
import 'package:rodnei_explorer/off_route.dart';
import 'package:rodnei_explorer/route_planner.dart';
import 'package:rodnei_explorer/track_store.dart';

TrailEdge edge(int a, int b, List<LatLng> points, {bool winter = false}) =>
    TrailEdge(a: a, b: b, kind: TrailKind.path, points: points, winter: winter);

Position position(LatLng p, {double accuracy = 5}) => Position(
  latitude: p.latitude,
  longitude: p.longitude,
  timestamp: DateTime(2026, 7, 1, 10),
  accuracy: accuracy,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MapData data;
  setUpAll(() async => data = await MapData.load(rootBundle));

  group('datele hărții', () {
    test('acoperă toată zona cu dale', () {
      expect(data.tiles.length, greaterThan(700));
    });

    // Modelul de 30 m rotunjește vârfurile ascuțite cu până la 45 m.
    test('dau altitudini apropiate de cele oficiale', () {
      for (final (name, height) in [
        ('Pietrosul Rodnei', 2303),
        ('Ineu', 2279),
      ]) {
        final peak = data.pois.firstWhere((p) => p.name == name);
        expect(
          data.terrain.elevation(peak.point),
          closeTo(height, 50),
          reason: name,
        );
      }
      expect(data.terrain.elevation(const LatLng(45, 25)), isNull);
    });

    test('conțin Refugiul La Cărți', () {
      final huts = data.pois.where((p) => p.kind == PoiKind.hut);
      expect(huts.map((p) => p.name), contains('Refugiul La Cărți'));
    });
  });

  group('calculul rutei', () {
    const a = LatLng(47.5, 24.5);
    const b = LatLng(47.5, 24.51);
    const c = LatLng(47.51, 24.51);

    test('leagă porțiunile și respectă sensul', () {
      final planner = RoutePlanner([
        edge(0, 1, [a, b]),
        edge(2, 1, [c, b]),
      ], 3);
      final there = planner.plan(a, c)!.points;
      expect(there, [a, b, c]);
      expect(planner.plan(c, a)!.points, [c, b, a]);
    });

    test('merge între două puncte de pe aceeași porțiune', () {
      final planner = RoutePlanner([
        edge(0, 1, [a, b, c]),
      ], 2);
      const p = LatLng(47.5, 24.505);
      const q = LatLng(47.505, 24.51);
      final direct = pathLength([p, b, q]);
      expect(pathLength(planner.plan(p, q)!.points), closeTo(direct, 1));
      final back = planner.plan(q, p)!.points;
      expect(pathLength(back), closeTo(direct, 1));
      expect(distanceBetween(back.first, q), lessThan(1));
    });

    test('ocolește traseele de iarnă', () {
      final planner = RoutePlanner([
        edge(0, 1, [a, c], winter: true),
        edge(0, 2, [a, b]),
        edge(2, 1, [b, c]),
      ], 3);
      expect(planner.plan(a, c)!.points, contains(b));
    });

    test('nu inventează legături', () {
      final planner = RoutePlanner([
        edge(0, 1, [a, b]),
        edge(2, 3, [const LatLng(47.6, 24.9), const LatLng(47.61, 24.9)]),
      ], 4);
      expect(planner.plan(a, const LatLng(47.6, 24.9)), isNull);
      expect(planner.plan(a, const LatLng(47.69, 25.07)), isNull);
    });

    test('urcă din Borșa pe Pietrosul Rodnei', () {
      final planner = RoutePlanner(data.edges, data.nodeCount);
      final peak = data.pois.firstWhere((p) => p.name == 'Pietrosul Rodnei');
      final route = planner.plan(const LatLng(47.6536, 24.6625), peak.point)!;
      final stats = PathStats.of(route.points, data.terrain);
      printOnFailure('${stats.distance} ${stats.ascent} ${stats.walkingTime}');
      expect(route.endGap, lessThan(100));
      expect(stats.distance, inInclusiveRange(7000, 16000));
      expect(stats.ascent, inInclusiveRange(1450, 1900));
      // Traseul trebuie să fie continuu.
      for (var i = 1; i < route.points.length; i++) {
        expect(
          distanceBetween(route.points[i - 1], route.points[i]),
          lessThan(1500),
        );
      }
    });
  });

  test('timpul de mers urmează DIN 33466', () {
    const stats = PathStats(8000, 600, 0);
    expect(stats.walkingTime, const Duration(hours: 3));
  });

  group('alerta de abatere', () {
    final t = DateTime(2026);

    test('ignoră un singur salt al GPS-ului', () {
      final d = OffRouteDetector();
      expect(d.update(distance: 200, accuracy: 5, now: t), isFalse);
      expect(d.update(distance: 5, accuracy: 5, now: t), isFalse);
      expect(d.update(distance: 200, accuracy: 5, now: t), isFalse);
      expect(d.isOff, isFalse);
    });

    test('anunță la a doua citire, apoi repetă rar', () {
      final d = OffRouteDetector()..update(distance: 90, accuracy: 5, now: t);
      bool at(int s) =>
          d.update(distance: 90, accuracy: 5, now: t.add(Duration(seconds: s)));
      expect(at(3), isTrue);
      expect(d.isOff, isTrue);
      expect(at(60), isFalse);
      expect(at(130), isTrue);
    });

    test('ține cont de precizia slabă', () {
      final d = OffRouteDetector();
      for (var i = 0; i < 5; i++) {
        expect(d.update(distance: 80, accuracy: 60, now: t), isFalse);
      }
    });
  });

  group('GPX', () {
    test('se citește la fel cum s-a scris', () {
      final time = DateTime.utc(2026, 7, 1, 9, 30);
      final text = buildGpx(
        GpxTrack('Șa & vârf <1>', [
          TrackPoint(const LatLng(47.5, 24.6), elevation: 1800, time: time),
          const TrackPoint(LatLng(47.6, 24.7)),
        ]),
      );
      final track = parseGpx(text);
      expect(track.name, 'Șa & vârf <1>');
      expect(track.points.first.point, const LatLng(47.5, 24.6));
      expect(track.points.first.elevation, 1800);
      expect(track.points.first.time, time);
      expect(track.points.last.elevation, isNull);
    });

    test('acceptă rute și refuză fișiere fără traseu', () {
      final rte = parseGpx(
        '<gpx><rte><name>R</name><rtept lat="47.5" lon="24.6"/>'
        '<rtept lat="47.6" lon="24.6"/></rte></gpx>',
      );
      expect(rte.points, hasLength(2));
      expect(() => parseGpx('<gpx/>'), throwsFormatException);
      expect(() => parseGpx('nu e xml <'), throwsFormatException);
    });
  });

  group('înregistrarea', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('rodnei'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('se recuperează după oprire, chiar cu ultima linie trunchiată', () {
      final store = TrackStore(dir)
        ..append(const TrackPoint(LatLng(47.5, 24.6), elevation: 1500))
        ..append(const TrackPoint(LatLng(47.51, 24.6)));
      File('${dir.path}/in_curs.jsonl')
          .writeAsStringSync('[47.5', mode: FileMode.append);
      expect(store.readActive(), hasLength(2));
      final model = NavigatorModel(data.terrain, store);
      expect(model.hasUnfinished, isTrue);
    });

    test('salvează un GPX care se poate reciti', () async {
      final store = TrackStore(dir);
      const track = GpxTrack('T', [
        TrackPoint(LatLng(47.5, 24.6)),
        TrackPoint(LatLng(47.51, 24.6)),
      ]);
      await store.save(track, DateTime(2026, 7, 1, 8, 5));
      expect(store.list(), hasLength(1));
      expect(
        parseGpx(store.list().single.readAsStringSync()).points,
        hasLength(2),
      );
    });

    test('urmărește traseul și semnalează abaterea', () async {
      final model = NavigatorModel(data.terrain, TrackStore(null));
      const a = LatLng(47.55, 24.60);
      const b = LatLng(47.55, 24.62);
      model.onPosition(position(a));
      // Canalele native lipsesc în teste; follow raportează asta în `problem`.
      await model.follow(FollowedRoute('T', const [a, b], data.terrain));
      expect(model.remaining, closeTo(distanceBetween(a, b), 1));
      model.onPosition(position(const LatLng(47.55, 24.61)));
      expect(model.remaining, closeTo(distanceBetween(a, b) / 2, 2));
      const lost = LatLng(47.553, 24.61);
      model.onPosition(position(lost));
      expect(model.offRoute, isFalse);
      model.onPosition(position(lost));
      expect(model.offRoute, isTrue);
      expect(model.routeDistance, closeTo(333, 5));
    });
  });

  test('terenul se citește corect la margini', () {
    final bytes = ByteData(32 + 8)
      ..setInt32(0, 2, Endian.little)
      ..setInt32(4, 2, Endian.little)
      ..setFloat64(8, 24, Endian.little)
      ..setFloat64(16, 48, Endian.little)
      ..setFloat64(24, 1, Endian.little)
      ..setInt16(32, 0, Endian.little)
      ..setInt16(34, 100, Endian.little)
      ..setInt16(36, 200, Endian.little)
      ..setInt16(38, 300, Endian.little);
    final terrain = Terrain(bytes);
    expect(terrain.elevation(const LatLng(48, 24)), 0);
    expect(terrain.elevation(const LatLng(47, 25)), 300);
    expect(terrain.elevation(const LatLng(47.5, 24.5)), 150);
  });
}
