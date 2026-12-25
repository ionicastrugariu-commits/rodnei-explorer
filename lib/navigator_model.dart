import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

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
  NavigatorModel(this.terrain, this.store) {
    _recorded.addAll(store.readActive());
  }

  /// Citirile mai imprecise nu intră în traseul înregistrat.
  static const _maxAccuracy = 40.0;

  final Terrain terrain;
  final TrackStore store;
  final _detector = OffRouteDetector();
  final _notifications = FlutterLocalNotificationsPlugin();

  StreamSubscription<Position>? _positions;
  StreamSubscription<CompassEvent>? _compass;
  Position? _position;
  double? _heading;
  String? _problem;
  FollowedRoute? _route;
  double? _routeDistance;
  double? _remaining;
  bool _recording = false;
  bool _notificationsReady = false;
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

  /// Altitudinea din model; cea dată de GPS poate fi decalată cu zeci de metri.
  double? get altitude {
    final p = location;
    return p == null ? null : terrain.elevation(p) ?? _position!.altitude;
  }

  Future<void> start() async {
    if (!kIsWeb) {
      _compass ??= FlutterCompass.events?.listen((e) {
        final h = e.heading;
        if (h == null) return;
        // Redesenăm doar la schimbări vizibile.
        if (_heading == null || (h - _heading!).abs() > 2) {
          _heading = h;
          notifyListeners();
        }
      });
    }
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
      locationSettings: _settings(),
    ).listen(onPosition, onError: (Object e) => _fail('GPS indisponibil: $e'));
    notifyListeners();
  }

  LocationSettings _settings() {
    const accuracy = LocationAccuracy.best;
    if (kIsWeb) return const LocationSettings(accuracy: accuracy);
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: accuracy,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 3),
        // Serviciul din prim-plan ține GPS-ul pornit cu ecranul stins.
        foregroundNotificationConfig: _needsBackground
            ? ForegroundNotificationConfig(
                notificationTitle: 'Rodnei Explorer',
                notificationText: _recording
                    ? 'Se înregistrează traseul'
                    : 'Se urmărește traseul',
                notificationChannelName: 'Navigație',
                enableWakeLock: true,
                setOngoing: true,
              )
            : null,
      );
    }
    if (Platform.isIOS) {
      return AppleSettings(
        accuracy: accuracy,
        activityType: ActivityType.fitness,
        allowBackgroundLocationUpdates: _needsBackground,
        showBackgroundLocationIndicator: _needsBackground,
      );
    }
    return const LocationSettings(accuracy: accuracy);
  }

  @visibleForTesting
  void onPosition(Position position) {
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
        store.append(p);
      }
    }
    _checkRoute(here, position.accuracy);
    notifyListeners();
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
      unawaited(_alert(hit.distance));
    }
  }

  Future<void> _prepareNotifications() async {
    if (kIsWeb || _notificationsReady) return;
    await _notifications.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    await _notifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission();
    _notificationsReady = true;
  }

  Future<void> _alert(double distance) async {
    if (!_notificationsReady) return;
    await _notifications.show(
      id: 1,
      title: 'Te-ai abătut de la traseu',
      body: 'Ești la ${formatDistance(distance)} de traseu. Verifică harta.',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'abatere',
          'Abatere de la traseu',
          importance: Importance.max,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(presentSound: true),
      ),
    );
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

  /// Oprește și salvează. Întoarce null dacă nu s-a înregistrat nimic util.
  Future<File?> stopRecording() async {
    _recording = false;
    File? file;
    if (_recorded.length >= 2) {
      final at = _recorded.first.time ?? DateTime.now();
      file = await store.save(GpxTrack('Rodnei Explorer', _recorded), at);
    }
    _recorded.clear();
    store.clearActive();
    notifyListeners();
    await _refreshBackground();
    return file;
  }

  Future<void> _refreshBackground() async {
    if (_needsBackground) {
      try {
        await _prepareNotifications();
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
    _compass?.cancel();
    super.dispose();
  }
}
