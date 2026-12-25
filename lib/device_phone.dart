import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';

import 'device.dart';

Device createDevice() => PhoneDevice();

/// Aplicația instalată pe Android sau iPhone.
class PhoneDevice extends Device {
  final _notifications = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  @override
  bool get worksInBackground => true;

  // Harta este inclusă în aplicație.
  @override
  final ValueNotifier<OfflineState> offline = ValueNotifier(
    const OfflineReady(),
  );

  @override
  Stream<double> get headings =>
      FlutterCompass.events
          ?.map((e) => e.heading)
          .where((h) => h != null)
          .cast<double>() ??
      const Stream.empty();

  @override
  LocationSettings locationSettings({
    required bool recording,
    required bool following,
  }) {
    const accuracy = LocationAccuracy.best;
    final background = recording || following;
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: accuracy,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 3),
        // Serviciul din prim-plan ține GPS-ul pornit cu ecranul stins.
        foregroundNotificationConfig: background
            ? ForegroundNotificationConfig(
                notificationTitle: 'Rodnei Explorer',
                notificationText: recording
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
        allowBackgroundLocationUpdates: background,
        showBackgroundLocationIndicator: background,
      );
    }
    return const LocationSettings(accuracy: accuracy);
  }

  @override
  Future<void> prepareAlerts() async {
    if (_ready) return;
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
    _ready = true;
  }

  @override
  Future<void> alert(String title, String body) async {
    if (!_ready) return;
    await _notifications.show(
      id: 1,
      title: title,
      body: body,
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
}
