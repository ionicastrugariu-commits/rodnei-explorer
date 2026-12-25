import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:idb_shim/idb_browser.dart';
import 'package:web/web.dart' as web;

import 'device.dart';
import 'track_store.dart';
import 'track_store_idb.dart';

Device createDevice() => BrowserDevice();

Future<TrackStore> openTrackStore() async {
  // Cerem browserului să nu șteargă traseele când are puțin spațiu.
  try {
    await web.window.navigator.storage.persist().toDart;
  } catch (_) {
    // Lipsește în unele browsere; stocarea funcționează și fără.
  }
  return IdbTrackStore.open(idbFactoryNative);
}

/// Aplicația web, instalată pe ecranul principal sau deschisă în browser.
class BrowserDevice extends Device {
  BrowserDevice() {
    _listenForGestures();
    _listenForVisibility();
    // Safari cere acordul printr-o atingere; celelalte pornesc direct.
    if (!_compassNeedsConsent) _startCompass();
    unawaited(_saveForOffline());
  }

  final _headings = StreamController<double>.broadcast();
  final _resumed = StreamController<void>.broadcast();
  bool _compassWanted = false;
  bool _soundWanted = false;
  web.AudioContext? _audio;
  bool _awake = false;
  web.WakeLockSentinel? _wakeLock;

  @override
  final ValueNotifier<OfflineState> offline = ValueNotifier(
    const OfflineChecking(),
  );

  @override
  Stream<double> get headings => _headings.stream;

  @override
  Stream<void> get resumed => _resumed.stream;

  @override
  bool get worksInBackground => false;

  @override
  bool get needsInstall =>
      globalContext.getProperty<JSObject>('navigator'.toJS).has('standalone') &&
      !web.window.matchMedia('(display-mode: standalone)').matches &&
      web.window.navigator.maxTouchPoints > 0;

  @override
  LocationSettings locationSettings({
    required bool recording,
    required bool following,
  }) => WebSettings(accuracy: LocationAccuracy.best);

  // --- Acorduri care cer o atingere ---------------------------------------

  void _listenForGestures() {
    void onGesture(web.Event _) {
      if (_compassWanted) {
        _compassWanted = false;
        unawaited(_askCompass());
      }
      if (_soundWanted) {
        _soundWanted = false;
        final audio = _audio ??= web.AudioContext();
        unawaited(audio.resume().toDart.catchError((_) => null));
      }
    }

    // Flutter tratează atingerea la „pointerup”; aceste evenimente vin imediat
    // după, iar Safari le recunoaște drept acțiuni ale utilizatorului.
    for (final type in ['touchend', 'click']) {
      web.window.addEventListener(
        type,
        onGesture.toJS,
        web.AddEventListenerOptions(capture: true, passive: true),
      );
    }
  }

  // --- Busola -------------------------------------------------------------

  JSObject? get _orientationEvent =>
      globalContext.getProperty<JSObject?>('DeviceOrientationEvent'.toJS);

  bool get _compassNeedsConsent =>
      _orientationEvent?.has('requestPermission') ?? false;

  bool _compassStarted = false;

  @override
  void requestCompass() {
    if (_compassNeedsConsent && !_compassStarted) _compassWanted = true;
  }

  Future<void> _askCompass() async {
    try {
      final answer = await _orientationEvent!
          .callMethod<JSPromise<JSString>>('requestPermission'.toJS)
          .toDart;
      if (answer.toDart == 'granted') _startCompass();
    } catch (_) {
      // Fără acord, harta merge în continuare, dar fără busolă.
    }
  }

  void _startCompass() {
    if (_compassStarted) return;
    _compassStarted = true;
    void onOrientation(web.Event e) {
      final event = e as JSObject;
      final apple = event.getProperty<JSNumber?>('webkitCompassHeading'.toJS);
      if (apple != null) {
        // Safari dă o valoare negativă când busola nu este calibrată.
        if (apple.toDartDouble >= 0) _headings.add(apple.toDartDouble);
        return;
      }
      final absolute = event.getProperty<JSBoolean?>('absolute'.toJS);
      final alpha = event.getProperty<JSNumber?>('alpha'.toJS);
      if ((absolute?.toDart ?? false) && alpha != null) {
        _headings.add((360 - alpha.toDartDouble) % 360);
      }
    }

    for (final type in ['deviceorientation', 'deviceorientationabsolute']) {
      web.window.addEventListener(type, onOrientation.toJS);
    }
  }

  // --- Alerta sonoră ------------------------------------------------------

  @override
  Future<void> prepareAlerts() async => _soundWanted = true;

  @override
  Future<void> alert(String title, String body) async {
    final navigator = globalContext.getProperty<JSObject>('navigator'.toJS);
    if (navigator.has('vibrate')) {
      web.window.navigator.vibrate([400.toJS, 200.toJS, 400.toJS].toJS);
    }
    final audio = _audio;
    if (audio == null) return;
    for (var i = 0; i < 4; i++) {
      final at = audio.currentTime + i * 0.35;
      final tone = audio.createOscillator()..frequency.value = 880;
      final volume = audio.createGain()..gain.value = 0.6;
      tone.connect(volume);
      volume.connect(audio.destination);
      tone
        ..start(at)
        ..stop(at + 0.2);
    }
  }

  // --- Ecran aprins -------------------------------------------------------

  @override
  void keepAwake(bool on) {
    _awake = on;
    if (on) {
      unawaited(_lockScreen());
    } else {
      unawaited(_wakeLock?.release().toDart);
      _wakeLock = null;
    }
  }

  Future<void> _lockScreen() async {
    final navigator = globalContext.getProperty<JSObject>('navigator'.toJS);
    if (!navigator.has('wakeLock') || web.document.hidden) return;
    try {
      final lock = await web.window.navigator.wakeLock.request('screen').toDart;
      if (!_awake || (_wakeLock != null && !_wakeLock!.released)) {
        unawaited(lock.release().toDart);
      } else {
        _wakeLock = lock;
      }
    } catch (_) {
      // De exemplu în modul de consum redus; ecranul se va stinge normal.
    }
  }

  void _listenForVisibility() {
    web.document.addEventListener(
      'visibilitychange',
      ((web.Event _) {
        if (web.document.hidden) return;
        // Browserul eliberează blocarea ecranului la ascundere.
        if (_awake) unawaited(_lockScreen());
        _resumed.add(null);
      }).toJS,
    );
  }

  // --- Salvarea pentru offline --------------------------------------------

  @override
  void retryOffline() => unawaited(_saveForOffline());

  bool _listening = false;

  /// Vezi web/sw.js: lucrătorul descarcă fișierele lipsă și raportează.
  Future<void> _saveForOffline() async {
    final navigator = globalContext.getProperty<JSObject>('navigator'.toJS);
    if (!navigator.has('serviceWorker')) {
      offline.value = const OfflineFailed();
      return;
    }
    offline.value = const OfflineChecking();
    final workers = web.window.navigator.serviceWorker;
    if (!_listening) {
      _listening = true;
      workers.addEventListener(
        'message',
        ((web.MessageEvent e) {
          final data = e.data! as JSObject;
          final progress = data.getProperty<JSNumber?>('progress'.toJS);
          final ok = data.getProperty<JSBoolean?>('ok'.toJS)?.toDart;
          if (ok ?? false) {
            offline.value = const OfflineReady();
          } else if (ok == false) {
            offline.value = const OfflineFailed();
          } else if (progress != null && offline.value is! OfflineReady) {
            offline.value = OfflineSaving(progress.toDartDouble);
          }
        }).toJS,
      );
      workers.startMessages();
    }
    try {
      final registration = await workers
          .register(
            'sw.js'.toJS,
            web.RegistrationOptions(updateViaCache: 'none'),
          )
          .toDart;
      // La prima vizită nu există încă un lucrător activ: `ready` așteaptă
      // instalarea, iar un eșec este anunțat prin mesaj.
      final active =
          registration.active ?? (await workers.ready.toDart).active!;
      active.postMessage('verifica'.toJS);
    } catch (_) {
      // Fără internet, `register` poate eșua deși aplicația este salvată.
      final active = (await workers.getRegistration().toDart)?.active;
      if (active == null) {
        offline.value = const OfflineFailed();
      } else {
        active.postMessage('verifica'.toJS);
      }
    }
  }
}
