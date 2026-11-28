import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../domain/models.dart';
import 'pwa_info.dart';

@JS('bottleFlipPwaState')
external _PwaState _state();

extension type _PwaState(JSObject _) implements JSObject {
  external bool get supported;
  external bool get installed;
  external bool get installable;
  external bool get offlineReady;
  external bool get updateReady;
  external bool get offlineIssue;
  external bool get extrasReady;
  external bool get preparing;
}

@JS('bottleFlipInstall')
external JSPromise<JSBoolean> _install();

@JS('bottleFlipCheckUpdate')
external JSPromise<JSAny?> _checkUpdate(bool force);

@JS('bottleFlipPrepareOffline')
external JSPromise<JSAny?> _prepareOffline();

Future<void> prepareOffline() async {
  await _prepareOffline().toDart;
}

@JS('bottleFlipBadge')
external void setAppBadge(int count);

@JS('bottleFlipEnableSound')
external void enableSound(bool value);

@JS('bottleFlipPlaySound')
external void _playSound(String name);

PwaInfo pwaInfo() {
  final state = _state();
  return PwaInfo(
    supported: state.supported,
    installed: state.installed,
    installable: state.installable,
    offlineReady: state.offlineReady,
    updateReady: state.updateReady,
    offlineIssue: state.offlineIssue,
    extrasReady: state.extrasReady,
    preparing: state.preparing,
  );
}

Stream<void> pwaChanges() {
  final events = StreamController<void>();
  final listener = ((web.Event _) => events.add(null)).toJS;
  const name = 'bottleflip-pwa-change';
  events.onListen = () => web.window.addEventListener(name, listener);
  events.onCancel = () => web.window.removeEventListener(name, listener);
  return events.stream;
}

Future<bool> installApp() async => (await _install().toDart).toDart;

Future<void> checkForUpdate() async {
  await _checkUpdate(true).toDart;
}

void playSound(AppSound sound) => _playSound(sound.name);
