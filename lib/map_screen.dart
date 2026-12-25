import 'dart:convert';
import 'dart:async';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'device.dart';
import 'geo.dart';
import 'gpx.dart';
import 'map_data.dart';
import 'map_layers.dart';
import 'navigator_model.dart';
import 'route_planner.dart';

const _routeColor = Color(0xFF7B1FA2);
const _recordColor = Color(0xFFFF6D00);

class MapScreen extends StatefulWidget {
  const MapScreen({super.key, required this.data, required this.model});

  final MapData data;
  final NavigatorModel model;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final _map = MapController();
  final _hits = ValueNotifier<LayerHitResult<TrailEdge>?>(null);
  late final _planner = RoutePlanner(widget.data.edges, widget.data.nodeCount);
  late final _trails = trailLines(widget.data.edges);
  bool _tracking = true;
  bool _hideInstall = false;
  bool _wasSaving = false;
  LatLng? _start;

  NavigatorModel get _model => widget.model;
  Device get _device => widget.model.device;

  @override
  void initState() {
    super.initState();
    _model
      ..addListener(_followPosition)
      ..start();
    _device.offline.addListener(_announceOffline);
    if (_model.hasUnfinished) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _askUnfinished());
    }
  }

  @override
  void dispose() {
    _model.removeListener(_followPosition);
    _device.offline.removeListener(_announceOffline);
    _hits.dispose();
    _map.dispose();
    super.dispose();
  }

  void _followPosition() {
    final here = _model.location;
    if (_tracking && here != null && mapBounds.contains(here)) {
      _map.move(here, _map.camera.zoom);
    }
    final gap = _model.takeGap();
    if (gap != null) {
      _say(
        'Aplicația nu a primit poziția timp de ${formatDuration(gap)}. '
        'Bucata aceea lipsește din traseul înregistrat.',
      );
    }
  }

  void _announceOffline() {
    final state = _device.offline.value;
    if (state is OfflineSaving) _wasSaving = true;
    if (state is OfflineReady && _wasSaving) {
      _wasSaving = false;
      // În Safari mesajul ar induce în eroare: aplicația instalată își
      // salvează harta separat.
      if (_device.needsInstall) return;
      _say(
        'Harta este salvată pe telefon. Aplicația pornește și fără internet.',
      );
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        // Loc liber pentru butoanele din dreapta.
        margin: const EdgeInsets.fromLTRB(10, 0, 70, 24),
      ),
    );

  // --- Acțiuni ------------------------------------------------------------

  Future<void> _askUnfinished() async {
    final resume = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Înregistrare neterminată'),
        content: const Text(
          'Aplicația s-a oprit în timpul unei înregistrări. Punctele au fost păstrate.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Salvează'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continuă'),
          ),
        ],
      ),
    );
    if (resume ?? false) {
      await _record();
    } else {
      await _finishRecording();
    }
  }

  void _locate() {
    _device.requestCompass();
    final here = _model.location;
    if (here == null) {
      _say(_model.problem ?? 'Se caută semnal GPS. Stai sub cer liber.');
      _model.start();
      return;
    }
    if (!mapBounds.contains(here)) {
      _say('Ești în afara hărții Munților Rodnei.');
      return;
    }
    setState(() => _tracking = true);
    _map.move(here, max(_map.camera.zoom, 15));
  }

  Future<void> _record() async {
    await _model.startRecording();
    if (mounted && !_device.worksInBackground) {
      _say(
        'Ține aplicația deschisă și ecranul aprins. Cu ecranul stins, '
        'înregistrarea și alerta se opresc.',
      );
    }
  }

  Future<void> _finishRecording() async {
    try {
      final saved = await _model.stopRecording();
      if (!mounted) return;
      _say(
        saved
            ? 'Traseul a fost salvat în „Trasee salvate”.'
            : 'Nu s-au înregistrat destule puncte.',
      );
    } catch (e) {
      if (mounted) _say('Traseul nu s-a putut salva: $e');
    }
  }

  void _planTo(LatLng destination) {
    final from = _start ?? _model.location;
    if (from == null) {
      _say('Nu am poziția GPS. Alege întâi „Pornește de aici”.');
      return;
    }
    final plan = _planner.plan(from, destination);
    if (plan == null) {
      _say('Nu am găsit un drum pe potecile din hartă.');
      return;
    }
    _model.follow(
      FollowedRoute('Traseu pe hartă', plan.points, _model.terrain),
    );
    _showRoute();
    if (max(plan.startGap, plan.endGap) > 60) {
      _say(
        'Atenție: poteca e la ${formatDistance(plan.startGap)} de plecare și la '
        '${formatDistance(plan.endGap)} de destinație.',
      );
    }
  }

  void _showRoute() {
    setState(() => _tracking = false);
    _map.fitCamera(
      CameraFit.coordinates(
        coordinates: _model.route!.points,
        padding: const EdgeInsets.fromLTRB(50, 130, 80, 220),
        maxZoom: 16,
      ),
    );
  }

  void _followGpx(GpxTrack track) {
    final points = [for (final p in track.points) p.point];
    if (!points.any(mapBounds.contains)) {
      _say('Traseul este în afara hărții Munților Rodnei.');
      return;
    }
    _model.follow(
      FollowedRoute(track.name ?? 'Traseu GPX', points, _model.terrain),
    );
    _showRoute();
  }

  Future<void> _importGpx() async {
    try {
      final file = await FilePicker.pickFile();
      if (file == null || !mounted) return;
      _followGpx(parseGpx(utf8.decode(await file.readAsBytes())));
    } on FormatException {
      if (mounted) _say('Fișierul nu conține un traseu GPX valid.');
    } on PlatformException catch (e) {
      if (mounted) _say('Fișierul nu s-a putut deschide: ${e.message}');
    }
  }

  // --- Panouri ------------------------------------------------------------

  void _pointSheet(LatLng p) {
    final elevation = widget.data.terrain.elevation(p);
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                elevation == null
                    ? 'Punct pe hartă'
                    : 'Altitudine ${elevation.round()} m',
              ),
              subtitle: Text(_coordinates(p)),
            ),
            ListTile(
              leading: const Icon(Icons.flag),
              title: const Text('Traseu până aici'),
              subtitle: Text(
                _start == null
                    ? 'Din poziția mea'
                    : 'Din punctul de plecare ales',
              ),
              onTap: () {
                Navigator.pop(context);
                _planTo(p);
              },
            ),
            ListTile(
              leading: const Icon(Icons.trip_origin),
              title: const Text('Pornește de aici'),
              onTap: () {
                Navigator.pop(context);
                setState(() => _start = p);
              },
            ),
            if (_start != null)
              ListTile(
                leading: const Icon(Icons.my_location),
                title: const Text('Folosește din nou poziția mea'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _start = null);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _trailSheet(TrailEdge e) {
    final stats = PathStats.of(e.points, widget.data.terrain);
    final kind = switch (e.kind) {
      TrailKind.track => 'Drum forestier sau de căruță',
      _ => 'Potecă',
    };
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: ListTile(
          title: Text(e.name ?? kind),
          subtitle: Text(
            [
              if (e.name != null) kind,
              e.marks.isEmpty
                  ? 'Marcaj: necunoscut în datele hărții'
                  : 'Marcaj: ${e.marks.map(markLabel).join(', ')}',
              if (e.winter) 'Traseu de iarnă, nu e folosit la calculul rutei',
              'Porțiune de ${formatDistance(stats.distance)}, '
                  '${_climb(stats)}',
            ].join('\n'),
          ),
        ),
      ),
    );
  }

  void _emergencySheet() {
    final here = _model.location;
    final fix = _model.fixTime?.toLocal();
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              leading: Icon(Icons.sos, color: Colors.red),
              title: Text('Sună la 112'),
              subtitle: Text(
                'Salvamont: 0SALVAMONT (0725 826 668)\n'
                'Apelul la 112 merge prin orice rețea disponibilă, dar nu fără semnal.',
              ),
            ),
            ListTile(
              title: Text(
                here == null
                    ? 'Poziția nu este cunoscută încă'
                    : _coordinates(here),
              ),
              subtitle: here == null
                  ? null
                  : Text(
                      'Altitudine ${_model.altitude!.round()} m, precizie '
                      '±${_model.accuracy!.round()} m, la ora '
                      '${TimeOfDay.fromDateTime(fix!).format(context)}',
                    ),
              trailing: here == null
                  ? null
                  : IconButton(
                      tooltip: 'Copiază coordonatele',
                      icon: const Icon(Icons.copy),
                      onPressed: () => Clipboard.setData(
                        ClipboardData(text: _coordinates(here)),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _menuSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.file_open),
              title: const Text('Importă GPX'),
              onTap: () {
                Navigator.pop(context);
                _importGpx();
              },
            ),
            ListTile(
              leading: const Icon(Icons.route),
              title: const Text('Trasee salvate'),
              onTap: () {
                Navigator.pop(context);
                _savedSheet();
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Despre hartă'),
              onTap: () {
                Navigator.pop(context);
                _about();
              },
            ),
          ],
        ),
      ),
    );
  }

  void _savedSheet() {
    final store = _model.store;
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => StatefulBuilder(
        builder: (context, refresh) => SafeArea(
          child: FutureBuilder(
            future: store.list(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return ListTile(
                  title: Text('Traseele nu se pot citi: ${snapshot.error}'),
                );
              }
              final names = snapshot.data;
              if (names == null) return const LinearProgressIndicator();
              if (names.isEmpty) {
                return const ListTile(
                  title: Text('Nu ai încă trasee salvate.'),
                );
              }
              return ListView(
                shrinkWrap: true,
                children: [
                  for (final name in names)
                    ListTile(
                      title: Text(_trackTitle(name)),
                      onTap: () async {
                        Navigator.pop(sheet);
                        try {
                          _followGpx(parseGpx(await store.read(name)));
                        } catch (e) {
                          if (mounted) _say('Traseul nu se poate deschide: $e');
                        }
                      },
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Builder(
                            builder: (context) => IconButton(
                              tooltip: 'Trimite',
                              icon: const Icon(Icons.share),
                              onPressed: () => _share(context, name),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Șterge',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              if (await _confirmDelete(name)) {
                                await store.delete(name);
                                if (context.mounted) refresh(() {});
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<bool> _confirmDelete(String name) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Ștergi traseul?'),
          content: Text(_trackTitle(name)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Renunță'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Șterge'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _share(BuildContext button, String name) async {
    // iPad cere zona de unde pornește fereastra de partajare.
    final box = button.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero) & box.size;
    try {
      final data = utf8.encode(await _model.store.read(name));
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              data,
              name: '$name.gpx',
              mimeType: 'application/gpx+xml',
            ),
          ],
          fileNameOverrides: ['$name.gpx'],
          sharePositionOrigin: origin,
        ),
      );
    } catch (e) {
      if (mounted) _say('Traseul nu se poate trimite: $e');
    }
  }

  void _about() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Despre hartă'),
        content: const SingleChildScrollView(
          child: Text(
            'Potecile pot fi incomplete, vechi sau greșite, iar marcajul apare doar '
            'unde este notat în date. Refugiile de pe hartă nu sunt o listă completă. '
            'Timpul estimat nu include pauze și nu ține cont de zăpadă. Ia și o hartă '
            'tipărită și verifică starea traseelor la Salvamont.\n\n'
            'Altitudinea este aproximativă: de obicei cu circa 20 m sub cea reală pe '
            'vârfuri, iar pe cele ascuțite până la 45 m.\n\n'
            'Linie plină: potecă cu marcaj cunoscut.\n'
            'Linie întreruptă mov: potecă fără marcaj în date.\n'
            'Linie întreruptă maro: drum forestier.\n\n'
            'Date: © contribuitorii OpenStreetMap (ODbL), Overture Maps Foundation. '
            'Relief: Mapzen Terrain Tiles, date SRTM/NASA și EU-DEM/Copernicus.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Închide'),
          ),
        ],
      ),
    );
  }

  // --- Interfață ----------------------------------------------------------

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        _buildMap(),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: ListenableBuilder(
              listenable: _model,
              builder: (context, _) => Column(
                children: [
                  _StatusBar(_model),
                  if (_device.needsInstall && !_hideInstall)
                    _InstallCard(
                      onClose: () => setState(() => _hideInstall = true),
                    )
                  else
                    _OfflineCard(_device),
                  if (_model.offRoute) _OffRouteBanner(_model.routeDistance!),
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomRight,
                      child: SingleChildScrollView(child: _buttons()),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_model.route != null)
                    _RoutePanel(_model, onShow: _showRoute),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _buildMap() => FlutterMap(
    mapController: _map,
    options: MapOptions(
      initialCenter: const LatLng(47.575, 24.76),
      initialZoom: 12,
      minZoom: 11,
      maxZoom: 18,
      backgroundColor: const Color(0xFFE6E4D6),
      cameraConstraint: CameraConstraint.containCenter(bounds: mapBounds),
      onPositionChanged: (_, byUser) {
        if (byUser && _tracking) setState(() => _tracking = false);
      },
      onTap: (_, _) {
        final hit = _hits.value;
        if (hit != null && hit.hitValues.isNotEmpty) {
          _trailSheet(hit.hitValues.first);
        }
      },
      onLongPress: (_, p) {
        if (mapBounds.contains(p)) _pointSheet(p);
      },
    ),
    children: [
      TileLayer(
        tileProvider: widget.data.tiles,
        tileDimension: 512,
        zoomOffset: -1,
        minNativeZoom: 11,
        maxNativeZoom: 15,
        maxZoom: 18,
      ),
      _TrailLayer(_trails, _hits),
      ListenableBuilder(
        listenable: _model,
        builder: (context, _) => PolylineLayer(
          polylines: [
            if (_model.route case final route?)
              Polyline(
                points: route.points,
                color: _routeColor.withValues(alpha: 0.75),
                strokeWidth: 7,
              ),
            if (_model.recorded.length > 1)
              Polyline(
                points: [for (final p in _model.recorded) p.point],
                color: _recordColor,
                strokeWidth: 4,
              ),
          ],
        ),
      ),
      PoiLayer(widget.data.pois),
      ListenableBuilder(
        listenable: _model,
        builder: (context, _) => _PositionLayer(_model, _start),
      ),
      const Align(
        alignment: Alignment.bottomLeft,
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.all(4),
            child: Text(
              '© OpenStreetMap, Overture Maps',
              style: TextStyle(fontSize: 10, color: Colors.black54),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _buttons() {
    Widget button(
      String tip,
      IconData icon,
      VoidCallback onPressed, {
      Color? color,
    }) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: FloatingActionButton(
        heroTag: tip,
        tooltip: tip,
        mini: true,
        backgroundColor: color,
        foregroundColor: color == null ? null : Colors.white,
        onPressed: onPressed,
        child: Icon(icon),
      ),
    );
    final recording = _model.recording;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(
          'Urgență',
          Icons.sos,
          _emergencySheet,
          color: Colors.red.shade700,
        ),
        button('Meniu', Icons.menu, _menuSheet),
        button('Nordul sus', Icons.explore, () => _map.rotate(0)),
        button(
          recording ? 'Oprește înregistrarea' : 'Înregistrează traseul',
          recording ? Icons.stop : Icons.fiber_manual_record,
          recording ? _finishRecording : _record,
          color: recording ? _recordColor : null,
        ),
        button(
          'Poziția mea',
          _tracking ? Icons.gps_fixed : Icons.gps_not_fixed,
          _locate,
        ),
      ],
    );
  }
}

class _TrailLayer extends StatelessWidget {
  const _TrailLayer(this.lines, this.hits);

  final List<Polyline<TrailEdge>> lines;
  final LayerHitNotifier<TrailEdge> hits;

  @override
  Widget build(BuildContext context) {
    final zoom = MapCamera.of(context).zoom;
    return PolylineLayer(
      polylines: [
        for (final line in lines)
          if (trailVisible(line.hitValue!, zoom)) line,
      ],
      hitNotifier: hits,
    );
  }
}

class _PositionLayer extends StatelessWidget {
  const _PositionLayer(this.model, this.start);

  final NavigatorModel model;
  final LatLng? start;

  @override
  Widget build(BuildContext context) {
    final here = model.location;
    final heading = model.heading;
    return Stack(
      children: [
        if (here != null)
          CircleLayer(
            circles: [
              CircleMarker(
                point: here,
                radius: model.accuracy!,
                useRadiusInMeter: true,
                color: Colors.blue.withValues(alpha: 0.15),
                borderColor: Colors.blue.withValues(alpha: 0.4),
                borderStrokeWidth: 1,
              ),
            ],
          ),
        MarkerLayer(
          markers: [
            if (start case final p?)
              Marker(
                point: p,
                rotate: true,
                child: const Icon(Icons.trip_origin, color: _routeColor),
              ),
            if (here != null)
              Marker(
                point: here,
                width: 44,
                height: 44,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (heading != null)
                      Transform.rotate(
                        angle: heading * pi / 180,
                        child: const Align(
                          alignment: Alignment.topCenter,
                          child: Icon(
                            Icons.navigation,
                            size: 16,
                            color: Color(0xFF0D47A1),
                          ),
                        ),
                      ),
                    Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1976D2),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [
                          BoxShadow(blurRadius: 4, color: Colors.black45),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar(this.model);

  final NavigatorModel model;

  @override
  Widget build(BuildContext context) {
    final altitude = model.altitude;
    final heading = model.heading;
    final text = model.problem != null
        ? model.problem!
        : altitude == null
        ? 'Se caută semnal GPS…'
        : [
            '≈ ${altitude.round()} m',
            'GPS ±${model.accuracy!.round()} m',
            if (heading != null) _direction(heading),
            if (model.recording)
              'REC ${formatDistance(pathLength([for (final p in model.recorded) p.point]))}',
          ].join('   ');
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      ),
    );
  }
}

/// Pe iPhone, aplicația de pe ecranul principal are stocare proprie: harta
/// trebuie salvată acolo, nu în Safari.
class _InstallCard extends StatelessWidget {
  const _InstallCard({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(top: 8),
    child: ListTile(
      title: const Text('Instalează înainte să pleci'),
      subtitle: const Text(
        'În Safari apasă Partajează, apoi „Adaugă la ecranul principal”. '
        'Deschide aplicația de pe ecranul principal cât ai internet și '
        'așteaptă mesajul că harta este salvată.',
      ),
      trailing: IconButton(
        tooltip: 'Închide',
        icon: const Icon(Icons.close),
        onPressed: onClose,
      ),
    ),
  );
}

class _OfflineCard extends StatelessWidget {
  const _OfflineCard(this.device);

  final Device device;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: device.offline,
    builder: (context, state, _) => switch (state) {
      OfflineReady() || OfflineChecking() => const SizedBox.shrink(),
      OfflineSaving(:final progress) => Card(
        margin: const EdgeInsets.only(top: 8),
        child: ListTile(
          title: Text('Se salvează harta: ${(progress * 100).round()}%'),
          subtitle: const Text('Nu închide aplicația și păstrează internetul.'),
        ),
      ),
      OfflineFailed() => Card(
        color: Theme.of(context).colorScheme.errorContainer,
        margin: const EdgeInsets.only(top: 8),
        child: ListTile(
          title: const Text('Harta nu este salvată pe telefon'),
          subtitle: const Text('Fără internet, aplicația nu va porni.'),
          trailing: TextButton(
            onPressed: device.retryOffline,
            child: const Text('Reîncearcă'),
          ),
        ),
      ),
    },
  );
}

class _OffRouteBanner extends StatelessWidget {
  const _OffRouteBanner(this.distance);

  final double distance;

  @override
  Widget build(BuildContext context) => Card(
    color: Colors.red.shade700,
    margin: const EdgeInsets.only(top: 8),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Text(
        'Te-ai abătut: ești la ${formatDistance(distance)} de traseu',
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

class _RoutePanel extends StatelessWidget {
  const _RoutePanel(this.model, {required this.onShow});

  final NavigatorModel model;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final route = model.route!;
    final stats = route.stats;
    final remaining = model.remaining;
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        onTap: onShow,
        title: Text('${formatDistance(stats.distance)}   ${_climb(stats)}'),
        subtitle: Text(
          [
            route.name,
            '~${formatDuration(stats.walkingTime)}',
            if (remaining != null && !model.offRoute)
              'rămași ${formatDistance(remaining)}',
          ].join(' · '),
        ),
        trailing: IconButton(
          tooltip: 'Închide traseul',
          icon: const Icon(Icons.close),
          onPressed: model.stopFollowing,
        ),
      ),
    );
  }
}

// Fără săgeți: fontul inclus în varianta web nu le conține.
String _climb(PathStats s) =>
    '+${s.ascent.round()} m / \u2212${s.descent.round()} m';

String _coordinates(LatLng p) =>
    '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}';

String _trackTitle(String name) => name.replaceAll('_', ', ');

String _direction(double heading) {
  const names = ['N', 'NE', 'E', 'SE', 'S', 'SV', 'V', 'NV'];
  final degrees = (heading % 360).round() % 360;
  return '$degrees° ${names[(degrees / 45).round() % 8]}';
}
