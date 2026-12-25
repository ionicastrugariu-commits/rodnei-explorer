import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

import 'gpx.dart';

/// Păstrează traseele pe telefon. Înregistrarea în curs se scrie punct cu
/// punct, ca să nu se piardă dacă aplicația este oprită.
class TrackStore {
  TrackStore(this._dir);

  /// Fără dosar (în browser, în teste) nimic nu se salvează.
  final Directory? _dir;

  static Future<TrackStore> open() async {
    if (kIsWeb) return TrackStore(null);
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/trasee');
    await dir.create(recursive: true);
    return TrackStore(dir);
  }

  File? get _active => _dir == null ? null : File('${_dir.path}/in_curs.jsonl');

  void append(TrackPoint p) {
    _active?.writeAsStringSync(
      '${jsonEncode([p.point.latitude, p.point.longitude, p.elevation, p.time?.millisecondsSinceEpoch])}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  /// Punctele unei înregistrări întrerupte.
  List<TrackPoint> readActive() {
    final file = _active;
    if (file == null || !file.existsSync()) return [];
    final points = <TrackPoint>[];
    for (final line in file.readAsLinesSync()) {
      try {
        final v = jsonDecode(line) as List;
        points.add(
          TrackPoint(
            LatLng((v[0] as num).toDouble(), (v[1] as num).toDouble()),
            elevation: (v[2] as num?)?.toDouble(),
            time: v[3] == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(v[3] as int),
          ),
        );
      } on FormatException {
        // Ultima linie poate fi scrisă doar parțial.
        continue;
      }
    }
    return points;
  }

  void clearActive() {
    final file = _active;
    if (file != null && file.existsSync()) file.deleteSync();
  }

  Future<File?> save(GpxTrack track, DateTime at) async {
    if (_dir == null) return null;
    String two(int v) => v.toString().padLeft(2, '0');
    final name =
        '${at.year}-${two(at.month)}-${two(at.day)}_'
        '${two(at.hour)}-${two(at.minute)}-${two(at.second)}';
    final file = File('${_dir.path}/$name.gpx');
    await file.writeAsString(buildGpx(track), flush: true);
    return file;
  }

  List<File> list() {
    if (_dir == null) return [];
    return _dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.gpx'))
        .toList()
      ..sort((a, b) => b.path.compareTo(a.path));
  }
}
