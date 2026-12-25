import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'device_phone.dart' if (dart.library.js_interop) 'device_browser.dart';
import 'map_data.dart';
import 'map_screen.dart';
import 'navigator_model.dart';
import 'track_store_file.dart'
    if (dart.library.js_interop) 'device_browser.dart';

void main() => runApp(const RodneiApp());

class RodneiApp extends StatelessWidget {
  const RodneiApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Rodnei Explorer',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2E5E3E)),
    ),
    home: const _Loader(),
  );
}

class _Loader extends StatefulWidget {
  const _Loader();

  @override
  State<_Loader> createState() => _LoaderState();
}

class _LoaderState extends State<_Loader> {
  late final _ready = _load();

  Future<(MapData, NavigatorModel)> _load() async {
    final (data, store) = await (
      MapData.load(rootBundle),
      openTrackStore(),
    ).wait;
    return (
      data,
      await NavigatorModel.open(data.terrain, store, createDevice()),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _ready,
    builder: (context, snapshot) {
      if (snapshot.data case (final data, final model)) {
        return MapScreen(data: data, model: model);
      }
      return Scaffold(
        body: Center(
          child: snapshot.hasError
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Harta nu s-a putut încărca: ${snapshot.error}'),
                )
              : const CircularProgressIndicator(),
        ),
      );
    },
  );
}
