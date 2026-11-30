import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../domain/analytics.dart';
import '../domain/competition.dart';
import '../domain/goals.dart';
import '../domain/models.dart';
import 'backups.dart';
import 'capture_platform.dart';
import 'capture_ports.dart';
import 'inference.dart';
import 'judgment.dart';
import 'motion.dart';
import 'session_progress.dart';
import 'storage.dart';
import 'vision.dart';

part 'capture_session.dart';
part 'journal_service.dart';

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
    this.modeChanged = false,
    this.activeMode,
    this.detail,
    this.sound,
  });
  final Notice? notice;
  final List<BadgeProgress> badges;
  final Object? error;
  final CaptureIssue? interruption;
  final bool modeChanged;
  final CaptureMode? activeMode;
  final String? detail;
  final AppSound? sound;
}

class FlipController extends ChangeNotifier {
  FlipController({
    required this._store,
    required this._data,
    CameraPort? camera,
    BlePort? ble,
    VideoLibrary? videos,
    BottleInference? inference,
    this._clock = DateTime.now,
  }) : camera = camera ?? createCamera(),
       ble = ble ?? createBle(),
       videos = videos ?? createVideoLibrary(),
       _inference = inference ?? createInference() {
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
  final previewFrames = ValueNotifier<int>(0);
  final _recentMotion = Queue<MotionSample>();
  late final StreamSubscription<BleStatus> _bleStatus;
  late final StreamSubscription<MotionSample> _samples;
  late final StreamSubscription<CaptureIssue> _cameraFault;
  Future<void> _writes = Future.value();
  _CaptureWrite? _pendingCapture;
  Future<void>? _captureWrite;
  Future<PracticeSession?>? _finishing;
  bool _captureSaveFailed = false;
  bool _captureSaveConflict = false;
  BackupSaveResult? _captureRecovery;
  Future<void>? _videoReconciliation;
  int _videoCreditProblems = 0;

  int get videoCreditProblems => _videoCreditProblems;
  Timer? _tick, _reconnect;
  Stopwatch? _sessionTime;
  final _sampleClock = Stopwatch()..start();
  SessionLog? _sessionLog;
  SessionProgress? _progress;
  CaptureMode? _currentMode;
  SessionLog? _lastSession;
  int? _lastSampleAt, _lastDeviceTime, _lastFrameAt;
  int _armAfter = 0, _lastJudgmentEnd = -1000;
  bool _modelReady = false, _modelLoading = false;
  Future<void>? _preparingModel;
  int _modelEpoch = 0;
  int? _lastBattery;
  bool _manuallyPaused = false, _startingSession = false;
  CaptureIssue? _cameraProblem;
  double? _inferenceFps;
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
  bool get modelReady => _modelReady;
  bool get modelLoading => _modelLoading;
  double? get inferenceFps => _inferenceFps;
  CaptureMode? get currentMode => _currentMode;
  SessionLog? get lastSession => _lastSession;
  SessionLog? get activeLog => _sessionLog;
  Competitor? get currentCompetitor {
    final current = _progress?.current;
    if (current == null ||
        current.playerId == null ||
        player(current.playerId) != null) {
      return current;
    }
    return current.anonymized();
  }

  bool get manuallyPaused => _manuallyPaused;
  bool get captureSaveFailed => _captureSaveFailed;
  bool get captureSaveConflict => _captureSaveConflict;
  BackupSaveResult? get captureRecovery => _captureRecovery;
  bool get captureSavePending => _pendingCapture != null || _finishing != null;
  int get sessionElapsedMs =>
      _progress?.elapsed(_sessionTime!.elapsedMilliseconds) ?? 0;
  int get turnElapsedMs =>
      _progress?.turnElapsed(_sessionTime!.elapsedMilliseconds) ?? 0;
  bool get receivingMotion =>
      _lastSampleAt != null &&
      _sampleClock.elapsedMilliseconds - _lastSampleAt! <= 1500;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  List<TrackedBottle> get targets => _targets;
  Stream<AppEvent> get events => _events.stream;

  CaptureIssue? unavailable(CaptureMode mode) => switch (mode) {
    CaptureMode.camera =>
      camera.unavailable ??
          (!hasCameraModel ? CaptureIssue.profileMissing : _cameraProblem),
    CaptureMode.ble => _bleProblem,
    CaptureMode.hybrid => unavailable(CaptureMode.camera) ?? _bleProblem,
    _ => CaptureIssue.unavailable,
  };

  CaptureIssue? get _bleProblem =>
      ble.unavailable ??
      (!status.ready
          ? status.issue ?? CaptureIssue.profileMissing
          : !receivingMotion
          ? CaptureIssue.noSamples
          : !calibrated
          ? CaptureIssue.calibrationRequired
          : null);

  BottleProfile? bottle(String? id) =>
      bottles.where((item) => item.id == id).firstOrNull;

  Competitor? participant(FlipRecord record) {
    if (record.competitorId == null) return null;
    return data.sessions
        .where((item) => item.id == record.sessionId)
        .firstOrNull
        ?.competitors
        .where((member) => member.id == record.competitorId)
        .firstOrNull;
  }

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
    FutureOr<FlipData> Function(FlipData) update, {
    bool announce = false,
    bool checkGoals = false,
    SnapshotWrite kind = SnapshotWrite.save,
    String? redactPlayerId,
    List<VideoChange> videoChanges = const [],
  }) {
    final work = _writes.then((_) async {
      final previous = _data;
      final result = update(previous);
      var next = result is FlipData ? result : await result;
      final changed = !identical(next, previous);
      if (!changed && videoChanges.isEmpty) return;
      final hits = changed && (announce || checkGoals)
          ? newGoalHits(next, now).toList()
          : <GoalHit>[];
      final unlocked = <BadgeDefinition, BadgeProgress>{};
      final marks = changed && announce
          ? _newAchievements(previous, next, unlocked)
          : <BadgeAnnouncement>[];
      if (marks.isNotEmpty || hits.isNotEmpty) {
        final journal = next.journal;
        next = next.copyWith(
          journal: journal.copyWith(
            hits: [...journal.hits, ...hits],
            announcements: [...journal.announcements, ...marks],
          ),
        );
      }
      try {
        if (videoChanges.isNotEmpty) {
          final store = _store;
          if (store is! VideoCreditStore) {
            throw const CaptureException(CaptureIssue.storage);
          }
          await (store as VideoCreditStore).saveVideoCredits(
            next,
            videoChanges,
            changed: changed,
          );
        } else {
          await _store.save(next, kind: kind, redactPlayerId: redactPlayerId);
        }
      } on SnapshotConflict catch (conflict) {
        _data = conflict.latest;
        if (!_disposed) notifyListeners();
        rethrow;
      }
      if (!changed) return;
      _data = next;
      if (_disposed) return;
      notifyListeners();
      if (hits.isNotEmpty) _notice(Notice.goal);
      if (unlocked.isNotEmpty) {
        final notify = preferences.notices.contains(Notice.achievement);
        final sound = preferences.sounds.contains(AppSound.achievement);
        if (notify || sound) {
          _events.add(
            AppEvent(
              notice: notify ? Notice.achievement : null,
              sound: sound ? AppSound.achievement : null,
              badges: unlocked.values.toList(),
            ),
          );
        }
      }
    });
    _writes = work.then((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }

  List<BadgeAnnouncement> _newAchievements(
    FlipData before,
    FlipData after,
    Map<BadgeDefinition, BadgeProgress> unlocked,
  ) {
    final seen = after.journal.announcements.map((item) => item.key).toSet();
    final marks = <BadgeAnnouncement>[];
    for (final id in {null, ...after.players.map((value) => value.id)}) {
      if (badgeDefinitions.every((badge) => seen.contains((id, badge.id)))) {
        continue;
      }
      final next = profileAchievements(after, player: id);
      final fresh = next
          .where((item) => item.unlocked && !seen.contains((id, item.badge.id)))
          .toList();
      if (fresh.isEmpty) continue;
      final old = profileAchievements(
        before,
        player: id,
      ).where((badge) => badge.unlocked).map((badge) => badge.badge.id).toSet();
      for (final item in fresh) {
        marks.add(BadgeAnnouncement(id, item.badge.id));
        if (!old.contains(item.badge.id)) unlocked[item.badge] = item;
      }
    }
    return marks;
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
    await _write((data) => data.withoutPlayer(id), redactPlayerId: id);
    if (session?.playerId == id) session = session?.assign(null);
    _sessionLog = _sessionLog?.withoutPlayers((player) => player == id);
    _lastSession = _lastSession?.withoutPlayers((player) => player == id);
    _changed();
  }

  Future<void> saveBottle({
    String? id,
    required String name,
    String? barcode,
    String maker = '',
    int? capacityMl,
    String? photo,
    bool removePhoto = false,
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
        photo: removePhoto ? null : photo ?? old?.photo,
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

  FlipRecord? record(String id) =>
      data.records.reversed.where((record) => record.id == id).firstOrNull ??
      data.pending.reversed.where((record) => record.id == id).firstOrNull;

  Future<void> edit(String id, Outcome outcome, String? playerId) => _write((
    data,
  ) {
    final changedAt = now;
    final assigned = player(playerId)?.id;
    FlipRecord revise(FlipRecord record) => record.id == id
        ? record
              .correct(outcome, changedAt)
              .assign(record.competitorId == null ? assigned : record.playerId)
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
          (r) => r.sessionId == id && r.competitorId == null
              ? r.assign(assigned)
              : r,
        ),
        pending: data.pending.map(
          (r) => r.sessionId == id && r.competitorId == null
              ? r.assign(assigned)
              : r,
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

  Future<VideoEntry> saveVideoClip(
    VideoEntry source,
    int startMs,
    int endMs,
  ) async {
    final entry = await videos.cut(source.id, _id(), startMs, endMs);
    await reconcileVideoCredits();
    return entry;
  }

  Future<VideoEntry> finishVideo({
    PracticeSession? related,
    String? playerId,
    String? bottleId,
  }) async {
    final entry = await camera.endRecording(
      id: _id(),
      playerId: related?.playerId ?? playerId,
      bottleId: related?.bottle?.id ?? bottleId,
      sessionId: related?.id,
    );
    await reconcileVideoCredits();
    return entry;
  }

  Future<void> _replace(
    FutureOr<FlipData> Function(FlipData) update,
    SnapshotWrite kind,
  ) async {
    if (_replacing || _startingSession || captureSavePending) {
      throw const CaptureException(CaptureIssue.busy);
    }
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
    previewFrames.dispose();
    ble.dispose();
    camera.dispose();
    unawaited(_inference?.dispose());
    super.dispose();
  }
}
