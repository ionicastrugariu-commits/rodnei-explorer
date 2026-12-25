import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'gpx.dart';
import 'track_store.dart';

Future<TrackStore> openTrackStore() async {
  final base = await getApplicationDocumentsDirectory();
  final dir = Directory('${base.path}/trasee');
  await dir.create(recursive: true);
  return FileTrackStore(dir);
}

/// Trasee în fișiere GPX, pentru aplicația instalată.
class FileTrackStore implements TrackStore {
  FileTrackStore(this._dir);

  final Directory _dir;

  File get _active => File('${_dir.path}/in_curs.jsonl');
  File _file(String name) => File('${_dir.path}/$name.gpx');

  // Scriere sincronă: punctul este pe disc înainte să se întoarcă funcția.
  @override
  Future<void> append(TrackPoint point) async => _active.writeAsStringSync(
    '${jsonEncode(encodePoint(point))}\n',
    mode: FileMode.append,
    flush: true,
  );

  @override
  Future<List<TrackPoint>> readActive() async {
    if (!_active.existsSync()) return [];
    final points = <TrackPoint>[];
    for (final line in _active.readAsLinesSync()) {
      try {
        points.add(decodePoint(jsonDecode(line) as List));
      } on FormatException {
        // Ultima linie poate fi scrisă doar parțial.
        continue;
      }
    }
    return points;
  }

  @override
  Future<void> clearActive() async {
    if (_active.existsSync()) _active.deleteSync();
  }

  @override
  Future<void> save(GpxTrack track, DateTime at) =>
      _file(trackName(at)).writeAsString(buildGpx(track), flush: true);

  @override
  Future<List<String>> list() async => [
    for (final f in _dir.listSync().whereType<File>())
      if (f.path.endsWith('.gpx'))
        f.uri.pathSegments.last.replaceAll('.gpx', ''),
  ]..sort((a, b) => b.compareTo(a));

  @override
  Future<String> read(String name) => _file(name).readAsString();

  @override
  Future<void> delete(String name) => _file(name).delete();
}
