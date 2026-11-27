import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import 'capture_platform.dart';
import 'capture_ports.dart';
import 'judgment.dart';
import 'motion.dart';
import 'storage.dart';
import 'vision.dart';

class PracticeSession {
  const PracticeSession(
    this.id,
    this.mode,
    this.playerId, {
    this.bottle,
    this.waterMl,
  });
  final String id;
  final CaptureMode mode;
  final String? playerId;
  final BottleProfile? bottle;
  final int? waterMl;

  PracticeSession assign(String? player) =>
      PracticeSession(id, mode, player, bottle: bottle, waterMl: waterMl);
}

class AppEvent {
  const AppEvent({
    this.notice,
    this.badges = const [],
    this.error,
    this.interruption,
  });
  final Notice? notice;
  final List<BadgeProgress> badges;
  final Object? error;
  final CaptureIssue? interruption;
}

class FlipController extends ChangeNotifier {
  FlipController({
    required this._store,
    required this._data,
    CameraPort? camera,
    BlePort? ble,
    VideoLibrary? videos,
    this._inference,
    this._clock = DateTime.now,
  }) : camera = camera ?? createCamera(),
       ble = ble ?? createBle(),
       videos = videos ?? createVideoLibrary() {
    _bleStatus = this.ble.changes.listen(_onBle);
    _samples = this.ble.samples.listen(_onMotion);
    _cameraFault = this.camera.faults.listen(_onCameraFault);
  }

  final FlipStore _store;
  final CameraPort camera;
  final BlePort ble;
  final VideoLibrary videos;
  final BottleInference? _inference;
  final DateTime Function() _clock;
  final _random = Random.secure();
  final _events = StreamController<AppEvent>.broadcast();
  final _recentMotion = Queue<MotionSample>();
  late final StreamSubscription<BleStatus> _bleStatus;
  late final StreamSubscription<MotionSample> _samples;
  late final StreamSubscription<CaptureIssue> _cameraFault;
  Future<void> _writes = Future.value();
  Timer? _tick, _reconnect;
  Stopwatch? _sessionTime;
  DateTime? _started;
  MeasurementFusion? _fusion;
  SensorTimeline? _sensorTime;
  MotionFlipDetector? _motion;
  MotionCalibration? _calibration;
  VisionTracker? _vision;
  List<TrackedBottle> _targets = const [];
  bool _readingFrame = false;
  bool _replacing = false;
  bool _disposed = false;
  int _counter = 0;
  FlipData _data;
  PracticeSession? session;

  FlipData get data => _data;
  bool get canUndoRestore => _store.hasPrevious;
  Preferences get preferences => _data.preferences;
  List<Player> get players => _data.players;
  List<BottleProfile> get bottles => _data.bottles;
  DateTime get now => _clock();
  BleStatus get status => ble.status;
  bool get hasCameraModel => _inference != null;
  bool get calibrated => _calibration != null;
  List<TrackedBottle> get targets => _targets;
  Stream<AppEvent> get events => _events.stream;

  CaptureIssue? unavailable(CaptureMode mode) => switch (mode) {
    CaptureMode.camera =>
      camera.unavailable ??
          (hasCameraModel ? null : CaptureIssue.profileMissing),
    CaptureMode.ble =>
      ble.unavailable ?? (status.ready ? null : CaptureIssue.profileMissing),
    CaptureMode.hybrid =>
      unavailable(CaptureMode.camera) ?? unavailable(CaptureMode.ble),
    _ => CaptureIssue.unavailable,
  };

  BottleProfile? bottle(String? id) =>
      bottles.where((item) => item.id == id).firstOrNull;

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

  Future<void> setPreferences(Preferences Function(Preferences) update) =>
      _write((data) => data.copyWith(preferences: update(data.preferences)));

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

  Future<void> saveBottle({
    String? id,
    required String name,
    String? barcode,
    String maker = '',
    int? capacityMl,
    bool favorite = false,
    bool autoTune = false,
  }) => _write((data) {
    final old = bottle(id);
    final edited = BottleProfile.fromJson(
      BottleProfile(
        id: id ?? _id(),
        name: name,
        barcode: barcode,
        maker: maker,
        capacityMl: capacityMl,
        favorite: favorite,
        autoTune: autoTune,
        rules: old?.rules ?? MeasurementRules.defaults,
        changes: old?.changes ?? [],
      ).toJson(),
    );
    if (barcode != null &&
        data.bottles.any((item) => item.barcode == barcode && item.id != id)) {
      throw ArgumentError('Duplicate barcode');
    }
    return data.copyWith(
      bottles: [
        for (final item in data.bottles) item.id == id ? edited : item,
        if (old == null) edited,
      ],
    );
  });

  Future<void> deleteBottle(String id) => _write(
    (data) =>
        data.copyWith(bottles: data.bottles.where((item) => item.id != id)),
  );

  Future<void> changeBottleRules(String id, {required bool undo}) =>
      _write((data) {
        final existing = bottle(id);
        if (existing == null) return data;
        final last = existing.changes.lastOrNull;
        if (undo && last == null) return data;
        final target = undo ? last!.before : MeasurementRules.defaults;
        return data.copyWith(
          bottles: [
            for (final item in data.bottles)
              item.id == id ? RuleTuner.change(item, target, now) : item,
          ],
        );
      });

  Future<void> start(
    CaptureMode mode,
    String? playerId, {
    String? bottleId,
    int? waterMl,
  }) async {
    if (!mode.isLive) throw ArgumentError('Legacy modes are read-only');
    if (session != null) return;
    if (unavailable(mode) case final issue?) throw CaptureException(issue);
    if ((mode == CaptureMode.camera || mode == CaptureMode.hybrid) &&
        !camera.isOpen) {
      throw const CaptureException(CaptureIssue.noCamera);
    }
    final selected = bottle(bottleId);
    if (waterMl != null &&
        (waterMl < 0 || waterMl > (selected?.capacityMl ?? 100000))) {
      throw ArgumentError('Invalid water amount');
    }
    final rules = selected?.rules ?? MeasurementRules.defaults;
    session = PracticeSession(
      _id(),
      mode,
      player(playerId)?.id,
      bottle: selected,
      waterMl: waterMl,
    );
    _sessionTime = Stopwatch()..start();
    _started = now;
    _fusion = MeasurementFusion(mode, rules);
    _vision = mode == CaptureMode.ble ? null : VisionTracker(rules);
    _motion = mode == CaptureMode.camera ? null : MotionFlipDetector(rules);
    _sensorTime = SensorTimeline();
    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final ms = _sessionTime?.elapsedMilliseconds;
      if (ms == null || _replacing) return;
      _storeDecisions(_fusion!.expire(ms));
      unawaited(_readCamera(ms));
    });
    notifyListeners();
  }

  Future<PracticeSession?> finish() async {
    final ended = session;
    if (ended != null) {
      _storeDecisions(
        _fusion!.expire(_sessionTime!.elapsedMilliseconds, all: true),
      );
      _clearSession();
      if (!_disposed) notifyListeners();
    }
    await _writes;
    return ended;
  }

  void _clearSession() {
    session = null;
    _tick?.cancel();
    _tick = null;
    _fusion = null;
    _vision = null;
    _motion = null;
    _sessionTime = null;
    _targets = const [];
  }

  Future<void> _readCamera(int ms) async {
    final tracker = _vision;
    final model = _inference;
    if (tracker == null || model == null || _readingFrame) return;
    try {
      final frame = camera.frame(ms);
      if (frame == null) return;
      _readingFrame = true;
      final detections = (await model.detect(frame))
          .where((item) => item.valid)
          .take(24)
          .toList();
      if (_disposed || _replacing || !identical(_vision, tracker)) return;
      _targets = detections;
      final reading = tracker.update(detections, ms);
      if (reading != null) _feed(reading);
      notifyListeners();
    } catch (_) {
      if (!_disposed && identical(_vision, tracker)) {
        _onCameraFault(CaptureIssue.invalidData);
      }
    } finally {
      _readingFrame = false;
    }
  }

  void selectTarget(TrackedBottle target) => _vision?.select(target);

  void _onMotion(MotionSample sample) {
    if (!sample.valid) return;
    _recentMotion.add(sample);
    if (_recentMotion.length > 160) _recentMotion.removeFirst();
    final detector = _motion;
    if (_replacing || detector == null) return;
    final ms = _sensorTime?.normalize(
      sample.timestampMs,
      _sessionTime!.elapsedMilliseconds,
    );
    if (ms == null) return;
    final reading = detector.add(_calibration?.apply(sample) ?? sample, ms);
    if (reading != null) _feed(reading);
  }

  void _feed(SourceReading reading) {
    final fusion = _fusion;
    if (fusion == null || _replacing) return;
    _storeDecisions(fusion.add(reading, _sessionTime!.elapsedMilliseconds));
  }

  void _storeDecisions(Iterable<MeasurementDecision> decisions) {
    final active = session;
    final started = _started;
    if (active == null || started == null || _replacing) return;
    for (final decision in decisions) {
      final first = decision.evidence.readings
          .map((item) => item.startMs)
          .reduce(min);
      final record = FlipRecord(
        id: _id(),
        at: started.add(Duration(milliseconds: first)),
        sessionId: active.id,
        playerId: active.playerId,
        mode: active.mode,
        original: decision.outcome,
        engineVersion: 'capture-1',
        evidence: decision.evidence,
        bottleId: active.bottle?.id,
        bottleName: active.bottle?.name,
        waterMl: active.waterMl,
      );
      unawaited(
        _write(
          (data) => data.copyWith(
            records: [
              ...data.records,
              record.assign(player(record.playerId)?.id),
            ],
          ),
          announce: true,
        ).catchError((Object error) {
          if (!_disposed) _events.add(AppEvent(error: error));
        }),
      );
    }
  }

  void _onCameraFault(CaptureIssue issue) {
    if (_vision != null) unawaited(finish());
    if (!_disposed) _events.add(AppEvent(interruption: issue));
  }

  int? _lastBattery;

  void _onBle(BleStatus value) {
    final battery = value.battery;
    if (battery != null && battery <= 20 && (_lastBattery ?? 100) > 20) {
      _notice(Notice.lowBattery);
    }
    _lastBattery = battery;
    if (!value.ready) {
      _calibration = null;
      _recentMotion.clear();
      if (_motion != null) {
        unawaited(finish());
        if (!_disposed) {
          _events.add(
            AppEvent(interruption: value.issue ?? CaptureIssue.disconnected),
          );
        }
      }
    }
    if (value.issue == CaptureIssue.disconnected && preferences.autoReconnect) {
      _reconnect?.cancel();
      _reconnect = Timer(const Duration(seconds: 2), () async {
        if (_disposed || !preferences.autoReconnect || status.connected) return;
        try {
          await ble.reconnect();
        } catch (_) {
          if (!_disposed) {
            _events.add(
              const AppEvent(interruption: CaptureIssue.disconnected),
            );
          }
        }
      });
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> disconnectBle() {
    _reconnect?.cancel();
    return ble.disconnect();
  }

  void calibrate() {
    if (session != null || !status.ready) {
      throw const CaptureException(CaptureIssue.profileMissing);
    }
    _calibration = MotionCalibration.from(
      _recentMotion.toList().reversed.take(40),
    );
    notifyListeners();
  }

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
        final next = data.records.map(revise).toList();
        final target = next.where((record) => record.id == id).firstOrNull;
        return data.copyWith(
          records: next,
          pending: data.pending.map(revise),
          bottles: [
            for (final bottle in data.bottles)
              if (target?.bottleId == bottle.id &&
                  target?.corrections.lastOrNull?.at == changedAt)
                RuleTuner.update(bottle, next, changedAt)
              else
                bottle,
          ],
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

  Future<void> publishLegacyPending() => _write((data) {
    if (data.pending.isEmpty) return data;
    final ids = data.records.map((record) => record.id).toSet();
    return data.copyWith(
      records: [
        ...data.records,
        ...data.pending.where((record) => ids.add(record.id)),
      ],
      pending: [],
    );
  }, announce: true);

  Future<VideoEntry> finishVideo({
    PracticeSession? related,
    String? playerId,
    String? bottleId,
  }) => camera.endRecording(
    id: _id(),
    playerId: related?.playerId ?? playerId,
    bottleId: related?.bottle?.id ?? bottleId,
    sessionId: related?.id,
  );

  Future<void> _replace(
    FlipData Function(FlipData) update,
    SnapshotWrite kind,
  ) async {
    if (_replacing) throw StateError('Another restore is in progress');
    _replacing = true;
    try {
      await _write(update, kind: kind);
      _clearSession();
      if (!_disposed) notifyListeners();
    } finally {
      _replacing = false;
    }
  }

  Future<void> restore(FlipData data) =>
      _replace((_) => data, SnapshotWrite.restore);
  Future<void> undoRestore() =>
      _replace((_) => _store.loadPrevious(), SnapshotWrite.undoRestore);
  Future<void> erase() => _replace((_) => FlipData(), SnapshotWrite.erase);

  @override
  void dispose() {
    _disposed = true;
    _clearSession();
    _reconnect?.cancel();
    unawaited(_bleStatus.cancel());
    unawaited(_samples.cancel());
    unawaited(_cameraFault.cancel());
    unawaited(_events.close());
    ble.dispose();
    camera.dispose();
    unawaited(_inference?.dispose());
    super.dispose();
  }
}
