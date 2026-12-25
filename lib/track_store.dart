import 'package:latlong2/latlong.dart';

import 'gpx.dart';

/// Păstrează traseele pe telefon. Înregistrarea în curs se scrie punct cu
/// punct, ca să nu se piardă dacă aplicația este oprită.
abstract interface class TrackStore {
  /// Punctele unei înregistrări întrerupte.
  Future<List<TrackPoint>> readActive();
  Future<void> append(TrackPoint point);
  Future<void> clearActive();

  Future<void> save(GpxTrack track, DateTime at);

  /// Numele traseelor salvate, cele mai noi primele.
  Future<List<String>> list();
  Future<String> read(String name);
  Future<void> delete(String name);
}

String trackName(DateTime at) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${at.year}-${two(at.month)}-${two(at.day)}_'
      '${two(at.hour)}-${two(at.minute)}-${two(at.second)}';
}

List<Object?> encodePoint(TrackPoint p) => [
  p.point.latitude,
  p.point.longitude,
  p.elevation,
  p.time?.millisecondsSinceEpoch,
];

TrackPoint decodePoint(List<Object?> v) => TrackPoint(
  LatLng((v[0]! as num).toDouble(), (v[1]! as num).toDouble()),
  elevation: (v[2] as num?)?.toDouble(),
  time: v[3] == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch((v[3]! as num).toInt()),
);
