import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import '../services/backups.dart';
import '../services/capture_ports.dart';
import '../services/controller.dart';
import '../services/vision.dart';
import 'design.dart';
import 'capture_labels.dart';
import 'device.dart';
import 'session_setup.dart';

Future<void> openCapture(
  BuildContext context,
  FlipController controller, {
  SessionDraft? initial,
  SessionLog? replay,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => CapturePage(controller, initial: initial, replay: replay),
  ),
);

class CapturePage extends StatefulWidget {
  const CapturePage(this.controller, {this.initial, this.replay, super.key});
  final FlipController controller;
  final SessionDraft? initial;
  final SessionLog? replay;

  @override
  State<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends State<CapturePage> with WidgetsBindingObserver {
  late final FlipController controller = widget.controller;
  CameraPort get camera => controller.camera;
  final _water = TextEditingController();
  final _recordTime = Stopwatch();
  late final Timer _ticker;
  late final StreamSubscription<CaptureIssue> _faults;
  List<CameraChoice> _choices = [];
  String? _cameraId, _bottle, _player, _format;
  CameraQuality? _quality;
  late CapturePreference _preference;
  late SessionDraft _draft;
  bool _recordAtStart = false, _burnOverlay = false;
  String? _recordingStats;
  String _facing = 'environment';
  bool _mic = false, _tracking = true, _statistics = true, _working = false;
  bool _backgrounded = false, _restoreCamera = false, _saveFailed = false;
  Future<void>? _suspension, _closing;
  Completer<void>? _action;
  bool get _busy => _working || _suspension != null || _backgrounded;
  bool _leave = false;
  List<FlipRecord>? _sourceRows;
  String? _statsSession;
  List<FlipRecord> _recent = const [];
  FlipStats _stats = FlipStats();

  int _previewGeneration = 0;
  double? _zoom;
  PracticeSession? _related;
  String? _videoPlayer, _videoBottle;

  @override
  void initState() {
    super.initState();
    _preference =
        widget.replay?.preference ?? controller.preferences.capturePreference;
    _draft = widget.initial ?? (plan: const SessionPlan(), roster: []);
    _player = controller.player(widget.replay?.playerId)?.id;
    _bottle = controller.bottle(widget.replay?.bottleId)?.id;
    _water.text = widget.replay?.waterMl?.toString() ?? '';
    WidgetsBinding.instance.addObserver(this);
    _faults = camera.faults.listen((_) {
      _recordTime.stop();
      if (mounted) setState(() {});
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && camera.recording) setState(() {});
    });
    if (camera.unavailable == null) {
      unawaited(
        camera
            .devices()
            .then((choices) {
              if (mounted) setState(() => _choices = choices);
            })
            .catchError((Object _) {}),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _backgrounded = false;
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (_backgrounded) return;
      _backgrounded = true;
      _restoreCamera =
          _restoreCamera || camera.isOpen && controller.session != null;
      _suspension ??= _suspendCapture().whenComplete(() {
        _suspension = null;
        if (mounted) setState(() {});
      });
    }
  }

  Future<void> _suspendCapture() async {
    controller.pause();
    controller.releaseCameraInference();
    _recordTime.stop();
    try {
      // This also invalidates a camera/microphone request awaiting permission.
      await camera.suspend();
      final action = _action;
      if (action != null) await action.future;
      controller.pause();
      controller.releaseCameraInference();
      if (camera.recording) await _saveVideo();
      if (camera.isOpen) await camera.suspend();
    } catch (_) {
      _saveFailed = true;
    }
  }

  Future<void> _resume() async {
    if (_restoreCamera && !camera.isOpen) await _openCamera();
    _restoreCamera = false;
    controller.resume();
  }

  Future<void> _close({bool discard = false}) => _closing ??= () async {
    await _suspension;
    if (!discard && camera.hasPendingVideo) {
      await camera.suspend();
    } else {
      await camera.close(discardRecording: discard);
    }
    await controller.finish();
    _recordTime.stop();
  }().whenComplete(() => _closing = null);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.cancel();
    unawaited(_faults.cancel());
    unawaited(_close().catchError((Object _) {}));
    _water.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    _action = Completer<void>();
    setState(() => _working = true);
    try {
      await action();
    } on CaptureSessionConflict {
      // The recovery actions below explain how to resolve the conflict.
    } on CaptureException catch (error) {
      if (mounted) message(context, captureMessage(context, error.issue));
    } catch (_) {
      if (mounted) {
        message(
          context,
          context.t('処理を完了できませんでした', 'Could not complete the action'),
        );
      }
    } finally {
      _action?.complete();
      _action = null;
      if (mounted) setState(() => _working = false);
    }
  }

  CameraOptions get _cameraOptions =>
      CameraOptions(deviceId: _cameraId, facing: _facing, quality: _quality);

  Future<void> _refreshCamera() async {
    _previewGeneration++;
    _zoom = null;
    if (!camera.videoTypes.contains(_format)) {
      _format = camera.videoTypes.firstOrNull;
    }
    try {
      _choices = await camera.devices();
      if (!_choices.any((choice) => choice.id == _cameraId)) _cameraId = null;
    } on CaptureException {
      // The selected stream still works if listing other devices fails.
    }
  }

  Future<void> _openCamera() async {
    await controller.openCamera(
      _cameraOptions,
      reopen: camera.isOpen && controller.session == null,
    );
    await _refreshCamera();
  }

  Future<void> _start() async {
    if (_draft.plan.competitive && _draft.roster.length < 2) {
      await _editSession();
      return;
    }
    final text = _water.text.trim();
    final water = text.isEmpty ? null : int.tryParse(text);
    final cap = controller.bottle(_bottle)?.capacityMl ?? 100000;
    if (text.isNotEmpty && (water == null || water < 0 || water > cap)) {
      message(
        context,
        context.t(
          '水量を 0〜$cap mL で入力してください',
          'Enter a water volume between 0 and $cap mL',
        ),
      );
      return;
    }
    final previouslyOpen = camera.isOpen;
    final started = await controller.startSelected(
      _preference,
      _player,
      cameraOptions: _cameraOptions,
      bottleId: _bottle,
      waterMl: water,
      plan: _draft.plan,
      competitors: _draft.roster,
    );
    if (started == null || !mounted || _backgrounded) return;
    if (!previouslyOpen && camera.isOpen) await _refreshCamera();
    if (_recordAtStart && !camera.recording) {
      if (!camera.isOpen) await _openCamera();
      await _toggleRecord();
    }
  }

  Future<void> _editSession() async {
    final result = await editSession(context, controller, _draft);
    if (result != null && mounted) setState(() => _draft = result);
  }

  Future<void> _choose(CapturePreference? value) async {
    if (value == null) return;
    await controller.setPreferences(
      (settings) => settings.copyWith(capturePreference: value),
    );
    if (mounted) setState(() => _preference = value);
  }

  Future<void> _saveVideo() async {
    await controller.finishVideo(
      related: _related,
      playerId: _videoPlayer,
      bottleId: _videoBottle,
    );
    _recordTime.stop();
    _saveFailed = false;
  }

  Future<void> _toggleRecord() async {
    if (camera.recording) {
      await _saveVideo();
      if (mounted) {
        message(
          context,
          context.t('動画を端末内に保存しました', 'Video saved on this device'),
        );
      }
      return;
    }
    final mime = _format;
    if (mime == null) throw const CaptureException(CaptureIssue.unavailable);
    await camera.beginRecording(
      microphone: _mic,
      mime: mime,
      overlay: !_burnOverlay
          ? null
          : () => RecordingOverlay(
              stats: _statistics ? _recordingStats : null,
              boxes: [
                if (_tracking)
                  for (final item in controller.targets)
                    (
                      x: item.x,
                      y: item.y,
                      width: item.width,
                      height: item.height,
                    ),
              ],
            ),
    );
    _related = controller.session;
    _videoPlayer = _player;
    _videoBottle = _bottle;
    _recordTime
      ..reset()
      ..start();
  }

  String _overlayText(BuildContext context, FlipStats stats) {
    final successes = stats.successes;
    final attempts = stats.attempts;
    final percent = (stats.rate * 100).toStringAsFixed(0);
    return context.t(
      '成功 $successes / $attempts · $percent%',
      'Success $successes / $attempts · $percent%',
    );
  }

  Widget _cameraInformation(BuildContext context, MediaSettings? settings) {
    final unknown = context.t('不明', 'Unknown');
    final name = camera.deviceLabel;
    final requested = camera.requestedQuality;
    final size = settings?.width != null && settings?.height != null
        ? '${settings!.width} × ${settings.height}'
        : unknown;
    final fps = settings?.fps?.toStringAsFixed(1) ?? unknown;
    final target = requested == null
        ? unknown
        : '${requested.height}p · ${requested.fps} FPS';
    final sampling = controller.inferenceFps?.toStringAsFixed(1) ?? unknown;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        [
          name == null || name.isEmpty ? unknown : name,
          context.t('要求 $target', 'Requested $target'),
          context.t('実取得 $size · $fps FPS', 'Actual $size · $fps FPS'),
          context.t('推論 $sampling FPS', 'Inference $sampling FPS'),
          context.t(
            '録画形式 ${_format ?? unknown}',
            'Format ${_format ?? unknown}',
          ),
        ].join('\n'),
      ),
    );
  }

  List<Widget> _saveRecovery(BuildContext context) {
    final changed = controller.captureSaveConflict;
    return [
      Text(
        changed
            ? context.t(
                '別タブの復元や変更で計測の保存先が変わりました。このセッションの救出ファイルを保存してから、保留を解除できます。',
                'Another tab restored or changed the archive. Save a recovery file for this session to clear the pending measurement.',
              )
            : context.t(
                '未保存の計測があります。空き容量を確保して保存を再試行してください。',
                'Measurement is awaiting storage. Free storage and retry saving.',
              ),
      ),
      if (!changed)
        TextButton.icon(
          onPressed: _busy ? null : () => _run(controller.retryCaptureSave),
          icon: const Icon(Icons.save_outlined),
          label: Text(context.t('計測の保存を再試行', 'Retry saving measurement')),
        ),
      TextButton(
        onPressed: _busy
            ? null
            : () => _run(() async {
                final result = await controller.exportUnsavedCapture();
                if (!context.mounted || result == BackupSaveResult.cancelled) {
                  return;
                }
                message(
                  context,
                  result == BackupSaveResult.saved
                      ? context.t('ファイルを保存しました', 'File saved')
                      : context.t(
                          'ダウンロードを開始しました。保存先を確認してください。',
                          'Download started. Check the destination.',
                        ),
                );
              }),
        child: Text(
          changed
              ? context.t('救出ファイルを保存', 'Save recovery file')
              : context.t('未保存の計測をバックアップ', 'Back up unsaved measurements'),
        ),
      ),
      if (changed && controller.captureRecovery != null)
        TextButton(
          onPressed: _busy
              ? null
              : () async {
                  final confirmed = await confirm(
                    context,
                    context.t('保留中の計測を終了', 'Close pending measurement'),
                    context.t(
                      '救出ファイルが保存済みか確認してください。現在の履歴と復元前データは保持されます。救出ファイルをインポートすると、履歴全体がこのセッションに置き換わります。',
                      'Verify the recovery file was saved. Closing keeps the current history and undo copy. Importing the recovery file replaces your history with this session.',
                    ),
                    action: context.t('保存を確認して終了', 'File saved, close session'),
                  );
                  if (!confirmed || !context.mounted) return;
                  await _run(() async {
                    controller.closeConflictedCapture(
                      downloadedFileVerified: true,
                    );
                  });
                },
          child: Text(context.t('保留中の計測を終了', 'Close pending measurement')),
        ),
    ];
  }

  Widget? _modeHint(BuildContext context, CaptureMode mode) {
    final issue = controller.unavailable(mode);
    return issue == null ? null : Text(captureMessage(context, issue));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final active = controller.session;
      final locked = _busy || active != null || camera.recording;
      final settings = camera.actualSettings;
      final rows = controller.data.records;
      final sessionId = active?.id;
      if (!identical(rows, _sourceRows) || sessionId != _statsSession) {
        _sourceRows = rows;
        _statsSession = sessionId;
        _recent = sessionId == null
            ? const []
            : rows
                  .where((record) => record.sessionId == sessionId)
                  .toList(growable: false);
        _stats = FlipStats.from(_recent);
      }
      final recent = _recent;
      final stats = _stats;
      final recordedSession = camera.recording
          ? (_related?.id ?? sessionId)
          : null;
      _recordingStats = recordedSession == null
          ? null
          : _overlayText(
              context,
              recordedSession == active?.id
                  ? stats
                  : FlipStats.from(
                      controller.data.records.where(
                        (item) => item.sessionId == recordedSession,
                      ),
                    ),
            );
      final last = recent.lastOrNull;
      final zoom = camera.zoomRange;
      final quality = camera.qualityOptions;
      return PopScope(
        canPop: _leave || !_busy && !camera.recording && active == null,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop || _busy) return;
          if (!camera.recording) {
            await _run(() async {
              await _close();
              if (!context.mounted) return;
              setState(() => _leave = true);
              Navigator.pop(context);
            });
            return;
          }
          final confirmed = await confirm(
            context,
            context.t('録画を破棄', 'Discard recording'),
            context.t('保存せずに録画を終了します。', 'End recording without saving.'),
          );
          if (!mounted || !confirmed) return;
          await _run(() async {
            await _close(discard: true);
            if (context.mounted) {
              setState(() => _leave = true);
              Navigator.pop(context);
            }
          });
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(context.t('計測と録画', 'Measurement & recording')),
          ),
          body: PageBody(
            storageKey: 'capture',
            children: [
              if (_busy) const LinearProgressIndicator(),
              Surface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionHeading(context.t('計測セッション', 'Measurement session')),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _player,
                      decoration: InputDecoration(
                        labelText: context.t('ユーザー', 'Player'),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: null,
                          child: Text(context.t('未割り当て', 'Unassigned')),
                        ),
                        for (final item in controller.players)
                          DropdownMenuItem(
                            value: item.id,
                            child: Text(item.name),
                          ),
                      ],
                      onChanged: locked
                          ? null
                          : (value) => setState(() => _player = value),
                    ),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _bottle,
                      decoration: InputDecoration(
                        labelText: context.t('ボトル', 'Bottle'),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: null,
                          child: Text(context.t('指定なし', 'Unspecified')),
                        ),
                        for (final item in controller.bottles)
                          DropdownMenuItem(
                            value: item.id,
                            child: Text(item.name),
                          ),
                      ],
                      onChanged: locked
                          ? null
                          : (value) => setState(() => _bottle = value),
                    ),
                    TextField(
                      controller: _water,
                      enabled: !locked,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: context.t(
                          '水量 mL（任意）',
                          'Water in mL (optional)',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (controller.captureSaveFailed) ..._saveRecovery(context),
                    if (active != null) ...[
                      StatusPill(
                        controller.currentMode == null
                            ? context.t('一時停止', 'Paused')
                            : context.mode(controller.currentMode!),
                        icon: Icons.sensors_rounded,
                        color: uprightColor,
                      ),
                      Text(
                        '${context.sessionKind(controller.activeLog!.plan.kind)} · ${controller.sessionElapsedMs ~/ 1000} s',
                      ),
                      if (last != null) Text(context.outcome(last.outcome)),
                      if (controller.currentCompetitor case final current?) ...[
                        Text(
                          context.t(
                            '現在のプレイヤー ${context.competitorName(current)}',
                            'Current player ${context.competitorName(current)}',
                          ),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (controller.activeLog!.plan.timed)
                          Text(
                            context.t(
                              'ターン ${controller.turnElapsedMs ~/ 1000} 秒',
                              'Turn ${controller.turnElapsedMs ~/ 1000} s',
                            ),
                          ),
                        MatchScores(
                          controller.activeLog!,
                          recent,
                          current: current,
                        ),
                        TextButton(
                          onPressed: _busy || controller.captureSavePending
                              ? null
                              : () async {
                                  if (await confirm(
                                        context,
                                        context.t('対戦から離脱', 'Withdraw'),
                                        context.t(
                                          '${context.competitorName(current)} の残りターンを終了します。',
                                          'End remaining turns for ${context.competitorName(current)}.',
                                        ),
                                      ) &&
                                      context.mounted) {
                                    await _run(controller.forfeitTurn);
                                  }
                                },
                          child: Text(context.t('プレイヤーを離脱', 'Withdraw player')),
                        ),
                      ],
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: _busy || controller.captureSavePending
                                ? null
                                : (controller.manuallyPaused
                                      ? () => _run(_resume)
                                      : controller.pause),
                            child: Text(
                              controller.manuallyPaused
                                  ? context.t('再開', 'Resume')
                                  : context.t('一時停止', 'Pause'),
                            ),
                          ),
                          FilledButton(
                            onPressed: _busy || controller.captureSaveConflict
                                ? null
                                : () => _run(() async {
                                    await controller.finish();
                                  }),
                            child: Text(context.t('計測を終了', 'End measurement')),
                          ),
                        ],
                      ),
                    ] else ...[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(context.sessionKind(_draft.plan.kind)),
                        trailing: const Icon(Icons.tune),
                        onTap: locked ? null : _editSession,
                      ),
                      RadioGroup<CapturePreference>(
                        groupValue: _preference,
                        onChanged: (value) =>
                            unawaited(_run(() => _choose(value))),
                        child: Column(
                          children: [
                            for (final value in CapturePreference.values)
                              RadioListTile<CapturePreference>(
                                contentPadding: EdgeInsets.zero,
                                value: value,
                                enabled: !locked,
                                title: Text(context.capturePreference(value)),
                                subtitle: switch (value) {
                                  CapturePreference.automatic => Text(
                                    context.t(
                                      '使える計測元を選びます。カメラだけでも開始できます。',
                                      'Uses the ready inputs. Camera alone is enough.',
                                    ),
                                  ),
                                  CapturePreference.camera => _modeHint(
                                    context,
                                    CaptureMode.camera,
                                  ),
                                  CapturePreference.ble => _modeHint(
                                    context,
                                    CaptureMode.ble,
                                  ),
                                  CapturePreference.hybrid => _modeHint(
                                    context,
                                    CaptureMode.hybrid,
                                  ),
                                },
                              ),
                          ],
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _recordAtStart,
                        onChanged: locked || !camera.supportsVideo
                            ? null
                            : (value) => setState(() => _recordAtStart = value),
                        title: Text(
                          context.t('開始時に録画する', 'Record when starting'),
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: locked ? null : () => _run(_start),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: Text(context.t('計測を開始', 'Start measurement')),
                      ),
                      if (controller.lastSession case final result?) ...[
                        Text(
                          context.t('セッション結果', 'Session result'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          context.t(
                            '${context.sessionKind(result.plan.kind)} · ${result.elapsedMs ~/ 1000} 秒',
                            '${context.sessionKind(result.plan.kind)} · ${result.elapsedMs ~/ 1000} s',
                          ),
                        ),
                        if (result.plan.competitive)
                          MatchScores(result, controller.data.records)
                        else
                          Text(
                            context.t(
                              '${FlipStats.from(controller.data.records.where((item) => item.sessionId == result.id)).successes} 回成功',
                              '${FlipStats.from(controller.data.records.where((item) => item.sessionId == result.id)).successes} successes',
                            ),
                          ),
                      ],
                    ],
                    TextButton.icon(
                      onPressed: _busy
                          ? null
                          : () => openDevice(context, controller),
                      icon: const Icon(Icons.bluetooth),
                      label: Text(context.t('BLE デバイス', 'BLE device')),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Surface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionHeading(context.t('カメラと動画', 'Camera & video')),
                    if (controller.hasCameraModel)
                      Text(
                        controller.modelLoading
                            ? context.t(
                                '端末内モデルを準備中',
                                'Preparing on-device model',
                              )
                            : controller.modelReady
                            ? context.t('端末内モデル準備済み', 'On-device model ready')
                            : context.t(
                                '端末内モデルは計測開始時に準備します',
                                'The on-device model loads when measurement starts',
                              ),
                      ),
                    if (active != null &&
                        (controller.currentMode == CaptureMode.camera ||
                            controller.currentMode == CaptureMode.hybrid))
                      Text(
                        context.t(
                          'カメラを横から固定し、着地面と直立したボトルを映してから投げてください。',
                          'Keep the camera fixed at the side and show the landing surface and upright bottle before flipping.',
                        ),
                      ),
                    if (camera.unavailable case final issue?)
                      Text(captureMessage(context, issue))
                    else ...[
                      DropdownButtonFormField<String>(
                        initialValue: _cameraId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: context.t('カメラ', 'Camera'),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: null,
                            child: Text(context.t('既定のカメラ', 'Default camera')),
                          ),
                          for (final (index, choice) in _choices.indexed)
                            DropdownMenuItem(
                              value: choice.id,
                              child: Text(
                                choice.label.isEmpty
                                    ? context.t('カメラ $index', 'Camera $index')
                                    : choice.label,
                              ),
                            ),
                        ],
                        onChanged: locked
                            ? null
                            : (value) => setState(() => _cameraId = value),
                      ),
                      if (_cameraId == null)
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: _facing,
                          decoration: InputDecoration(
                            labelText: context.t(
                              '優先する向き',
                              'Preferred camera facing',
                            ),
                          ),
                          items: [
                            DropdownMenuItem(
                              value: 'environment',
                              child: Text(context.t('背面', 'Rear')),
                            ),
                            DropdownMenuItem(
                              value: 'user',
                              child: Text(context.t('前面', 'Front')),
                            ),
                          ],
                          onChanged: locked
                              ? null
                              : (value) => setState(
                                  () => _facing = value ?? 'environment',
                                ),
                        ),
                      OutlinedButton(
                        onPressed:
                            _busy ||
                                camera.recording ||
                                active != null &&
                                    camera.isOpen &&
                                    controller.modelReady
                            ? null
                            : () => _run(_openCamera),
                        child: Text(
                          camera.isOpen
                              ? context.t('カメラ設定を適用', 'Apply camera settings')
                              : context.t('カメラを開く', 'Open camera'),
                        ),
                      ),
                      if (_saveFailed)
                        Text(
                          context.t(
                            '録画の自動保存を完了できませんでした。動画またはライブラリを確認してください。',
                            'Could not finish saving automatically. Check the recording or the video library.',
                          ),
                        ),
                      if (camera.hasPendingVideo && !camera.isOpen)
                        Wrap(
                          children: [
                            FilledButton(
                              onPressed: _busy
                                  ? null
                                  : () => _run(_toggleRecord),
                              child: Text(
                                context.t('録画を再保存', 'Retry saving video'),
                              ),
                            ),
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _run(camera.downloadPendingVideo),
                              child: Text(
                                context.t(
                                  '録画を直接ファイルに保存',
                                  'Download the stopped recording',
                                ),
                              ),
                            ),
                          ],
                        ),
                      if (camera.isOpen) ...[
                        AspectRatio(
                          aspectRatio:
                              settings?.width != null &&
                                  settings?.height != null
                              ? settings!.width! / settings.height!
                              : 16 / 9,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              alignment: Alignment.topLeft,
                              children: [
                                Positioned.fill(
                                  child: ColoredBox(
                                    color: Colors.black,
                                    child: HtmlElementView.fromTagName(
                                      key: ValueKey(_previewGeneration),
                                      tagName: 'div',
                                      onElementCreated: camera.attachPreview,
                                    ),
                                  ),
                                ),
                                if (_tracking)
                                  Positioned.fill(
                                    child: IgnorePointer(
                                      child: ListenableBuilder(
                                        listenable: controller.previewFrames,
                                        builder: (_, _) => CustomPaint(
                                          painter: _TrackingBoxes(
                                            controller.targets,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                Positioned(
                                  left: 8,
                                  right: 8,
                                  top: 8,
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      if (camera.recording)
                                        StatusPill(
                                          camera.recordingActive
                                              ? '${context.t('録画中', 'REC')} ${_recordTime.elapsed.inSeconds} s'
                                              : context.t(
                                                  '保存できます',
                                                  'Ready to save',
                                                ),
                                          color: attemptsColor,
                                          icon: Icons.fiber_manual_record,
                                        ),
                                      if (_statistics && active != null)
                                        StatusPill(
                                          _overlayText(context, stats),
                                          color: uprightColor,
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_tracking)
                          ListenableBuilder(
                            listenable: controller.previewFrames,
                            builder: (_, _) => Wrap(
                              spacing: 6,
                              children: [
                                for (final (i, target)
                                    in controller.targets.indexed)
                                  ActionChip(
                                    label: Text(
                                      context.t(
                                        '追跡候補 ${i + 1}',
                                        'Target ${i + 1}',
                                      ),
                                    ),
                                    onPressed: () =>
                                        controller.selectTarget(target),
                                  ),
                              ],
                            ),
                          ),
                        _cameraInformation(context, settings),
                        if (quality.isNotEmpty)
                          DropdownButtonFormField<CameraQuality>(
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: context.t(
                                '解像度とFPSの候補',
                                'Resolution and FPS candidates',
                              ),
                            ),
                            items: [
                              DropdownMenuItem(
                                value: null,
                                child: Text(
                                  context.t('機器の既定値', 'Device default'),
                                ),
                              ),
                              for (final option in quality)
                                DropdownMenuItem(
                                  value: option,
                                  child: Text(
                                    '${option.height}p · ${option.fps} FPS',
                                  ),
                                ),
                            ],
                            key: ValueKey((_previewGeneration, _quality)),
                            initialValue: _quality,
                            onChanged: locked
                                ? null
                                : (value) => _run(() async {
                                    await camera.setQuality(value);
                                    if (mounted) {
                                      setState(() => _quality = value);
                                    }
                                  }),
                          ),
                        if (zoom != null && zoom.$1 < zoom.$2)
                          Slider(
                            value: (_zoom ?? zoom.$1).clamp(zoom.$1, zoom.$2),
                            min: zoom.$1,
                            max: zoom.$2,
                            semanticFormatterCallback: (value) =>
                                value.toStringAsFixed(1),
                            onChanged: _busy
                                ? null
                                : (value) => setState(() => _zoom = value),
                            onChangeEnd: (value) =>
                                _run(() => camera.zoom(value)),
                          ),
                        if (camera.supportsVideo &&
                            camera.videoTypes.isNotEmpty) ...[
                          DropdownButtonFormField<String>(
                            isExpanded: true,
                            initialValue: _format,
                            decoration: InputDecoration(
                              labelText: context.t('動画形式', 'Video format'),
                            ),
                            items: [
                              for (final format in camera.videoTypes)
                                DropdownMenuItem(
                                  value: format,
                                  child: Text(
                                    format.split('/').last.toUpperCase(),
                                  ),
                                ),
                            ],
                            onChanged: _busy || camera.recording
                                ? null
                                : (value) => setState(() => _format = value),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            value: _mic,
                            title: Text(
                              context.t('マイクを録音に使用', 'Record microphone audio'),
                            ),
                            onChanged: _busy || camera.recording
                                ? null
                                : (value) => setState(() => _mic = value),
                          ),
                          FilledButton.icon(
                            onPressed: _busy ? null : () => _run(_toggleRecord),
                            icon: Icon(
                              camera.recording
                                  ? Icons.stop_rounded
                                  : Icons.fiber_manual_record,
                            ),
                            label: Text(
                              camera.recording
                                  ? context.t(
                                      '録画を停止して保存',
                                      'Stop and save video',
                                    )
                                  : context.t('録画を開始', 'Start recording'),
                            ),
                          ),
                          if (camera.hasPendingVideo)
                            TextButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () => _run(camera.downloadPendingVideo),
                              icon: const Icon(Icons.download_outlined),
                              label: Text(
                                context.t(
                                  '録画を直接ファイルに保存',
                                  'Download the stopped recording',
                                ),
                              ),
                            ),
                        ] else
                          Text(
                            context.t(
                              'この環境では録画を利用できません',
                              'Recording is unavailable',
                            ),
                          ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _tracking,
                          title: Text(
                            context.t('追跡候補を表示', 'Show tracking targets'),
                          ),
                          onChanged: (value) =>
                              setState(() => _tracking = value),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _statistics,
                          title: Text(
                            context.t(
                              'プレビューに統計を表示',
                              'Show statistics on preview',
                            ),
                          ),
                          onChanged: (value) =>
                              setState(() => _statistics = value),
                        ),
                        if (camera.supportsOverlay)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            value: _burnOverlay,
                            title: Text(
                              context.t(
                                '表示を録画に焼き込む',
                                'Burn visible overlays into recording',
                              ),
                            ),
                            subtitle: Text(
                              context.t(
                                '高解像度では処理負荷が増えます。',
                                'High resolutions increase processing load.',
                              ),
                            ),
                            onChanged: _busy || camera.recording
                                ? null
                                : (value) =>
                                      setState(() => _burnOverlay = value),
                          ),
                        TextButton(
                          onPressed: locked ? null : () => _run(camera.close),
                          child: Text(context.t('カメラを閉じる', 'Close camera')),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _TrackingBoxes extends CustomPainter {
  const _TrackingBoxes(this.targets);
  final List<TrackedBottle> targets;

  @override
  void paint(Canvas canvas, Size size) {
    final border = Paint()
      ..color = uprightColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final target in targets) {
      canvas.drawRect(
        Rect.fromLTWH(
          target.x * size.width,
          target.y * size.height,
          target.width * size.width,
          target.height * size.height,
        ),
        border,
      );
    }
  }

  @override
  bool shouldRepaint(_TrackingBoxes oldDelegate) =>
      oldDelegate.targets != targets;
}
