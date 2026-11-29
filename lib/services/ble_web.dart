import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'capture_errors_web.dart';
import 'capture_ports.dart';

extension type _Bluetooth(JSObject _) implements JSObject {
  external JSPromise<_Device> requestDevice(JSObject options);
}

extension type _Device(JSObject _) implements web.EventTarget {
  external String? get name;
  external _Gatt? get gatt;
}

extension type _Gatt(JSObject _) implements JSObject {
  external bool get connected;
  external JSPromise<_Gatt> connect();
  external void disconnect();
  external JSPromise<_Service> getPrimaryService(String id);
}

extension type _Service(JSObject _) implements JSObject {
  external JSPromise<_Characteristic> getCharacteristic(String id);
}

extension type _Characteristic(JSObject _) implements web.EventTarget {
  external JSDataView? get value;
  external JSPromise<JSDataView> readValue();
  external JSPromise<_Characteristic> startNotifications();
}

BlePort createBle({List<BleProfile> profiles = const []}) =>
    _BrowserBle(profiles);

class _BrowserBle implements BlePort {
  _BrowserBle(List<BleProfile> profiles)
    : _profiles = List.unmodifiable(profiles);
  final List<BleProfile> _profiles;
  final _status = StreamController<BleStatus>.broadcast();
  final _samples = StreamController<MotionSample>.broadcast();
  BleStatus _current = const BleStatus();
  _Device? _device;
  _Characteristic? _characteristic;
  JSFunction? _onSample, _onDisconnect;
  bool _connecting = false, _disposed = false;
  int _generation = 0;

  @override
  CaptureIssue? get unavailable => browserSupport('bluetooth');
  @override
  BleStatus get status => _current;
  @override
  Stream<BleStatus> get changes => _status.stream;
  @override
  Stream<MotionSample> get samples => _samples.stream;

  void _emit(BleStatus value) {
    _current = value;
    if (!_disposed) _status.add(value);
  }

  @override
  Future<void> select() async {
    if (unavailable case final issue?) throw CaptureException(issue);
    if (_connecting || _current.connected) {
      throw const CaptureException(CaptureIssue.busy);
    }
    _connecting = true;
    final generation = ++_generation;
    try {
      final bluetooth = _Bluetooth(
        web.window.navigator.getProperty<JSObject>('bluetooth'.toJS),
      );
      // Known profiles grant only their declared services. With no vendor
      // profile the chooser can establish GATT and read the standard battery.
      final device = await bluetooth
          .requestDevice(
            {
                  if (_profiles.isEmpty)
                    'acceptAllDevices': true
                  else
                    'filters': [
                      for (final service
                          in _profiles.map((row) => row.service).toSet())
                        {
                          'services': [service],
                        },
                    ],
                  'optionalServices': ['battery_service'],
                }.jsify()!
                as JSObject,
          )
          .toDart;
      if (_generation != generation || _disposed) return;
      _unbindDevice();
      _device = device;
      _onDisconnect = ((web.Event _) {
        _unbindSamples();
        if (_current.connected) {
          _emit(BleStatus(name: device.name, issue: CaptureIssue.disconnected));
        }
      }).toJS;
      device.addEventListener('gattserverdisconnected', _onDisconnect);
      await _attach(device, generation);
    } catch (error) {
      throw browserFailure(error);
    } finally {
      _connecting = false;
    }
  }

  @override
  Future<void> reconnect() async {
    final device = _device;
    if (device == null) throw const CaptureException(CaptureIssue.disconnected);
    if (_current.connected) return;
    if (_connecting) throw const CaptureException(CaptureIssue.busy);
    _connecting = true;
    try {
      await _attach(device, ++_generation);
    } catch (error) {
      throw browserFailure(error, CaptureIssue.disconnected);
    } finally {
      _connecting = false;
    }
  }

  Future<void> _attach(_Device device, int generation) async {
    final gatt = device.gatt;
    if (gatt == null) throw const CaptureException(CaptureIssue.unavailable);
    final server = await gatt.connect().toDart;
    try {
      if (_disposed || generation != _generation) return;
      final profile = _profiles
          .where((item) => item.matches(device.name ?? ''))
          .firstOrNull;
      _emit(
        BleStatus(
          name: device.name,
          connected: true,
          issue: profile == null ? CaptureIssue.profileMissing : null,
        ),
      );
      int? battery;
      try {
        final service = await server
            .getPrimaryService('battery_service')
            .toDart;
        final characteristic = await service
            .getCharacteristic('battery_level')
            .toDart;
        final value = (await characteristic.readValue().toDart).toDart;
        if (value.lengthInBytes > 0 && value.getUint8(0) <= 100) {
          battery = value.getUint8(0);
        }
      } catch (_) {
        // Battery Service is optional.
      }
      if (_disposed || generation != _generation || !server.connected) return;
      if (profile == null) {
        _emit(
          BleStatus(
            name: device.name,
            connected: true,
            battery: battery,
            issue: CaptureIssue.profileMissing,
          ),
        );
        return;
      }
      final service = await server.getPrimaryService(profile.service).toDart;
      final characteristic = await service
          .getCharacteristic(profile.notifications)
          .toDart;
      await characteristic.startNotifications().toDart;
      if (_disposed || generation != _generation || !server.connected) return;
      _characteristic = characteristic;
      final budget = BleNotificationBudget();
      final clock = Stopwatch()..start();
      _onSample = ((web.Event _) {
        if (!budget.acceptPacket(clock.elapsedMilliseconds)) return;
        final view = characteristic.value?.toDart;
        if (view == null || view.lengthInBytes > 4096 || _disposed) return;
        try {
          final bytes = view.buffer.asUint8List(
            view.offsetInBytes,
            view.lengthInBytes,
          );
          for (final sample in profile.decode(bytes).take(128)) {
            if (!budget.acceptSample()) break;
            if (sample.valid) _samples.add(sample);
          }
        } catch (_) {
          _emit(
            BleStatus(
              name: device.name,
              connected: true,
              battery: battery,
              issue: CaptureIssue.invalidData,
            ),
          );
          _unbindSamples();
        }
      }).toJS;
      characteristic.addEventListener('characteristicvaluechanged', _onSample);
      _emit(
        BleStatus(
          name: device.name,
          connected: true,
          ready: true,
          battery: battery,
        ),
      );
    } catch (_) {
      server.disconnect();
      _emit(BleStatus(name: device.name, issue: CaptureIssue.invalidData));
      rethrow;
    } finally {
      if (_disposed || generation != _generation) server.disconnect();
    }
  }

  void _unbindSamples() {
    _characteristic?.removeEventListener(
      'characteristicvaluechanged',
      _onSample,
    );
    _characteristic = null;
    _onSample = null;
  }

  void _unbindDevice() {
    _unbindSamples();
    _device?.removeEventListener('gattserverdisconnected', _onDisconnect);
    _onDisconnect = null;
  }

  @override
  Future<void> disconnect() async {
    _generation++;
    _unbindSamples();
    _emit(const BleStatus());
    _device?.gatt?.disconnect();
  }

  @override
  void dispose() {
    _disposed = true;
    _unbindDevice();
    unawaited(disconnect());
    unawaited(_status.close());
    unawaited(_samples.close());
  }
}
