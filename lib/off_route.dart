/// Decide când se anunță abaterea de la traseu.
///
/// Ține cont de precizia GPS și cere două citiri consecutive, ca un singur
/// salt al poziției să nu declanșeze alerta.
class OffRouteDetector {
  static const limit = 40.0;
  static const _returnLimit = 25.0;
  static const _repeat = Duration(minutes: 2);

  int _hits = 0;
  DateTime? _lastAlert;
  bool _off = false;

  bool get isOff => _off;

  void reset() {
    _hits = 0;
    _lastAlert = null;
    _off = false;
  }

  /// Întoarce true dacă trebuie trimisă o alertă acum.
  bool update({
    required double distance,
    required double accuracy,
    required DateTime now,
  }) {
    if (distance <= _returnLimit) {
      reset();
      return false;
    }
    if (distance - accuracy <= limit) {
      _hits = 0;
      return false;
    }
    _hits++;
    if (_hits < 2) return false;
    _off = true;
    final last = _lastAlert;
    if (last != null && now.difference(last) < _repeat) return false;
    _lastAlert = now;
    return true;
  }
}
