import 'package:latlong2/latlong.dart';

import 'geo.dart';
import 'map_data.dart';

class PlannedRoute {
  const PlannedRoute(this.points, this.startGap, this.endGap);

  final List<LatLng> points;

  /// Distanța din punctul cerut până la prima potecă, respectiv ultima.
  final double startGap;
  final double endGap;
}

class _Snap {
  const _Snap(this.edge, this.projection);

  final int edge;
  final Projection projection;
}

/// Caută drumul cel mai scurt pe potecile și drumurile din hartă.
class RoutePlanner {
  RoutePlanner(this.edges, int nodeCount)
    : _adjacent = List.generate(nodeCount, (_) => <int>[]) {
    for (var i = 0; i < edges.length; i++) {
      final e = edges[i];
      if (e.winter) continue;
      _adjacent[e.a].add(i);
      if (e.b != e.a) _adjacent[e.b].add(i);
    }
    _lengths = [for (final e in edges) pathLength(e.points)];
  }

  /// Cât de departe poate fi un punct de cea mai apropiată potecă.
  static const maxSnap = 1500.0;

  final List<TrailEdge> edges;
  final List<List<int>> _adjacent;
  late final List<double> _lengths;

  // Potecile sunt preferate față de drumurile cu mașini.
  double _factor(TrailEdge e) => switch (e.kind) {
    TrailKind.road => 1.4,
    TrailKind.track => 1.1,
    _ => 1.0,
  };

  _Snap? _snap(LatLng p) {
    _Snap? best;
    for (var i = 0; i < edges.length; i++) {
      if (edges[i].winter) continue;
      final hit = projectOnPath(p, edges[i].points);
      if (hit.distance <= (best?.projection.distance ?? maxSnap)) {
        best = _Snap(i, hit);
      }
    }
    return best;
  }

  List<LatLng> _head(_Snap s) => [
    ...edges[s.edge].points.take(s.projection.segment + 1),
    s.projection.point,
  ];

  List<LatLng> _tail(_Snap s) => [
    s.projection.point,
    ...edges[s.edge].points.skip(s.projection.segment + 1),
  ];

  PlannedRoute? plan(LatLng from, LatLng to) {
    final start = _snap(from);
    final end = _snap(to);
    if (start == null || end == null) return null;

    PlannedRoute result(List<LatLng> points) => PlannedRoute(
      points,
      start.projection.distance,
      end.projection.distance,
    );

    final startEdge = edges[start.edge];
    final endEdge = edges[end.edge];
    final startFactor = _factor(startEdge);
    final endFactor = _factor(endEdge);

    var bestCost = double.infinity;
    int? bestNode;
    var bestViaA = true;
    List<LatLng>? direct;
    if (start.edge == end.edge) {
      final s = pathLength(_head(start));
      final e = pathLength(_head(end));
      bestCost = (s - e).abs() * startFactor;
      direct = _between(startEdge.points, start, end, reversed: s > e);
    }

    final cost = <int, double>{};
    final via = <int, int>{};
    final done = <int>{};
    final queue = _MinHeap();

    void relax(int node, double value, int? edge) {
      if (value >= (cost[node] ?? double.infinity)) return;
      cost[node] = value;
      if (edge == null) {
        via.remove(node);
      } else {
        via[node] = edge;
      }
      queue.push(value, node);
    }

    relax(startEdge.a, pathLength(_head(start)) * startFactor, null);
    relax(startEdge.b, pathLength(_tail(start)) * startFactor, null);

    final toA = pathLength(_head(end)) * endFactor;
    final toB = pathLength(_tail(end)) * endFactor;

    while (queue.isNotEmpty) {
      final (value, node) = queue.pop();
      if (value >= bestCost) break;
      if (!done.add(node)) continue;
      if (node == endEdge.a && value + toA < bestCost) {
        bestCost = value + toA;
        bestNode = node;
        bestViaA = true;
      }
      if (node == endEdge.b && value + toB < bestCost) {
        bestCost = value + toB;
        bestNode = node;
        bestViaA = false;
      }
      for (final i in _adjacent[node]) {
        final e = edges[i];
        relax(e.a == node ? e.b : e.a, value + _lengths[i] * _factor(e), i);
      }
    }

    if (bestNode == null) return direct == null ? null : result(direct);

    // Refacem drumul de la destinație spre început.
    final legs = <List<LatLng>>[
      bestViaA ? _head(end) : _tail(end).reversed.toList(),
    ];
    var node = bestNode;
    while (via.containsKey(node)) {
      final e = edges[via[node]!];
      if (e.b == node) {
        legs.add(e.points);
        node = e.a;
      } else {
        legs.add(e.points.reversed.toList());
        node = e.b;
      }
    }
    final viaStartA =
        node == startEdge.a &&
        (startEdge.a != startEdge.b ||
            pathLength(_head(start)) <= pathLength(_tail(start)));
    legs.add(viaStartA ? _head(start).reversed.toList() : _tail(start));

    final points = <LatLng>[];
    for (final leg in legs.reversed) {
      for (final p in leg) {
        if (points.isEmpty || points.last != p) points.add(p);
      }
    }
    return result(points);
  }

  List<LatLng> _between(
    List<LatLng> line,
    _Snap start,
    _Snap end, {
    required bool reversed,
  }) {
    final (first, last) = reversed ? (end, start) : (start, end);
    final points = [
      first.projection.point,
      ...line.sublist(
        first.projection.segment + 1,
        last.projection.segment + 1,
      ),
      last.projection.point,
    ];
    return reversed ? points.reversed.toList() : points;
  }
}

class _MinHeap {
  final _items = <(double, int)>[];

  bool get isNotEmpty => _items.isNotEmpty;

  void push(double key, int value) {
    _items.add((key, value));
    var i = _items.length - 1;
    while (i > 0) {
      final parent = (i - 1) >> 1;
      if (_items[parent].$1 <= _items[i].$1) break;
      _swap(i, parent);
      i = parent;
    }
  }

  (double, int) pop() {
    final top = _items.first;
    final last = _items.removeLast();
    if (_items.isNotEmpty) {
      _items[0] = last;
      var i = 0;
      while (true) {
        var small = i;
        for (final child in [2 * i + 1, 2 * i + 2]) {
          if (child < _items.length && _items[child].$1 < _items[small].$1) {
            small = child;
          }
        }
        if (small == i) break;
        _swap(i, small);
        i = small;
      }
    }
    return top;
  }

  void _swap(int i, int j) {
    final t = _items[i];
    _items[i] = _items[j];
    _items[j] = t;
  }
}
