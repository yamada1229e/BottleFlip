part of 'controller.dart';

/// A different archive state no longer permits the staged capture write.
class CaptureSessionConflict implements Exception {
  const CaptureSessionConflict();
}

class _CaptureWrite {
  const _CaptureWrite(
    this.base,
    this.session,
    this.apply,
    this.commit,
    this.announce,
  );

  final FlipData base;
  final SessionLog session;
  final FlipData Function(FlipData) apply;
  final void Function() commit;
  final bool announce;
}

extension CaptureSessions on FlipController {
  bool get cameraUsable =>
      camera.hasFrame && _modelReady && _cameraProblem == null;
  bool get bleUsable => _bleProblem == null;

  Future<void> openCamera(CameraOptions options, {bool reopen = false}) async {
    try {
      if (reopen || !camera.isOpen) await camera.open(options);
      if (!camera.hasFrame) throw const CaptureException(CaptureIssue.noFrames);
      _cameraProblem = null;
      if (_sessionLog?.preference.allowsCamera == true) await _prepareModel();
    } on CaptureException catch (error) {
      _cameraProblem = error.issue;
      rethrow;
    } finally {
      _changed();
    }
  }

  Future<void> _prepareModel() {
    if (_modelReady) return Future.value();
    final epoch = _modelEpoch;
    return _preparingModel ??= _loadModel(epoch).whenComplete(() {
      if (epoch == _modelEpoch) _preparingModel = null;
    });
  }

  void releaseCameraInference() {
    _modelEpoch++;
    _preparingModel = null;
    _modelLoading = _modelReady = false;
    final model = _inference;
    if (model is SessionInference) (model as SessionInference).releaseSession();
  }

  Future<void> _loadModel(int epoch) async {
    final model = _inference;
    if (model == null) {
      throw const CaptureException(CaptureIssue.profileMissing);
    }
    if (_modelReady) return;
    _modelLoading = true;
    _changed();
    try {
      if (model is PreparableInference) {
        await (model as PreparableInference).prepare();
      }
      if (_disposed || epoch != _modelEpoch) {
        throw const CaptureException(CaptureIssue.disconnected);
      }
      _modelReady = true;
    } catch (_) {
      throw const CaptureException(CaptureIssue.modelFailed);
    } finally {
      if (epoch == _modelEpoch) _modelLoading = false;
      _changed();
    }
  }

  Future<void> start(
    CaptureMode mode,
    String? playerId, {
    String? bottleId,
    int? waterMl,
  }) {
    final preference = switch (mode) {
      CaptureMode.camera => CapturePreference.camera,
      CaptureMode.ble => CapturePreference.ble,
      CaptureMode.hybrid => CapturePreference.hybrid,
      _ => null,
    };
    if (preference == null) {
      return Future.error(ArgumentError('Legacy modes are read-only'));
    }
    return startSelected(
      preference,
      playerId,
      bottleId: bottleId,
      waterMl: waterMl,
    );
  }

  Future<SessionLog?> startSelected(
    CapturePreference preference,
    String? playerId, {
    CameraOptions cameraOptions = const CameraOptions(),
    String? bottleId,
    int? waterMl,
    SessionPlan plan = const SessionPlan(),
    List<Competitor> competitors = const [],
  }) async {
    if (_startingSession || session != null || _replacing) return null;
    _startingSession = true;
    final wasOpen = camera.isOpen;
    try {
      final selected = bottle(bottleId);
      if (waterMl != null &&
          (waterMl < 0 || waterMl > (selected?.capacityMl ?? 100000))) {
        throw ArgumentError('Invalid water amount');
      }
      final candidate = SessionLog.fromJson(
        SessionLog(
          id: _id(),
          started: now,
          plan: plan,
          preference: preference,
          playerId: player(playerId)?.id,
          bottleId: selected?.id,
          waterMl: waterMl,
          competitors: competitors,
        ).toJson(),
      );
      CaptureIssue? cameraError;
      final probeCamera =
          preference.allowsCamera &&
          (preference != CapturePreference.automatic ||
              !bleUsable ||
              camera.isOpen ||
              await camera.cameraPermissionGranted());
      if (probeCamera) {
        cameraError =
            camera.unavailable ??
            (hasCameraModel ? null : CaptureIssue.profileMissing);
        if (cameraError == null) {
          try {
            await openCamera(cameraOptions);
            await _prepareModel();
          } on CaptureException catch (error) {
            _cameraProblem = cameraError = error.issue;
          }
        }
      }
      final mode = preference.resolve(
        cameraReady: cameraUsable,
        bleReady: bleUsable,
      );
      if (mode == null) {
        throw CaptureException(switch (preference) {
          CapturePreference.ble => _bleProblem ?? CaptureIssue.noSamples,
          CapturePreference.hybrid =>
            cameraError ?? _bleProblem ?? CaptureIssue.noFrames,
          _ => cameraError ?? _bleProblem ?? CaptureIssue.noFrames,
        });
      }
      final began = now;
      final log = SessionLog(
        id: candidate.id,
        started: began,
        plan: candidate.plan,
        preference: preference,
        playerId: candidate.playerId,
        bottleId: candidate.bottleId,
        waterMl: waterMl,
        competitors: candidate.competitors,
        changes: [CaptureChange(began, mode)],
      );
      await _write((data) => data.copyWith(sessions: [...data.sessions, log]));
      if (_disposed || _replacing) return null;
      session = PracticeSession(
        log.id,
        mode,
        log.playerId,
        bottle: selected,
        waterMl: waterMl,
      );
      _lastSession = null;
      _sessionLog = log;
      _sessionTime = Stopwatch()..start();
      _progress = SessionProgress(log.plan, log.competitors)..resume(0);
      _lastJudgmentEnd = -1000;
      _armAfter = 0;
      _setMode(mode);
      _tick = Timer.periodic(const Duration(milliseconds: 66), _captureTick);
      _changed();
      return log;
    } catch (_) {
      releaseCameraInference();
      if (!wasOpen && camera.isOpen && !camera.recording) await camera.close();
      rethrow;
    } finally {
      _startingSession = false;
      _changed();
    }
  }

  void _captureTick(Timer timer) {
    final ms = _sessionTime?.elapsedMilliseconds;
    final progress = _progress;
    if (ms == null || progress == null || _replacing || captureSavePending) {
      return;
    }
    _reconcile(ms);
    if (captureSavePending) return;
    if (progress.timeExpired(ms)) {
      _interruptMeasurements(ms);
      if (captureSavePending) return;
      progress.timeUp(ms);
    }
    if (_currentMode != null) {
      _storeDecisions(_fusion?.expire(ms) ?? []);
      if (captureSavePending) return;
      if (progress.acceptsAt(ms) &&
          ms >= _armAfter &&
          ms - (_lastFrameAt ?? -1000) >= 60) {
        unawaited(_readCamera(ms));
      }
    }
    if (progress.completed || ms > 24 * 60 * 60 * 1000) {
      unawaited(
        _finishFromCapture(
          progress.completed ? SessionEnd.completed : SessionEnd.interrupted,
        ),
      );
    } else if (timer.tick % 15 == 0) {
      _changed();
    }
  }

  Future<void> _finishFromCapture(SessionEnd reason) async {
    try {
      await finish(reason: reason);
    } catch (error) {
      if (!_disposed) _events.add(AppEvent(error: error));
    }
  }

  void pause() {
    if (session == null) return;
    _manuallyPaused = true;
    _reconcile(_sessionTime!.elapsedMilliseconds);
  }

  void resume() {
    if (session == null || captureSavePending) return;
    _manuallyPaused = false;
    _reconcile(_sessionTime!.elapsedMilliseconds);
    _changed();
  }

  Future<void> forfeitTurn() async {
    final progress = _progress;
    if (progress == null || progress.current == null || captureSavePending) {
      return;
    }
    final ms = _sessionTime!.elapsedMilliseconds;
    _interruptMeasurements(ms);
    await retryCaptureSave();
    final draft = progress.copy()..forfeit(ms);
    final log = _sessionLog!.copyWith(forfeits: draft.forfeits);
    await _stageCapture((data) => _withLog(data, log), () {
      _sessionLog = data.sessions.firstWhere((item) => item.id == log.id);
      _progress = draft;
    });
    if (draft.completed) await finish(reason: SessionEnd.interrupted);
  }

  Future<PracticeSession?> finish({SessionEnd reason = SessionEnd.stopped}) =>
      _finishing ??= _finish(reason).whenComplete(() {
        _finishing = null;
        _changed();
      });

  Future<PracticeSession?> _finish(SessionEnd reason) async {
    final ended = session;
    await retryCaptureSave();
    final log = _sessionLog;
    if (ended == null || log == null) {
      await _writes;
      return ended;
    }
    final ms = _sessionTime!.elapsedMilliseconds;
    _interruptMeasurements(ms);
    await retryCaptureSave();
    final completed = log.copyWith(
      ended: log.started.add(Duration(milliseconds: ms)),
      end: reason,
      elapsedMs: _progress!.elapsed(ms).clamp(0, 86400000),
      forfeits: _progress!.forfeits,
    );
    await _stageCapture(
      (data) => _withLog(data, completed),
      () => _commitFinish(completed.id),
      announce: true,
    );
    return ended;
  }

  void _commitFinish(String id) {
    final completed = data.sessions.firstWhere((item) => item.id == id);
    _clearSession();
    _lastSession = completed;
    if (completed.plan.competitive && !_disposed) {
      final winner = winnerOf(completed, data.records);
      final sound =
          winner != null && preferences.sounds.contains(AppSound.victory);
      final notify = preferences.notices.contains(Notice.match);
      if (sound || notify) {
        _events.add(
          AppEvent(
            notice: notify ? Notice.match : null,
            detail: winner?.anonymous == true && preferences.language == 'ja'
                ? '削除済みプレイヤー'
                : winner?.name,
            sound: sound ? AppSound.victory : null,
          ),
        );
      }
    }
  }

  SessionLog _storedSession(FlipData data, SessionLog log) {
    final current = data.sessions
        .where((item) => item.id == log.id)
        .firstOrNull;
    if (current == null || !current.started.isAtSameMomentAs(log.started)) {
      throw const CaptureSessionConflict();
    }
    return current;
  }

  FlipData _withLog(FlipData data, SessionLog log) {
    final current = _storedSession(data, log);
    if (current.ended != null) {
      if (log.ended != null &&
          current.ended!.isAtSameMomentAs(log.ended!) &&
          current.end == log.end) {
        return data;
      }
      throw const CaptureSessionConflict();
    }
    // The committed row may have been updated in another tab, such as when
    // removing a player's identity. Only replace the fields capture owns.
    final updated = current.copyWith(
      ended: log.ended,
      end: log.end,
      elapsedMs: log.elapsedMs,
      changes: log.changes,
      forfeits: log.forfeits,
    );
    return data.copyWith(
      sessions: [
        for (final item in data.sessions)
          identical(item, current) ? updated : item,
      ],
    );
  }

  Future<void> _stageCapture(
    FlipData Function(FlipData) apply,
    void Function() commit, {
    bool announce = false,
  }) {
    if (_pendingCapture != null) {
      throw StateError('Capture write already pending');
    }
    _captureRecovery = null;
    _pendingCapture = _CaptureWrite(
      data,
      _sessionLog!,
      apply,
      commit,
      announce,
    );
    final work = retryCaptureSave();
    _changed();
    return work;
  }

  Future<BackupSaveResult> exportUnsavedCapture() async {
    final pending = _pendingCapture;
    final active = session;
    if (pending == null || active == null) {
      throw const CaptureException(CaptureIssue.storage);
    }
    final conflicted = _captureSaveConflict;
    var base = pending.base;
    if (conflicted) {
      // Preserve just the affected session and its attempts in a standalone
      // archive. The restored archive stays authoritative.
      final log = pending.session;
      final matchingBase = base.sessions.any(
        (item) =>
            item.id == log.id &&
            item.started.isAtSameMomentAs(log.started) &&
            item.ended == null,
      );
      base = FlipData(
        bottles: base.bottles.where((bottle) => bottle.id == active.bottle?.id),
        sessions: [log],
        records: matchingBase
            ? base.records.where((row) => row.sessionId == log.id)
            : const [],
        pending: matchingBase
            ? base.pending.where((row) => row.sessionId == log.id)
            : const [],
        players: base.players,
      );
    }
    var recovery = pending.apply(base);
    final existing = {for (final player in players) player.id: player};
    if (conflicted) {
      final related = {
        for (final row in recovery.records) ?row.playerId,
        for (final row in recovery.pending) ?row.playerId,
        for (final log in recovery.sessions) ...{
          ?log.playerId,
          for (final player in log.competitors) ?player.playerId,
        },
      };
      for (final id in related.where((id) => !existing.containsKey(id))) {
        recovery = recovery.withoutPlayer(id);
      }
      recovery = recovery.copyWith(
        players: related.map((id) => existing[id]).nonNulls,
      );
    } else {
      for (final player in recovery.players) {
        if (!existing.containsKey(player.id)) {
          recovery = recovery.withoutPlayer(player.id);
        }
      }
    }
    final result = await writeBackup(
      recovery,
      'bottleflip-backup-unsaved-${now.millisecondsSinceEpoch}.json',
    );
    if (conflicted &&
        identical(_pendingCapture, pending) &&
        (result == BackupSaveResult.saved ||
            result == BackupSaveResult.downloadStarted &&
                _captureRecovery == null)) {
      _captureRecovery = result;
      _changed();
    }
    return result;
  }

  /// Release a conflicted session only after its recovery file is saved.
  void closeConflictedCapture({bool downloadedFileVerified = false}) {
    if (!_captureSaveConflict ||
        _captureWrite != null ||
        _finishing != null ||
        !(_captureRecovery == BackupSaveResult.saved ||
            _captureRecovery == BackupSaveResult.downloadStarted &&
                downloadedFileVerified)) {
      throw const CaptureException(CaptureIssue.storage);
    }
    _pendingCapture = null;
    _captureRecovery = null;
    _captureSaveFailed = _captureSaveConflict = false;
    _clearSession();
    _changed();
  }

  Future<void> retryCaptureSave() {
    final pending = _pendingCapture;
    if (pending == null) return Future.value();
    if (_captureSaveConflict) {
      return Future.error(const CaptureSessionConflict());
    }
    return _captureWrite ??= _commitCapture(pending).whenComplete(() {
      _captureWrite = null;
      _changed();
    });
  }

  Future<void> _commitCapture(_CaptureWrite pending) async {
    try {
      try {
        await _write(pending.apply, announce: pending.announce);
      } on SnapshotConflict {
        // Reapply the same IDs to the refreshed base. The reducer fences a
        // deleted or replaced session and skips a previously committed row.
        await _write(pending.apply, announce: pending.announce);
      }
    } catch (error) {
      _sessionTime?.stop();
      _captureSaveFailed = true;
      if (error is CaptureSessionConflict) {
        _captureSaveConflict = true;
        releaseCameraInference();
      }
      rethrow;
    }
    final wasStopped = _captureSaveFailed;
    _captureSaveFailed = false;
    _pendingCapture = null;
    if (_disposed) return;
    pending.commit();
    if (_sessionTime case final clock? when wasStopped) {
      _setMode(_currentMode);
      _armAfter = max(_armAfter, clock.elapsedMilliseconds + 750);
      clock.start();
    }
  }

  void _observeCaptureWrite(Future<void> work) {
    unawaited(
      work.catchError((Object error) {
        if (!_disposed) _events.add(AppEvent(error: error));
      }),
    );
  }

  bool get _flightActive =>
      (_vision?.inProgress ?? false) ||
      (_motion?.inProgress ?? false) ||
      (_fusion?.awaitingPair ?? false);

  void _reconcile(int ms) {
    final log = _sessionLog;
    final progress = _progress;
    if (log == null ||
        progress == null ||
        progress.completed ||
        captureSavePending) {
      return;
    }
    final next = _manuallyPaused
        ? null
        : log.preference.resolve(
            cameraReady: cameraUsable,
            bleReady: bleUsable,
          );
    final before = _currentMode;
    if (next == before) return;
    if (log.changes.length >= 1024) {
      unawaited(_finishFromCapture(SessionEnd.interrupted));
      return;
    }
    final beforeUsable = switch (before) {
      CaptureMode.camera => cameraUsable,
      CaptureMode.ble => bleUsable,
      CaptureMode.hybrid => cameraUsable && bleUsable,
      _ => false,
    };
    if (_flightActive && next != null && beforeUsable) return;
    if (_flightActive) {
      _interruptMeasurements(ms);
      _armAfter = max(_armAfter, ms + 750);
      if (captureSavePending) return;
    }
    final draft = progress.copy();
    if (next == null) {
      draft.pause(ms);
    } else if (before == null) {
      draft.resume(ms, settling: true);
    }
    final updated = log.copyWith(
      changes: [
        ...log.changes,
        CaptureChange(log.started.add(Duration(milliseconds: ms)), next),
      ],
      elapsedMs: draft.elapsed(ms).clamp(0, 86400000),
    );
    _observeCaptureWrite(
      _stageCapture((data) => _withLog(data, updated), () {
        _sessionLog = data.sessions.firstWhere((row) => row.id == log.id);
        _progress = draft;
        _setMode(next);
        if (!_disposed) {
          _events.add(AppEvent(modeChanged: true, activeMode: next));
        }
      }),
    );
  }

  void _interruptMeasurements(int ms) {
    final fusion = _fusion;
    if (fusion == null) return;
    _storeDecisions(
      fusion.interrupt([?_vision?.interrupt(ms), ?_motion?.interrupt(ms)]),
    );
  }

  void _setMode(CaptureMode? mode) {
    _currentMode = mode;
    final rules = session?.bottle?.rules ?? MeasurementRules.defaults;
    _fusion = mode == null ? null : MeasurementFusion(mode, rules);
    _vision = mode == CaptureMode.camera || mode == CaptureMode.hybrid
        ? VisionTracker(rules)
        : null;
    _motion = mode == CaptureMode.ble || mode == CaptureMode.hybrid
        ? MotionFlipDetector(rules)
        : null;
    _sensorTime = _motion == null ? null : SensorTimeline();
    _lastFrameAt = null;
    _inferenceFps = null;
    _targets = const [];
  }

  void _clearSession() {
    releaseCameraInference();
    _tick?.cancel();
    _tick = null;
    _setMode(null);
    session = null;
    _sessionLog = null;
    _sessionTime = null;
    _progress = null;
    _manuallyPaused = false;
  }

  Future<void> _readCamera(int ms) async {
    final tracker = _vision;
    final model = _inference;
    if (tracker == null || model == null || _readingFrame) return;
    try {
      final source = camera;
      final target = tracker.target;
      final frame = source is RegionCamera && target != null
          ? (source as RegionCamera).frameNear(ms, (
              x: target.x,
              y: target.y,
              width: target.width,
              height: target.height,
            ))
          : source.frame(ms);
      if (frame == null) return;
      final previous = _lastFrameAt;
      _lastFrameAt = ms;
      if (previous != null && ms > previous) {
        final recent = 1000 / (ms - previous);
        _inferenceFps = _inferenceFps == null
            ? recent
            : _inferenceFps! * .8 + recent * .2;
      }
      _readingFrame = true;
      final detections = (await model.detect(frame))
          .where((item) => item.valid)
          .take(8)
          .toList();
      if (_disposed ||
          _replacing ||
          captureSavePending ||
          !identical(_vision, tracker)) {
        return;
      }
      _targets = detections;
      final reading = tracker.update(detections, ms);
      if (reading != null) _feed(reading);
      if (!_disposed) previewFrames.value++;
    } catch (_) {
      if (!_disposed && identical(_vision, tracker)) {
        releaseCameraInference();
        _onCameraFault(CaptureIssue.modelFailed);
      }
    } finally {
      _readingFrame = false;
    }
  }

  void selectTarget(TrackedBottle target) => _vision?.select(target);

  void _onMotion(MotionSample sample) {
    if (!sample.valid ||
        !status.ready ||
        (_lastDeviceTime != null && sample.timestampMs <= _lastDeviceTime!)) {
      return;
    }
    final fresh = receivingMotion;
    _lastDeviceTime = sample.timestampMs;
    _lastSampleAt = _sampleClock.elapsedMilliseconds;
    _recentMotion.add(sample);
    if (_recentMotion.length > 160) _recentMotion.removeFirst();
    if (!fresh || _recentMotion.length == 24) _changed();
    final detector = _motion;
    final nowMs = _sessionTime?.elapsedMilliseconds;
    if (_replacing ||
        captureSavePending ||
        detector == null ||
        nowMs == null ||
        nowMs < _armAfter ||
        !_progress!.acceptsAt(nowMs)) {
      return;
    }
    final ms = _sensorTime?.normalize(sample.timestampMs, nowMs);
    if (ms == null || ms < 0) return;
    final reading = detector.add(_calibration!.apply(sample), min(ms, nowMs));
    if (reading != null) _feed(reading);
  }

  void _feed(SourceReading reading) {
    final fusion = _fusion;
    if (fusion == null || _replacing || captureSavePending) return;
    _storeDecisions(fusion.add(reading, _sessionTime!.elapsedMilliseconds));
  }

  void _storeDecisions(Iterable<MeasurementDecision> decisions) {
    final active = session;
    final log = _sessionLog;
    final mode = _currentMode;
    final progress = _progress;
    if (active == null ||
        log == null ||
        mode == null ||
        progress == null ||
        _replacing ||
        _pendingCapture != null) {
      return;
    }
    if (decisions.isEmpty) return;
    final records = <FlipRecord>[];
    final draft = progress.copy();
    final ms = _sessionTime!.elapsedMilliseconds;
    var lastEnd = _lastJudgmentEnd;
    var armAfter = _armAfter;
    for (final decision in decisions) {
      final readings = decision.evidence.readings;
      final first = readings.map((item) => item.startMs).reduce(min);
      final end = readings.map((item) => item.endMs).reduce(max);
      if (first < armAfter || end <= lastEnd + 100 || !draft.acceptsAt(first)) {
        continue;
      }
      lastEnd = max(end, lastEnd);
      final rival = draft.current;
      final record = FlipRecord(
        id: _id(),
        at: log.started.add(Duration(milliseconds: first)),
        sessionId: active.id,
        playerId: rival == null ? active.playerId : rival.playerId,
        competitorId: rival?.id,
        turnElapsedMs: rival == null ? null : draft.turnElapsed(min(ms, end)),
        mode: mode,
        original: decision.outcome,
        engineVersion: 'capture-3',
        evidence: decision.evidence,
        bottleId: active.bottle?.id,
        bottleName: active.bottle?.name,
        waterMl: active.waterMl,
      );
      records.add(record);
      draft.accept(record.outcome, ms);
      if (rival != draft.current) armAfter = ms + 750;
    }
    if (records.isEmpty) return;
    final ids = records.map((row) => row.id).toSet();
    _observeCaptureWrite(
      _stageCapture(
        (data) {
          final stored = _storedSession(data, log);
          final alreadyStored = data.records
              .where((row) => ids.contains(row.id))
              .map((row) => row.id)
              .toSet();
          if (alreadyStored.length == ids.length) return data;
          if (stored.ended != null) {
            throw const CaptureSessionConflict();
          }
          return data.copyWith(
            records: [
              ...data.records,
              for (final row in records)
                if (!alreadyStored.contains(row.id))
                  row.assign(
                    data.players.any((p) => p.id == row.playerId)
                        ? row.playerId
                        : null,
                  ),
            ],
          );
        },
        () {
          _progress = draft;
          _lastJudgmentEnd = lastEnd;
          if (draft.current != progress.current) {
            _armAfter = max(armAfter, _sessionTime!.elapsedMilliseconds + 750);
            _setMode(mode);
          }
        },
        announce: records.any((record) => record.outcome.isAttempt),
      ),
    );
  }

  void _onCameraFault(CaptureIssue issue) {
    if (issue != CaptureIssue.limit || !camera.hasFrame) {
      _cameraProblem = issue;
      if (_sessionTime case final clock?) _reconcile(clock.elapsedMilliseconds);
    }
    if (!_disposed) _events.add(AppEvent(interruption: issue));
    _changed();
  }

  void _onBle(BleStatus value) {
    final battery = value.battery;
    if (battery != null && battery <= 20 && (_lastBattery ?? 100) > 20) {
      _notice(Notice.lowBattery);
    }
    _lastBattery = battery;
    if (!value.ready) {
      _lastSampleAt = _lastDeviceTime = null;
      _recentMotion.clear();
      if (_sessionTime case final clock?) _reconcile(clock.elapsedMilliseconds);
      _calibration = null;
    }
    if (value.issue == CaptureIssue.disconnected && preferences.autoReconnect) {
      _reconnect?.cancel();
      _reconnect = Timer(const Duration(seconds: 2), () async {
        if (_disposed || !preferences.autoReconnect || status.connected) return;
        try {
          await ble.reconnect();
        } catch (_) {
          if (!_disposed) _notice(Notice.disconnected);
        }
      });
    }
    _changed();
  }

  Future<void> disconnectBle() {
    _reconnect?.cancel();
    return ble.disconnect();
  }

  void calibrate() {
    if (_motion?.inProgress == true || !status.ready || !receivingMotion) {
      throw const CaptureException(CaptureIssue.noSamples);
    }
    _calibration = MotionCalibration.from(
      _recentMotion
          .toList()
          .reversed
          .where((item) => _lastDeviceTime! - item.timestampMs <= 2400)
          .take(40),
    );
    _changed();
  }
}
