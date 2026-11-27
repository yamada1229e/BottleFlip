import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import 'sensor.dart';
import 'storage.dart';

class PracticeSession {
  const PracticeSession(this.id, this.mode, this.playerId);
  final String id;
  final CaptureMode mode;
  final String? playerId;

  PracticeSession assign(String? player) => PracticeSession(id, mode, player);
}

class AppEvent {
  const AppEvent({this.notice, this.badges = const [], this.error});
  final Notice? notice;
  final List<BadgeProgress> badges;
  final Object? error;
}

class FlipController extends ChangeNotifier {
  FlipController({
    required this._store,
    required this._data,
    required SensorDevice sensor,
    required this._engine,
    this._clock = DateTime.now,
  }) : _sensor = sensor {
    _status = sensor.status;
    _statuses = sensor.statusChanges.listen(_onStatus);
    _captures = sensor.captures.listen((capture) {
      final current = session;
      if (current?.mode != CaptureMode.automatic ||
          !preferences.demoEnabled && sensor.isDemo) {
        return;
      }
      unawaited(
        _report(Future.sync(() => _add(_fromCapture(capture, current!)))),
      );
    });
  }

  final FlipStore _store;
  final SensorDevice _sensor;
  final JudgmentEngine _engine;
  final DateTime Function() _clock;
  final _random = Random.secure();
  final _events = StreamController<AppEvent>.broadcast();
  late final StreamSubscription<DeviceStatus> _statuses;
  late final StreamSubscription<SensorCapture> _captures;
  late DeviceStatus _status;
  Timer? _reconnect;
  Future<void> _writes = Future.value();
  bool _disposed = false;
  int _counter = 0;
  FlipData _data;
  PracticeSession? session;

  FlipData get data => _data;
  bool get canUndoRestore => _store.hasPrevious;
  Preferences get preferences => _data.preferences;
  List<Player> get players => _data.players;
  DateTime get now => _clock();
  DeviceStatus get status => _status;
  String get deviceName => _sensor.name;
  String get deviceId => _sensor.id;
  bool get isDemoDevice => _sensor.isDemo;
  Stream<SensorFrame> get liveFrames => _sensor.liveFrames;
  Stream<AppEvent> get events => _events.stream;

  Player? player(String? id) {
    for (final player in players) {
      if (player.id == id) return player;
    }
    return null;
  }

  String _id() {
    final timestamp = now.microsecondsSinceEpoch.toString();
    final sequence = (_counter++).toRadixString(36).padLeft(6, '0');
    return '$timestamp-$sequence-${_random.nextInt(0x7fffffff).toRadixString(36)}';
  }

  Future<void> _write(
    FlipData Function(FlipData) update, {
    bool announce = false,
    SnapshotWrite kind = SnapshotWrite.save,
  }) {
    final work = _writes.then((_) async {
      final previous = _data;
      final next = update(previous);
      if (identical(next, previous)) return;
      try {
        await _store.save(next, kind: kind);
      } on SnapshotConflict catch (conflict) {
        _data = conflict.latest;
        if (!_disposed) notifyListeners();
        rethrow;
      }
      _data = next;
      if (_disposed) return;
      notifyListeners();
      if (announce) _newAchievements(previous, next);
    });
    _writes = work.then((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }

  void _newAchievements(FlipData before, FlipData after) {
    final newBadges = <BadgeDefinition, BadgeProgress>{};
    for (final id in {null, ...after.players.map((value) => value.id)}) {
      final old = achievements(
        id == null
            ? before.records
            : before.records.where((r) => r.playerId == id),
      );
      final next = achievements(
        id == null
            ? after.records
            : after.records.where((r) => r.playerId == id),
      );
      for (var i = 0; i < next.length; i++) {
        if (next[i].unlocked && !old[i].unlocked) {
          newBadges[next[i].badge] = next[i];
        }
      }
    }
    if (newBadges.isEmpty) return;
    if (preferences.notices.contains(Notice.achievement)) {
      _events.add(
        AppEvent(notice: Notice.achievement, badges: newBadges.values.toList()),
      );
    }
  }

  void _notice(Notice kind) {
    if (!_disposed && preferences.notices.contains(kind)) {
      _events.add(AppEvent(notice: kind));
    }
  }

  Future<void> _report(Future<void> operation) async {
    try {
      await operation;
    } catch (error) {
      if (!_disposed) _events.add(AppEvent(error: error));
    }
  }

  Future<void> setPreferences(Preferences Function(Preferences) update) async {
    late Preferences previous;
    await _write((data) {
      previous = data.preferences;
      return data.copyWith(preferences: update(previous));
    });
    if (previous.demoEnabled && !preferences.demoEnabled && _sensor.isDemo) {
      await disconnect();
      if (session != null) await finish();
    }
    if (!previous.autoSync && preferences.autoSync && status.connected) {
      await sync();
    }
  }

  Future<void> savePlayer(String? id, String name, int avatar, int color) {
    final player = Player(id ?? _id(), name.trim(), avatar, color);
    return _write((data) {
      final validated = Player.fromJson(player.toJson());
      return data.copyWith(
        players: [
          for (final existing in data.players)
            existing.id == id ? validated : existing,
          if (!data.players.any((existing) => existing.id == id)) validated,
        ],
      );
    });
  }

  Future<void> deletePlayer(String id) async {
    await _write(
      (data) => data.copyWith(
        players: data.players.where((p) => p.id != id),
        records: data.records.map((r) => r.playerId == id ? r.assign(null) : r),
        pending: data.pending.map((r) => r.playerId == id ? r.assign(null) : r),
      ),
    );
    if (session?.playerId == id) {
      session = session?.assign(null);
      notifyListeners();
    }
  }

  Future<void> start(CaptureMode mode, String? playerId) async {
    if (mode == CaptureMode.manual) {
      throw ArgumentError('Manual capture is unavailable');
    }
    if (session != null) return;
    if (_sensor.isDemo && !preferences.demoEnabled) {
      await setPreferences((p) => p.copyWith(demoEnabled: true));
    }
    if (mode == CaptureMode.automatic && !status.connected) await connect();
    session = PracticeSession(_id(), mode, player(playerId)?.id);
    notifyListeners();
  }

  Future<PracticeSession?> finish() async {
    final previous = session;
    session = null;
    notifyListeners();
    await _writes;
    return previous;
  }

  Future<void> simulate({ValueChanged<FlipRecord>? onCaptured}) async {
    final active = session;
    final sensor = _sensor;
    if (active == null || sensor is! DemoSensor || !preferences.demoEnabled) {
      throw StateError('No demo session');
    }
    final offline = active.mode == CaptureMode.offline;
    final capture = sensor.simulate(
      '${sensor.id}:${_id()}',
      now,
      offline: offline,
    );
    final record = _fromCapture(capture, active);
    onCaptured?.call(record);
    await _add(record, pending: offline);
    if (offline) {
      // Once saved, the demo queue lives in the app's local storage.
      await _report(() async {
        await sensor.acknowledge([capture.id]);
        if (preferences.autoSync && status.connected) await sync(notify: false);
      }());
    }
  }

  FlipRecord _fromCapture(SensorCapture capture, PracticeSession active) {
    final trace = capture.trace;
    trace.validateMeasurements();
    return FlipRecord(
      id: capture.id,
      at: capture.at,
      sessionId: active.id,
      playerId: active.playerId,
      mode: active.mode,
      original: _engine.judge(capture.trace),
      engineVersion: _engine.version,
      trace: trace,
    );
  }

  Future<void> _add(FlipRecord record, {bool pending = false}) =>
      _write((data) {
        if (data.records.any((r) => r.id == record.id) ||
            data.pending.any((r) => r.id == record.id)) {
          return data;
        }
        final normalized = record.assign(player(record.playerId)?.id);
        return pending
            ? data.copyWith(pending: [...data.pending, normalized])
            : data.copyWith(records: [...data.records, normalized]);
      }, announce: !pending);

  FlipRecord? record(String id) =>
      data.records.reversed.where((record) => record.id == id).firstOrNull ??
      data.pending.reversed.where((record) => record.id == id).firstOrNull;

  Future<void> edit(String id, Outcome outcome, String? playerId) =>
      _write((data) {
        final changedAt = now;
        final assigned = player(playerId)?.id;
        FlipRecord revise(FlipRecord record) => record.id == id
            ? record.correct(outcome, changedAt).assign(assigned)
            : record;
        return data.copyWith(
          records: data.records.map(revise),
          pending: data.pending.map(revise),
        );
      }, announce: true);

  Future<void> assignSession(String id, String? playerId) {
    return _write((data) {
      final assigned = player(playerId)?.id;
      return data.copyWith(
        records: data.records.map(
          (r) => r.sessionId == id ? r.assign(assigned) : r,
        ),
        pending: data.pending.map(
          (r) => r.sessionId == id ? r.assign(assigned) : r,
        ),
      );
    }, announce: true);
  }

  Future<void> deleteRecord(String id) => _write(
    (data) => data.copyWith(records: data.records.where((r) => r.id != id)),
  );

  Future<void> connect() async {
    if (_sensor.isDemo && !preferences.demoEnabled) {
      throw StateError('Demo mode disabled');
    }
    _reconnect?.cancel();
    await _sensor.connect();
    if (preferences.autoSync) await sync();
  }

  Future<void> disconnect() async {
    _reconnect?.cancel();
    await _sensor.disconnect();
  }

  Future<void> calibrate() => _sensor.calibrate();

  void previewMotion() {
    final sensor = _sensor;
    if (sensor is DemoSensor) sensor.previewMotion();
  }

  void simulateDrop() {
    final sensor = _sensor;
    if (sensor is DemoSensor) sensor.simulateDrop();
  }

  void _onStatus(DeviceStatus next) {
    final previous = _status;
    _status = next;
    if (next.battery != null &&
        next.battery! <= 20 &&
        (previous.battery ?? 100) > 20) {
      _notice(Notice.lowBattery);
    }
    if (next.unexpected) {
      _notice(Notice.disconnected);
      if (preferences.autoReconnect) {
        _reconnect?.cancel();
        _reconnect = Timer(const Duration(seconds: 2), () {
          if (preferences.autoReconnect) unawaited(_report(connect()));
        });
      }
    }
    notifyListeners();
  }

  Future<int> sync({bool notify = true}) async {
    if (!_sensor.status.connected) throw StateError('Disconnected');
    final offline = await _sensor.readOffline();
    var count = 0;
    await _write((data) {
      final known = data.records.map((record) => record.id).toSet();
      final uploaded = <FlipRecord>[
        for (final record in data.pending)
          if (known.add(record.id)) record,
        for (final capture in offline)
          if (known.add(capture.id))
            _fromCapture(
              capture,
              PracticeSession(
                '${_sensor.id}:offline',
                CaptureMode.offline,
                null,
              ),
            ),
      ];
      count = uploaded.length;
      return uploaded.isEmpty && data.pending.isEmpty
          ? data
          : data.copyWith(records: [...data.records, ...uploaded], pending: []);
    }, announce: true);
    await _sensor.acknowledge(offline.map((capture) => capture.id));
    if (notify && count > 0) _notice(Notice.synced);
    return count;
  }

  Future<void> _replace(
    FlipData Function(FlipData) update,
    SnapshotWrite kind,
  ) async {
    await _write(update, kind: kind);
    session = null;
    final sensor = _sensor;
    if (sensor is DemoSensor) sensor.discardOffline();
    if (!preferences.demoEnabled) await disconnect();
    if (!_disposed) notifyListeners();
  }

  Future<void> restore(FlipData data) =>
      _replace((_) => data, SnapshotWrite.restore);

  Future<void> undoRestore() =>
      _replace((_) => _store.loadPrevious(), SnapshotWrite.undoRestore);

  Future<void> erase() => _replace((_) => FlipData(), SnapshotWrite.erase);

  @override
  void dispose() {
    _disposed = true;
    _reconnect?.cancel();
    _statuses.cancel();
    _captures.cancel();
    _events.close();
    _sensor.dispose();
    super.dispose();
  }
}
