import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// Dacă aplicația poate porni fără internet.
sealed class OfflineState {
  const OfflineState();
}

/// Nu știm încă dacă toate fișierele sunt pe telefon.
class OfflineChecking extends OfflineState {
  const OfflineChecking();
}

class OfflineReady extends OfflineState {
  const OfflineReady();
}

class OfflineSaving extends OfflineState {
  const OfflineSaving(this.progress);

  /// Între 0 și 1.
  final double progress;
}

class OfflineFailed extends OfflineState {
  const OfflineFailed();
}

/// Ce diferă între aplicația instalată și cea din browser.
abstract class Device {
  /// Dacă GPS-ul continuă să meargă cu ecranul stins.
  bool get worksInBackground;

  /// Pe iPhone, în Safari: aplicația trebuie întâi pusă pe ecranul principal.
  bool get needsInstall => false;

  ValueListenable<OfflineState> get offline;

  /// Încearcă din nou salvarea hărții pentru folosire offline.
  void retryOffline() {}

  /// Direcția busolei, în grade față de nord.
  Stream<double> get headings;

  /// Cere acces la busolă, acolo unde este nevoie de acordul utilizatorului.
  void requestCompass() {}

  /// Emite când aplicația revine pe ecran după ce a fost suspendată.
  Stream<void> get resumed => const Stream.empty();

  LocationSettings locationSettings({
    required bool recording,
    required bool following,
  });

  /// Pregătește alertele; se apelează la o acțiune a utilizatorului.
  Future<void> prepareAlerts();

  Future<void> alert(String title, String body);

  void keepAwake(bool on) {}
}
