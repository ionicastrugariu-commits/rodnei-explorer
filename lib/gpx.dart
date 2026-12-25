import 'package:latlong2/latlong.dart';
import 'package:xml/xml.dart';

class TrackPoint {
  const TrackPoint(this.point, {this.elevation, this.time});

  final LatLng point;
  final double? elevation;
  final DateTime? time;
}

class GpxTrack {
  const GpxTrack(this.name, this.points);

  final String? name;
  final List<TrackPoint> points;
}

/// Citește primul conținut util din fișier: urme, apoi rute.
GpxTrack parseGpx(String source) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(source);
  } on XmlException {
    throw const FormatException('Fișierul nu este un GPX valid.');
  }
  Iterable<XmlElement> named(XmlNode node, String name) => node.descendants
      .whereType<XmlElement>()
      .where((e) => e.name.local == name);
  String? text(XmlElement e, String name) => e.childElements
      .where((c) => c.name.local == name)
      .firstOrNull
      ?.innerText
      .trim();

  for (final (container, point) in [('trk', 'trkpt'), ('rte', 'rtept')]) {
    final points = <TrackPoint>[];
    for (final e in named(doc, point)) {
      final lat = double.tryParse(e.getAttribute('lat') ?? '');
      final lon = double.tryParse(e.getAttribute('lon') ?? '');
      if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180) {
        continue;
      }
      points.add(
        TrackPoint(
          LatLng(lat, lon),
          elevation: double.tryParse(text(e, 'ele') ?? ''),
          time: DateTime.tryParse(text(e, 'time') ?? ''),
        ),
      );
    }
    if (points.length >= 2) {
      final parent = named(doc, container).firstOrNull;
      return GpxTrack(parent == null ? null : text(parent, 'name'), points);
    }
  }
  throw const FormatException('Fișierul nu conține niciun traseu.');
}

String buildGpx(GpxTrack track) {
  final xml = XmlBuilder()..processing('xml', 'version="1.0" encoding="UTF-8"');
  xml.element(
    'gpx',
    attributes: {
      'version': '1.1',
      'creator': 'Rodnei Explorer',
      'xmlns': 'http://www.topografix.com/GPX/1/1',
    },
    nest: () => xml.element(
      'trk',
      nest: () {
        if (track.name != null) xml.element('name', nest: track.name);
        xml.element(
          'trkseg',
          nest: () {
            for (final p in track.points) {
              xml.element(
                'trkpt',
                attributes: {
                  'lat': p.point.latitude.toStringAsFixed(6),
                  'lon': p.point.longitude.toStringAsFixed(6),
                },
                nest: () {
                  if (p.elevation != null) {
                    xml.element('ele', nest: p.elevation!.toStringAsFixed(1));
                  }
                  if (p.time != null) {
                    xml.element(
                      'time',
                      nest: p.time!.toUtc().toIso8601String(),
                    );
                  }
                },
              );
            }
          },
        );
      },
    ),
  );
  return xml.buildDocument().toXmlString(pretty: true);
}
