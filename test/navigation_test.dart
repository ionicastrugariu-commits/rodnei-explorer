import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:idb_shim/idb_client_memory.dart';
import 'package:latlong2/latlong.dart';
import 'package:rodnei_explorer/device.dart';
import 'package:rodnei_explorer/geo.dart';
import 'package:rodnei_explorer/gpx.dart';
import 'package:rodnei_explorer/map_data.dart';
import 'package:rodnei_explorer/navigator_model.dart';
import 'package:rodnei_explorer/off_route.dart';
import 'package:rodnei_explorer/route_planner.dart';
import 'package:rodnei_explorer/track_store.dart';
import 'package:rodnei_explorer/track_store_file.dart';
import 'package:rodnei_explorer/track_store_idb.dart';

TrailEdge edge(int a, int b, List<LatLng> points, {bool winter = false}) =>
    TrailEdge(a: a, b: b, kind: TrailKind.path, points: points, winter: winter);

class FakeDevice extends Device {
  final alerts = <String>[];
  bool awake = false;

  @override
  bool get worksInBackground => false;
  @override
  final offline = ValueNotifier<OfflineState>(const OfflineReady());
  @override
  Stream<double> get headings => const Stream.empty();
  @override
  LocationSettings locationSettings({
    required bool recording,
    required bool following,
  }) => const LocationSettings();
  @override
  Future<void> prepareAlerts() async {}
  @override
  Future<void> alert(String title, String body) async => alerts.add(body);
  @override
  void keepAwake(bool on) => awake = on;
}

Position position(LatLng p, {double accuracy = 5, int second = 0}) => Position(
  latitude: p.latitude,
  longitude: p.longitude,
  timestamp: DateTime(2026, 7, 1, 10, 0, second),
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

    test('dau fiecărei dale un buffer propriu, cerut de Safari', () {
      final bytes = data.tiles.tile(10, 582, 357)!.bytes;
      expect(bytes.buffer.lengthInBytes, bytes.length);
      expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WEBP');
      expect(data.tiles.tile(10, 0, 0), isNull);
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

  for (final web in [false, true]) {
    group(web ? 'stocarea web' : 'stocarea în fișiere', () {
      late Directory dir;
      late TrackStore store;
      setUp(() async {
        dir = Directory.systemTemp.createTempSync('rodnei');
        store = web
            ? await IdbTrackStore.open(newIdbFactoryMemory())
            : FileTrackStore(dir);
      });
      tearDown(() => dir.deleteSync(recursive: true));

      test('păstrează punctele înregistrării în curs, în ordine', () async {
        final time = DateTime(2026, 7, 1, 9);
        await store.append(
          TrackPoint(const LatLng(47.5, 24.6), elevation: 1500, time: time),
        );
        await store.append(const TrackPoint(LatLng(47.51, 24.6)));
        final points = await store.readActive();
        expect(points.map((p) => p.point.latitude), [47.5, 47.51]);
        expect(points.first.elevation, 1500);
        expect(points.first.time, time);
        expect(points.last.elevation, isNull);
        await store.clearActive();
        expect(await store.readActive(), isEmpty);
      });

      test('salvează, listează și șterge trasee', () async {
        const track = GpxTrack('T', [
          TrackPoint(LatLng(47.5, 24.6)),
          TrackPoint(LatLng(47.51, 24.6)),
        ]);
        await store.save(track, DateTime(2026, 7, 1, 8, 5));
        await store.save(track, DateTime(2026, 7, 2, 8, 5));
        expect(await store.list(), [
          '2026-07-02_08-05-00',
          '2026-07-01_08-05-00',
        ]);
        final text = await store.read('2026-07-01_08-05-00');
        expect(parseGpx(text).points, hasLength(2));
        await store.delete('2026-07-01_08-05-00');
        expect(await store.list(), ['2026-07-02_08-05-00']);
      });
    });
  }

  group('navigația', () {
    const a = LatLng(47.55, 24.60);
    const b = LatLng(47.55, 24.62);
    late TrackStore store;
    late FakeDevice device;
    setUp(() async {
      store = await IdbTrackStore.open(newIdbFactoryMemory());
      device = FakeDevice();
    });

    test(
      'recuperează înregistrarea, chiar cu ultima linie trunchiată',
      () async {
        final dir = Directory.systemTemp.createTempSync('rodnei');
        addTearDown(() => dir.deleteSync(recursive: true));
        final files = FileTrackStore(dir);
        await files.append(const TrackPoint(a));
        await files.append(const TrackPoint(b));
        File('${dir.path}/in_curs.jsonl')
            .writeAsStringSync('[47.5', mode: FileMode.append);
        final model = await NavigatorModel.open(data.terrain, files, device);
        expect(model.hasUnfinished, isTrue);
        expect(model.recorded, hasLength(2));
      },
    );

    test('urmărește traseul și semnalează abaterea', () async {
      final model = NavigatorModel(data.terrain, store, device);
      model.onPosition(position(a));
      // Canalul GPS lipsește în teste; `start` raportează asta în `problem`.
      await model.follow(FollowedRoute('T', const [a, b], data.terrain));
      expect(device.awake, isTrue);
      expect(model.remaining, closeTo(distanceBetween(a, b), 1));
      model.onPosition(position(const LatLng(47.55, 24.61)));
      expect(model.remaining, closeTo(distanceBetween(a, b) / 2, 2));
      const lost = LatLng(47.553, 24.61);
      model.onPosition(position(lost));
      expect(model.offRoute, isFalse);
      expect(device.alerts, isEmpty);
      model.onPosition(position(lost));
      expect(model.offRoute, isTrue);
      expect(device.alerts, hasLength(1));
      expect(model.routeDistance, closeTo(333, 5));
      await model.stopFollowing();
      expect(device.awake, isFalse);
    });

    test('înregistrează, anunță pauzele și salvează', () async {
      final model = NavigatorModel(data.terrain, store, device);
      await model.startRecording();
      model.onPosition(position(a));
      model.onPosition(position(const LatLng(47.55, 24.605), second: 30));
      expect(model.takeGap(), isNull);
      // Citire imprecisă: nu intră în traseu.
      model.onPosition(position(b, accuracy: 90, second: 40));
      expect(model.recorded, hasLength(2));
      model.onPosition(position(b, second: 240));
      expect(model.takeGap(), const Duration(seconds: 200));
      expect(model.takeGap(), isNull);
      expect(await model.stopRecording(), isTrue);
      expect(model.recorded, isEmpty);
      expect(await store.readActive(), isEmpty);
      final saved = await store.read((await store.list()).single);
      expect(parseGpx(saved).points, hasLength(3));
      expect(device.awake, isFalse);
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
