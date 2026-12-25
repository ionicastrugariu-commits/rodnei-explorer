import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import 'map_data.dart';

const _markColors = {
  'rosu': Color(0xFFD32F2F),
  'albastru': Color(0xFF1565C0),
  'galben': Color(0xFFF9A825),
};

Color trailColor(TrailEdge e) {
  if (e.marks.isNotEmpty) return _markColors[e.marks.first.split('_').last]!;
  return e.kind == TrailKind.track
      ? const Color(0xFF7A5C3E)
      : const Color(0xFF6A2C70);
}

const _markNames = {
  'banda': 'Bandă',
  'cruce': 'Cruce',
  'punct': 'Punct',
  'triunghi': 'Triunghi',
};
const _colorNames = {
  'rosu': ('roșu', 'roșie'),
  'albastru': ('albastru', 'albastră'),
  'galben': ('galben', 'galbenă'),
};

String markLabel(String mark) {
  final [shape, color] = mark.split('_');
  final (masculine, feminine) = _colorNames[color]!;
  final adjective = shape == 'banda' || shape == 'cruce' ? feminine : masculine;
  return '${_markNames[shape]} $adjective';
}

/// Drumurile forestiere apar abia de aproape; sunt foarte multe.
bool trailVisible(TrailEdge e, double zoom) =>
    zoom >= (e.kind == TrailKind.track ? 13.5 : 12);

/// Potecile cu marcaj cunoscut sunt pline; restul sunt întrerupte.
List<Polyline<TrailEdge>> trailLines(List<TrailEdge> edges) => [
  for (final e in edges)
    if (e.kind != TrailKind.road)
      Polyline(
        points: e.points,
        hitValue: e,
        color: trailColor(e),
        strokeWidth: e.marks.isNotEmpty
            ? 3.5
            : e.kind == TrailKind.track
            ? 1.8
            : 2.4,
        borderColor: Colors.white70,
        borderStrokeWidth: e.marks.isNotEmpty ? 1.5 : 0,
        pattern: e.marks.isNotEmpty
            ? const StrokePattern.solid()
            : StrokePattern.dashed(segments: const [9, 6]),
      ),
];

const _icons = {
  PoiKind.saddle: (Icons.expand_more, Color(0xFF5D4037)),
  PoiKind.cave: (Icons.circle, Color(0xFF212121)),
  PoiKind.spring: (Icons.water_drop, Color(0xFF0277BD)),
  PoiKind.waterfall: (Icons.water, Color(0xFF0277BD)),
  PoiKind.camp: (Icons.festival, Color(0xFF2E7D32)),
  PoiKind.parking: (Icons.local_parking, Color(0xFF1565C0)),
  PoiKind.hut: (Icons.night_shelter, Color(0xFFB71C1C)),
  PoiKind.building: (Icons.home_outlined, Color(0xFF5D4037)),
  PoiKind.guidepost: (Icons.signpost, Color(0xFF5D4037)),
};

bool _visible(Poi p, double zoom) => switch (p.kind) {
  PoiKind.village => zoom < 14,
  PoiKind.hut => zoom >= 11,
  PoiKind.building => zoom >= 13,
  PoiKind.peak => zoom >= ((p.elevation ?? 0) >= 2180 ? 11.0 : 13.0),
  PoiKind.spring || PoiKind.lake || PoiKind.saddle => zoom >= 13.5,
  _ => zoom >= 14,
};

/// Reperele, filtrate după zoom ca harta să rămână lizibilă.
class PoiLayer extends StatelessWidget {
  const PoiLayer(this.pois, {super.key});

  final List<Poi> pois;

  @override
  Widget build(BuildContext context) {
    final zoom = MapCamera.of(context).zoom;
    return IgnorePointer(
      child: MarkerLayer(
        rotate: true,
        markers: [
          for (final p in pois)
            if (_visible(p, zoom))
              Marker(
                point: p.point,
                width: 120,
                height: 56,
                child: _PoiLabel(p),
              ),
        ],
      ),
    );
  }
}

class _PoiLabel extends StatelessWidget {
  const _PoiLabel(this.poi);

  final Poi poi;

  @override
  Widget build(BuildContext context) {
    final water = poi.kind == PoiKind.lake;
    final village = poi.kind == PoiKind.village;
    final (icon, color) =
        _icons[poi.kind] ??
        (null, water ? const Color(0xFF01579B) : Colors.black87);
    // Izvoarele fără nume propriu au doar simbolul.
    final name = poi.name == 'Izvor' ? null : poi.name;
    final label = [
      ?name,
      if (poi.elevation != null) '${poi.elevation}',
    ].join('\n');
    // Simbolul stă exact pe punct, iar textul dedesubt.
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        if (poi.kind == PoiKind.peak)
          const CustomPaint(size: Size(11, 10), painter: _PeakPainter())
        else if (icon != null)
          Icon(icon, size: 16, color: color, shadows: _halo),
        if (label.isNotEmpty)
          Positioned(
            top: icon == null && poi.kind != PoiKind.peak ? 16 : 35,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: village ? 13 : 11,
                height: 1.05,
                fontWeight: village ? FontWeight.w700 : FontWeight.w600,
                fontStyle: water ? FontStyle.italic : null,
                color: color,
                shadows: _halo,
              ),
            ),
          ),
      ],
    );
  }
}

const _halo = [
  Shadow(color: Colors.white, blurRadius: 2),
  Shadow(color: Colors.white, blurRadius: 3),
  Shadow(color: Colors.white, blurRadius: 4),
];

class _PeakPainter extends CustomPainter {
  const _PeakPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width / 2, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas
      ..drawPath(
        path,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      )
      ..drawPath(path, Paint()..color = const Color(0xFF3E2723));
  }

  @override
  bool shouldRepaint(_PeakPainter oldDelegate) => false;
}
