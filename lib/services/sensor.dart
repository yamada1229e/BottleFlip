import 'dart:async';
import 'dart:math';

import '../domain/models.dart';

class DeviceStatus {
  const DeviceStatus({
    required this.connected,
    this.battery,
    this.unexpected = false,
  });

  final bool connected, unexpected;
  final int? battery;
}

class SensorCapture {
  const SensorCapture(this.id, this.at, this.trace);

  final String id;
  final DateTime at;
  final SensorTrace trace;
}

/// A hardware adapter can deliver live captures and stable IDs for previously
/// recorded captures. Acknowledgement comes after the app has saved those IDs.
abstract interface class SensorDevice {
  String get id;
  String get name;
  bool get isDemo;
  DeviceStatus get status;
  Stream<DeviceStatus> get statusChanges;
  Stream<SensorFrame> get liveFrames;
  Stream<SensorCapture> get captures;
  Future<void> connect();
  Future<void> disconnect();
  Future<void> calibrate();
  Future<List<SensorCapture>> readOffline();
  Future<void> acknowledge(Iterable<String> ids);
  void dispose();
}

abstract interface class JudgmentEngine {
  String get version;
  Outcome judge(SensorTrace trace);
}

/// Classifies the synthetic feature ranges produced by DemoSensor.
class DemoJudgment implements JudgmentEngine {
  const DemoJudgment();

  @override
  String get version => 'demo-1';

  @override
  Outcome judge(SensorTrace trace) {
    if (!trace.isDemo) throw ArgumentError('Expected synthetic sensor data');
    if (trace.peakG < 1.8 || trace.rotations < 0.6) return Outcome.excluded;
    if (trace.impactG < 2 || trace.restMs < 350) return Outcome.miss;
    if (trace.gravityZ >= 0.8) return Outcome.upright;
    if (trace.gravityZ <= -0.8) return Outcome.cap;
    return Outcome.miss;
  }
}

class DemoSensor implements SensorDevice {
  DemoSensor({Random? random}) : _random = random ?? Random();

  final Random _random;
  final _statuses = StreamController<DeviceStatus>.broadcast();
  final _frames = StreamController<SensorFrame>.broadcast();
  final _offline = <SensorCapture>[];
  Timer? _timer;
  bool _connected = false;
  int _battery = 82;
  int _ms = 0;
  double _bias = 0.12;
  List<SensorFrame> _replay = [];
  int _replayIndex = 0;

  @override
  String get id => 'DEMO-BF-01';
  @override
  String get name => 'BottleFlip Demo';
  @override
  bool get isDemo => true;
  @override
  DeviceStatus get status => DeviceStatus(
    connected: _connected,
    battery: _connected ? _battery : null,
  );
  @override
  Stream<DeviceStatus> get statusChanges => _statuses.stream;
  @override
  Stream<SensorFrame> get liveFrames => _frames.stream;
  @override
  Stream<SensorCapture> get captures => const Stream.empty();

  @override
  Future<void> connect() async {
    if (_connected) return;
    _connected = true;
    _statuses.add(status);
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      _ms += 100;
      final frame = _replayIndex < _replay.length
          ? _replay[_replayIndex++]
          : null;
      _frames.add(
        SensorFrame(
          _ms,
          frame?.ax ?? _noise(),
          frame?.ay ?? _noise(),
          frame?.az ?? 1 + _bias + _noise(),
          frame?.gx ?? _noise() * 20,
          frame?.gy ?? _noise() * 20,
          frame?.gz ?? _noise() * 20,
        ),
      );
    });
  }

  @override
  Future<void> disconnect() async => _disconnect(unexpected: false);

  void simulateDrop() => _disconnect(unexpected: true);

  void _disconnect({required bool unexpected}) {
    if (!_connected) return;
    _connected = false;
    _timer?.cancel();
    _replay = [];
    _statuses.add(DeviceStatus(connected: false, unexpected: unexpected));
  }

  @override
  Future<void> calibrate() async {
    if (!_connected) throw StateError('Disconnected');
    _bias = 0;
    _replay = [];
  }

  double _noise() => (_random.nextDouble() - 0.5) * 0.12;

  SensorCapture simulate(
    String recordId,
    DateTime at, {
    required bool offline,
  }) {
    if (!offline && !_connected) throw StateError('Disconnected');
    final trace = _generateTrace();
    final capture = SensorCapture(recordId, at, trace);
    if (offline) _offline.add(capture);
    if (_connected) {
      _replay = trace.frames;
      _replayIndex = 0;
      if (_battery > 1) _battery--;
      _statuses.add(status);
    }
    return capture;
  }

  void previewMotion() {
    if (!_connected) return;
    _replay = _generateTrace().frames;
    _replayIndex = 0;
  }

  void discardOffline() => _offline.clear();

  SensorTrace _generateTrace() {
    final roll = _random.nextInt(100);
    final still = roll < 7;
    final cap = roll >= 84;
    final miss = !still && roll < 35;
    final airtime = still ? 0 : 370 + _random.nextInt(470);
    final peak = still ? 1.12 : 4 + _random.nextDouble() * 7;
    final rotations = still ? 0.12 : 0.85 + _random.nextDouble() * 0.45;
    final gravity = still
        ? 1.0
        : miss
        ? 0.17
        : cap
        ? -0.97
        : 0.98;
    final impact = still ? 1.1 : peak;
    final rest = miss ? 180 : 480 + _random.nextInt(420);
    final spin = airtime == 0 ? 0.0 : rotations * 360000 / airtime;
    final frames = [
      for (var i = 0; i < 18; i++)
        SensorFrame(
          (i * (airtime + 600) / 17).round(),
          _noise(),
          _noise(),
          i == 11
              ? impact
              : i > 11
              ? gravity
              : i < 3
              ? 1 + _noise()
              : _noise(),
          i >= 3 && i < 11 ? spin : _noise(),
          _noise() * 12,
          _noise() * 12,
        ),
    ];
    return SensorTrace(
      deviceId: id,
      isDemo: true,
      peakG: peak,
      airtimeMs: airtime,
      rotations: rotations,
      impactG: impact,
      restMs: rest,
      gravityZ: gravity,
      frames: frames,
    );
  }

  @override
  Future<List<SensorCapture>> readOffline() async =>
      List.unmodifiable(_offline);
  @override
  Future<void> acknowledge(Iterable<String> ids) async {
    final seen = ids.toSet();
    _offline.removeWhere((capture) => seen.contains(capture.id));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _statuses.close();
    _frames.close();
  }
}
