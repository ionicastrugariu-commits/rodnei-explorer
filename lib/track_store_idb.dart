import 'package:idb_shim/idb.dart';

import 'gpx.dart';
import 'track_store.dart';

/// Trasee în IndexedDB, pentru varianta web.
class IdbTrackStore implements TrackStore {
  IdbTrackStore._(this._db);

  static const _activeStore = 'in_curs';
  static const _savedStore = 'trasee';

  final Database _db;

  static Future<IdbTrackStore> open(IdbFactory factory) async =>
      IdbTrackStore._(
        await factory.open(
          'rodnei',
          version: 1,
          onUpgradeNeeded: (e) => e.database
            ..createObjectStore(_activeStore, autoIncrement: true)
            ..createObjectStore(_savedStore),
        ),
      );

  Future<T> _run<T>(
    String store,
    String mode,
    Future<T> Function(ObjectStore) action,
  ) async {
    final txn = _db.transaction(store, mode);
    final result = await action(txn.objectStore(store));
    await txn.completed;
    return result;
  }

  @override
  Future<void> append(TrackPoint point) =>
      _run(_activeStore, idbModeReadWrite, (s) => s.add(encodePoint(point)));

  @override
  Future<List<TrackPoint>> readActive() async => [
    for (final v in await _run(
      _activeStore,
      idbModeReadOnly,
      (s) => s.getAll(),
    ))
      decodePoint((v as List).cast<Object?>()),
  ];

  @override
  Future<void> clearActive() =>
      _run(_activeStore, idbModeReadWrite, (s) => s.clear());

  @override
  Future<void> save(GpxTrack track, DateTime at) => _run(
    _savedStore,
    idbModeReadWrite,
    (s) => s.put(buildGpx(track), trackName(at)),
  );

  @override
  Future<List<String>> list() async {
    final keys = await _run(
      _savedStore,
      idbModeReadOnly,
      (s) => s.getAllKeys(),
    );
    return keys.cast<String>().toList()..sort((a, b) => b.compareTo(a));
  }

  @override
  Future<String> read(String name) async =>
      (await _run(_savedStore, idbModeReadOnly, (s) => s.getObject(name)))!
          as String;

  @override
  Future<void> delete(String name) =>
      _run(_savedStore, idbModeReadWrite, (s) => s.delete(name));
}
