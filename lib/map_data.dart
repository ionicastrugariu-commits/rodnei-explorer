import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

/// Limitele hărții incluse în aplicație.
final mapBounds = LatLngBounds(
  const LatLng(47.40, 24.48),
  const LatLng(47.70, 25.08),
);

/// Modelul digital al terenului, folosit pentru altitudini și urcări.
class Terrain {
  Terrain(ByteData data)
    : _data = data,
      width = data.getInt32(0, Endian.little),
      height = data.getInt32(4, Endian.little),
      west = data.getFloat64(8, Endian.little),
      north = data.getFloat64(16, Endian.little),
      step = data.getFloat64(24, Endian.little);

  static const _header = 32;

  final ByteData _data;
  final int width;
  final int height;
  final double west;
  final double north;
  final double step;

  double _cell(int row, int col) => _data
      .getInt16(_header + 2 * (row * width + col), Endian.little)
      .toDouble();

  /// Altitudinea în metri, sau null în afara hărții.
  double? elevation(LatLng p) {
    final x = (p.longitude - west) / step;
    final y = (north - p.latitude) / step;
    if (x < 0 || y < 0 || x > width - 1 || y > height - 1) return null;
    final col = x.floor().clamp(0, width - 2);
    final row = y.floor().clamp(0, height - 2);
    final fx = x - col;
    final fy = y - row;
    final top = _cell(row, col) * (1 - fx) + _cell(row, col + 1) * fx;
    final bottom =
        _cell(row + 1, col) * (1 - fx) + _cell(row + 1, col + 1) * fx;
    return top * (1 - fy) + bottom * fy;
  }
}

enum PoiKind {
  peak,
  saddle,
  cave,
  spring,
  waterfall,
  lake,
  camp,
  parking,
  hut,
  building,
  guidepost,
  village,
}

class Poi {
  Poi.fromJson(Map<String, dynamic> json)
    : kind = PoiKind.values.byName(json['k'] as String),
      point = LatLng(
        (json['y'] as num).toDouble(),
        (json['x'] as num).toDouble(),
      ),
      name = json['n'] as String?,
      elevation = json['e'] as int?;

  final PoiKind kind;
  final LatLng point;
  final String? name;
  final int? elevation;
}

enum TrailKind { path, footway, steps, bridleway, track, road }

/// O porțiune de potecă sau drum între două intersecții.
class TrailEdge {
  TrailEdge({
    required this.a,
    required this.b,
    required this.kind,
    required this.points,
    this.name,
    this.marks = const [],
    this.winter = false,
  });

  TrailEdge.fromJson(Map<String, dynamic> json)
    : a = json['a'] as int,
      b = json['b'] as int,
      kind = TrailKind.values.byName(json['k'] as String),
      points = [
        for (final p in json['p'] as List)
          LatLng(((p as List)[1] as num).toDouble(), (p[0] as num).toDouble()),
      ],
      name = json['n'] as String?,
      marks = (json['m'] as List?)?.cast<String>() ?? const [],
      winter = json['w'] == 1;

  final int a;
  final int b;
  final TrailKind kind;
  final List<LatLng> points;
  final String? name;

  /// Marcaje de forma `banda_rosu`.
  final List<String> marks;

  /// Traseu de iarnă, exclus din calculul de rută.
  final bool winter;
}

/// Dalele hărții, citite dintr-un singur fișier inclus în aplicație.
class PackTileProvider extends TileProvider {
  PackTileProvider(ByteData data) {
    final count = data.getUint32(4, Endian.little);
    for (var i = 0; i < count; i++) {
      int field(int k) => data.getUint32(8 + 20 * i + 4 * k, Endian.little);
      _packed[(field(0), field(1), field(2))] = Uint8List.sublistView(
        data,
        field(3),
        field(3) + field(4),
      );
    }
  }

  final _packed = <(int, int, int), Uint8List>{};
  final _images = <(int, int, int), MemoryImage>{};

  int get length => _packed.length;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      // Dalele au 512 px, deci zoomul fișierului este cu 1 sub cel al camerei.
      tile(
        coordinates.z + options.zoomOffset.round(),
        coordinates.x,
        coordinates.y,
      ) ??
      MemoryImage(TileProvider.transparentImage);

  MemoryImage? tile(int z, int x, int y) {
    final key = (z, x, y);
    final packed = _packed[key];
    if (packed == null) return null;
    // Copia este necesară: în Safari, Flutter decodează tot buffer-ul din
    // spatele listei, adică întregul pachet, nu doar dala.
    return _images[key] ??= MemoryImage(Uint8List.fromList(packed));
  }
}

class MapData {
  MapData({
    required this.terrain,
    required this.tiles,
    required this.edges,
    required this.nodeCount,
    required this.pois,
  });

  final Terrain terrain;
  final PackTileProvider tiles;
  final List<TrailEdge> edges;
  final int nodeCount;
  final List<Poi> pois;

  static Future<MapData> load(AssetBundle bundle) async {
    final (dem, pack, trails, pois) = await (
      bundle.load('assets/map/dem.bin'),
      bundle.load('assets/map/tiles.bin'),
      bundle.loadString('assets/map/trails.json', cache: false),
      bundle.loadString('assets/map/pois.json', cache: false),
    ).wait;
    final graph = jsonDecode(trails) as Map<String, dynamic>;
    return MapData(
      terrain: Terrain(dem),
      tiles: PackTileProvider(pack),
      nodeCount: (graph['nodes'] as List).length,
      edges: [
        for (final e in graph['edges'] as List)
          TrailEdge.fromJson(e as Map<String, dynamic>),
      ],
      pois: [
        for (final p in jsonDecode(pois) as List)
          Poi.fromJson(p as Map<String, dynamic>),
      ],
    );
  }
}
