import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'device.dart';
import 'geo.dart';
import 'gpx.dart';
import 'map_data.dart';
import 'off_route.dart';
import 'track_store.dart';

/// Traseul urmărit: calculat pe hartă sau importat din GPX.
class FollowedRoute {
  FollowedRoute(this.name, this.points, Terrain terrain)
    : stats = PathStats.of(points, terrain);

  final String name;
  final List<LatLng> points;
  final PathStats stats;
}

/// Poziția, înregistrarea și urmărirea traseului.
class NavigatorModel extends ChangeNotifier {
  NavigatorModel(
    this.terrain,
    this.store,
    this.device, {
    List<TrackPoint> unfinished = const [],
  }) {
    _recorded.addAll(unfinished);
    _headings = device.headings.listen(_onHeading);
    // Browserul poate opri citirile GPS cât timp aplicația nu este pe ecran.
    _resumes = device.resumed.listen((_) {
      if (_positions != null) unawaited(_listen());
    });
  }

  static Future<NavigatorModel> open(
    Terrain terrain,
    TrackStore store,
    Device device,
  ) async => NavigatorModel(
    terrain,
    store,
    device,
    unfinished: await store.readActive(),
  );

  /// Citirile mai imprecise nu intră în traseul înregistrat.
  static const _maxAccuracy = 40.0;

  /// O pauză mai lungă între citiri înseamnă că lipsește o bucată de traseu.
  static const _maxGap = Duration(minutes: 1);

  final Terrain terrain;
  final TrackStore store;
  final Device device;
  final _detector = OffRouteDetector();

  StreamSubscription<Position>? _positions;
  late final StreamSubscription<double> _headings;
  late final StreamSubscription<void> _resumes;
  Position? _position;
  double? _heading;
  String? _problem;
  FollowedRoute? _route;
  double? _routeDistance;
  double? _remaining;
  bool _recording = false;
  Duration? _gap;
  DateTime? _lastRecordedFix;
  final _recorded = <TrackPoint>[];

  LatLng? get location => _position == null
      ? null
      : LatLng(_position!.latitude, _position!.longitude);
  double? get accuracy => _position?.accuracy;
  DateTime? get fixTime => _position?.timestamp;
  double? get heading => _heading;
  String? get problem => _problem;
  FollowedRoute? get route => _route;
  double? get routeDistance => _routeDistance;
  double? get remaining => _remaining;
  bool get offRoute => _detector.isOff;
  bool get recording => _recording;
  List<TrackPoint> get recorded => _recorded;

  /// O înregistrare rămasă neterminată de la rularea anterioară.
  bool get hasUnfinished => !_recording && _recorded.isNotEmpty;

  /// Pauza din înregistrare neanunțată încă; citirea o consumă.
  Duration? takeGap() {
    final gap = _gap;
    _gap = null;
    return gap;
  }

  /// Altitudinea din model; cea dată de GPS poate fi decalată cu zeci de metri.
  double? get altitude {
    final p = location;
    return p == null ? null : terrain.elevation(p) ?? _position!.altitude;
  }

  void _onHeading(double heading) {
    // Redesenăm doar la schimbări vizibile.
    if (_heading != null && (heading - _heading!).abs() <= 2) return;
    _heading = heading;
    notifyListeners();
  }

  Future<void> start() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return _fail('Locația telefonului este oprită.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return _fail('Aplicația nu are permisiune la locație.');
      }
      _problem = null;
      await _listen();
    } catch (e) {
      _fail('GPS indisponibil: $e');
    }
  }

  void _fail(String message) {
    _problem = message;
    notifyListeners();
  }

  bool get _needsBackground => _recording || _route != null;

  Future<void> _listen() async {
    await _positions?.cancel();
    _positions = Geolocator.getPositionStream(
      locationSettings: device.locationSettings(
        recording: _recording,
        following: _route != null,
      ),
    ).listen(onPosition, onError: (Object e) => _fail('GPS indisponibil: $e'));
    notifyListeners();
  }

  @visibleForTesting
  void onPosition(Position position) {
    final previous = _lastRecordedFix;
    if (_recording && previous != null) {
      final gap = position.timestamp.difference(previous);
      if (gap > _maxGap) _gap = gap;
    }
    _lastRecordedFix = _recording ? position.timestamp : null;
    _position = position;
    _problem = null;
    final here = LatLng(position.latitude, position.longitude);
    if (_recording && position.accuracy <= _maxAccuracy) {
      if (_recorded.isEmpty ||
          distanceBetween(_recorded.last.point, here) >= 5) {
        final p = TrackPoint(
          here,
          elevation: altitude,
          time: position.timestamp,
        );
        _recorded.add(p);
        unawaited(_persist(p));
      }
    }
    _checkRoute(here, position.accuracy);
    notifyListeners();
  }

  Future<void> _persist(TrackPoint p) async {
    try {
      await store.append(p);
    } catch (e) {
      _fail('Punctele nu se pot salva pe telefon: $e');
    }
  }

  void _checkRoute(LatLng here, double accuracy) {
    final route = _route;
    if (route == null) return;
    final hit = projectOnPath(here, route.points);
    _routeDistance = hit.distance;
    _remaining = pathLength([hit.point, ...route.points.skip(hit.segment + 1)]);
    if (_detector.update(
      distance: hit.distance,
      accuracy: accuracy,
      now: DateTime.now(),
    )) {
      unawaited(
        device.alert(
          'Te-ai abătut de la traseu',
          'Ești la ${formatDistance(hit.distance)} de traseu. Verifică harta.',
        ),
      );
    }
  }

  Future<void> follow(FollowedRoute route) async {
    _route = route;
    _detector.reset();
    final here = location;
    if (here != null) _checkRoute(here, accuracy!);
    notifyListeners();
    await _refreshBackground();
  }

  Future<void> stopFollowing() async {
    _route = null;
    _routeDistance = null;
    _remaining = null;
    _detector.reset();
    notifyListeners();
    await _refreshBackground();
  }

  Future<void> startRecording() async {
    _recording = true;
    notifyListeners();
    await _refreshBackground();
  }

  /// Oprește și salvează. Întoarce false dacă nu s-a înregistrat nimic util.
  Future<bool> stopRecording() async {
    _recording = false;
    _lastRecordedFix = null;
    final useful = _recorded.length >= 2;
    // Dacă salvarea eșuează, punctele rămân în înregistrarea neterminată.
    if (useful) {
      final at = _recorded.first.time ?? DateTime.now();
      await store.save(GpxTrack('Rodnei Explorer', _recorded), at);
    }
    await store.clearActive();
    _recorded.clear();
    notifyListeners();
    await _refreshBackground();
    return useful;
  }

  Future<void> _refreshBackground() async {
    device.keepAwake(_needsBackground);
    if (_needsBackground) {
      try {
        await device.prepareAlerts();
      } catch (e) {
        _problem = 'Alertele nu sunt disponibile: $e';
        notifyListeners();
      }
    }
    if (_positions == null) {
      await start();
    } else {
      await _listen();
    }
  }

  @override
  void dispose() {
    _positions?.cancel();
    _headings.cancel();
    _resumes.cancel();
    super.dispose();
  }
}
