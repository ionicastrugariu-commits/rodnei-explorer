import 'dart:math';

import 'package:latlong2/latlong.dart';

import 'map_data.dart';

const _metresPerDegree = 111195.0;

/// Distanța în metri; aproximarea plană e suficientă la scara unui masiv.
double distanceBetween(LatLng a, LatLng b) {
  final dy = (b.latitude - a.latitude) * _metresPerDegree;
  final dx =
      (b.longitude - a.longitude) *
      _metresPerDegree *
      cos((a.latitude + b.latitude) / 2 * pi / 180);
  return sqrt(dx * dx + dy * dy);
}

double pathLength(List<LatLng> points) {
  var sum = 0.0;
  for (var i = 1; i < points.length; i++) {
    sum += distanceBetween(points[i - 1], points[i]);
  }
  return sum;
}

/// Cel mai apropiat punct de pe o linie.
class Projection {
  const Projection(this.distance, this.segment, this.point);

  final double distance;

  /// Indicele punctului de la începutul segmentului.
  final int segment;
  final LatLng point;
}

Projection projectOnPath(LatLng p, List<LatLng> path) {
  var best = Projection(distanceBetween(p, path.first), 0, path.first);
  final kx = _metresPerDegree * cos(p.latitude * pi / 180);
  for (var i = 0; i + 1 < path.length; i++) {
    final a = path[i];
    final b = path[i + 1];
    final ax = (a.longitude - p.longitude) * kx;
    final ay = (a.latitude - p.latitude) * _metresPerDegree;
    final dx = (b.longitude - a.longitude) * kx;
    final dy = (b.latitude - a.latitude) * _metresPerDegree;
    final len2 = dx * dx + dy * dy;
    final t = len2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / len2).clamp(0.0, 1.0);
    final x = ax + t * dx;
    final y = ay + t * dy;
    final d = sqrt(x * x + y * y);
    if (d < best.distance) {
      best = Projection(
        d,
        i,
        LatLng(
          a.latitude + (b.latitude - a.latitude) * t,
          a.longitude + (b.longitude - a.longitude) * t,
        ),
      );
    }
  }
  return best;
}

/// Lungimea, diferențele de nivel și timpul estimat pentru un traseu.
class PathStats {
  const PathStats(this.distance, this.ascent, this.descent);

  factory PathStats.of(List<LatLng> points, Terrain terrain) {
    const spacing = 50.0;
    // Diferențele sub acest prag sunt zgomot al modelului de teren.
    const threshold = 8.0;
    var up = 0.0;
    var down = 0.0;
    double? anchor;

    void visit(LatLng p) {
      final e = terrain.elevation(p);
      if (e == null) return;
      final from = anchor ??= e;
      if ((e - from).abs() < threshold) return;
      if (e > from) {
        up += e - from;
      } else {
        down += from - e;
      }
      anchor = e;
    }

    if (points.isNotEmpty) visit(points.first);
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1];
      final b = points[i];
      final n = max(1, (distanceBetween(a, b) / spacing).ceil());
      for (var k = 1; k <= n; k++) {
        visit(
          LatLng(
            a.latitude + (b.latitude - a.latitude) * k / n,
            a.longitude + (b.longitude - a.longitude) * k / n,
          ),
        );
      }
    }
    return PathStats(pathLength(points), up, down);
  }

  final double distance;
  final double ascent;
  final double descent;

  /// Metoda DIN 33466: 4 km/h pe orizontală, 300 m/h la urcare și 500 m/h la
  /// coborâre; se adună valoarea mare cu jumătate din cea mică. Fără pauze.
  Duration get walkingTime {
    final flat = distance / 4000;
    final vertical = ascent / 300 + descent / 500;
    final hours = max(flat, vertical) + min(flat, vertical) / 2;
    return Duration(minutes: (hours * 60).round());
  }
}

String formatDistance(double metres) => metres < 1000
    ? '${metres.round()} m'
    : '${(metres / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';

String formatDuration(Duration d) {
  final minutes = d.inMinutes % 60;
  return d.inHours == 0
      ? '$minutes min'
      : '${d.inHours} h ${minutes.toString().padLeft(2, '0')} min';
}
