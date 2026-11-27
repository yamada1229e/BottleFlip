import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import '../services/capture_ports.dart';
import '../services/controller.dart';
import 'design.dart';
import 'capture_labels.dart';
import 'device.dart';

Future<void> openCapture(BuildContext context, FlipController controller) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => CapturePage(controller)));

class CapturePage extends StatefulWidget {
  const CapturePage(this.controller, {super.key});
  final FlipController controller;

  @override
  State<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends State<CapturePage> with WidgetsBindingObserver {
  FlipController get controller => widget.controller;
  CameraPort get camera => controller.camera;
  final _water = TextEditingController();
  final _recordTime = Stopwatch();
  late final Timer _ticker;
  late final StreamSubscription<CaptureIssue> _faults;
  List<CameraChoice> _choices = [];
  String? _cameraId, _bottle, _player, _format;
  CameraQuality? _quality;
  String _facing = 'environment';
  bool _mic = false, _tracking = true, _statistics = true, _busy = false;
  bool _leave = false;
  int _previewGeneration = 0;
  double? _zoom;
  PracticeSession? _related;
  String? _videoPlayer, _videoBottle;

  @override
  void initState() {
    super.initState();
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
    if (state == AppLifecycleState.detached) unawaited(_close());
  }

  Future<void> _close() async {
    await camera.close();
    await controller.finish();
    _recordTime.stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.cancel();
    unawaited(_faults.cancel());
    unawaited(_close());
    _water.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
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
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openCamera() async {
    await camera.open(
      CameraOptions(deviceId: _cameraId, facing: _facing, quality: _quality),
    );
    _previewGeneration++;
    _zoom = null;
    _choices = await camera.devices();
    if (!_choices.any((choice) => choice.id == _cameraId)) _cameraId = null;
    if (!camera.videoTypes.contains(_format)) {
      _format = camera.videoTypes.firstOrNull;
    }
  }

  Future<void> _start(CaptureMode mode) async {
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
    if (mode != CaptureMode.ble && !camera.isOpen) await _openCamera();
    await controller.start(mode, _player, bottleId: _bottle, waterMl: water);
  }

  Future<void> _toggleRecord() async {
    if (camera.recording) {
      await controller.finishVideo(
        related: _related,
        playerId: _videoPlayer,
        bottleId: _videoBottle,
      );
      _recordTime.stop();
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
    await camera.beginRecording(microphone: _mic, mime: mime);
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
      final recent = active == null
          ? const <FlipRecord>[]
          : controller.data.records.where((r) => r.sessionId == active.id);
      final stats = FlipStats.from(recent);
      final last = recent.lastOrNull;
      final zoom = camera.zoomRange;
      final quality = camera.qualityOptions;
      return PopScope(
        canPop: _leave || !_busy && !camera.recording,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop || _busy || !camera.recording) return;
          final confirmed = await confirm(
            context,
            context.t('録画を破棄', 'Discard recording'),
            context.t('保存せずに録画を終了します。', 'End recording without saving.'),
          );
          if (!mounted || !confirmed) return;
          await _close();
          if (context.mounted) {
            setState(() => _leave = true);
            Navigator.pop(context);
          }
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
                    if (active != null) ...[
                      StatusPill(
                        context.mode(active.mode),
                        icon: Icons.sensors_rounded,
                        color: uprightColor,
                      ),
                      if (last != null) Text(context.outcome(last.outcome)),
                      FilledButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() async {
                                await controller.finish();
                              }),
                        child: Text(context.t('計測を終了', 'End measurement')),
                      ),
                    ] else ...[
                      for (final mode in const [
                        CaptureMode.camera,
                        CaptureMode.ble,
                        CaptureMode.hybrid,
                      ])
                        ListTile(
                          leading: Icon(
                            mode == CaptureMode.ble
                                ? Icons.bluetooth
                                : Icons.videocam_outlined,
                          ),
                          title: Text(context.mode(mode)),
                          subtitle: _modeHint(context, mode),
                          enabled:
                              !locked && controller.unavailable(mode) == null,
                          onTap: locked || controller.unavailable(mode) != null
                              ? null
                              : () => _run(() => _start(mode)),
                        ),
                      TextButton.icon(
                        onPressed: locked
                            ? null
                            : () => openDevice(context, controller),
                        icon: const Icon(Icons.bluetooth),
                        label: Text(context.t('BLE デバイス', 'BLE device')),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Surface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionHeading(context.t('カメラと動画', 'Camera & video')),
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
                        onPressed: locked ? null : () => _run(_openCamera),
                        child: Text(
                          camera.isOpen
                              ? context.t('カメラ設定を適用', 'Apply camera settings')
                              : context.t('カメラを開く', 'Open camera'),
                        ),
                      ),
                      if (camera.isOpen) ...[
                        AspectRatio(
                          aspectRatio: 16 / 9,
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
                                      tagName: 'video',
                                      onElementCreated: camera.attachPreview,
                                    ),
                                  ),
                                ),
                                if (_tracking)
                                  Positioned(
                                    left: 8,
                                    bottom: 8,
                                    right: 8,
                                    child: Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        for (final (i, target)
                                            in controller.targets.indexed)
                                          ActionChip(
                                            label: Text(
                                              context.t('追跡候補 $i', 'Target $i'),
                                            ),
                                            onPressed: () =>
                                                controller.selectTarget(target),
                                          ),
                                      ],
                                    ),
                                  ),
                                if (camera.recording)
                                  Positioned(
                                    top: 8,
                                    left: 8,
                                    child: StatusPill(
                                      '${context.t('録画中', 'REC')} ${_recordTime.elapsed.inSeconds} s',
                                      color: attemptsColor,
                                      icon: Icons.fiber_manual_record,
                                    ),
                                  ),
                                if (_statistics && active != null)
                                  Positioned(
                                    right: 8,
                                    top: 8,
                                    child: StatusPill(
                                      _overlayText(context, stats),
                                      color: uprightColor,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (settings != null)
                          Text(
                            [
                              if (settings.width != null &&
                                  settings.height != null)
                                '${settings.width} × ${settings.height}',
                              if (settings.fps != null)
                                '${settings.fps!.toStringAsFixed(1)} FPS',
                            ].join(' · '),
                          ),
                        if (quality.isNotEmpty)
                          DropdownButtonFormField<CameraQuality>(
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
                            onChanged: locked
                                ? null
                                : (value) => _run(() async {
                                    _quality = value;
                                    await _openCamera();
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
