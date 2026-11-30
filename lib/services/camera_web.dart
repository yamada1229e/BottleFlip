import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../domain/models.dart';
import 'camera_quality.dart';
import 'frame_sampler_web.dart';
import 'capture_errors_web.dart';
import 'capture_ports.dart';
import 'overlay_web.dart';
import 'video_web.dart';

@JS('BarcodeDetector')
extension type _BarcodeDetector._(JSObject _) implements JSObject {
  external factory _BarcodeDetector(JSObject options);
  external JSPromise<JSArray<_DetectedCode>> detect(JSObject video);
}

extension type _DetectedCode(JSObject _) implements JSObject {
  external String get rawValue;
}

CameraPort createCamera() => _BrowserCamera();

class _BrowserCamera implements CameraPort, RegionCamera {
  final _faults = StreamController<CaptureIssue>.broadcast();
  // One decoder backs both the visible preview and the sampled/overlay frames.
  final _video = web.HTMLVideoElement()
    ..muted = true
    ..setAttribute('playsinline', '');
  final _sampler = VideoFrameSampler();
  static final _canCaptureCanvas = web.HTMLCanvasElement()
      .hasProperty('captureStream'.toJS)
      .toDart;
  web.MediaStream? _stream, _audio;
  web.MediaRecorder? _recording;
  Completer<void>? _recordingStopped;
  Completer<void>? _mediaCancelled;
  bool _savingRecording = false;
  RecordingDraft? _draft;
  Stopwatch? _clock;
  String? _thumbnail;
  OverlayStream? _overlay;
  Timer? _limit;
  bool _disposed = false, _opening = false, _startingRecording = false;
  int _generation = 0;
  CameraQuality? _requested;

  @override
  CaptureIssue? get unavailable => browserSupport('mediaDevices');
  @override
  bool get isOpen => _stream != null;
  @override
  bool get hasFrame =>
      isOpen &&
      _track?.readyState == 'live' &&
      _track?.muted == false &&
      _video.readyState >= 2 &&
      _video.videoWidth > 0;
  @override
  String? get deviceLabel => _track?.label;
  @override
  CameraQuality? get requestedQuality => _requested;
  @override
  bool get recording => _recording != null;
  @override
  bool get recordingActive => _recording?.state == 'recording';
  @override
  bool get hasPendingVideo =>
      recording && !recordingActive && _recordingStopped?.isCompleted == true;
  @override
  bool get supportsOverlay =>
      supportsVideo &&
      _video.hasProperty('requestVideoFrameCallback'.toJS).toDart &&
      _canCaptureCanvas;
  @override
  bool get supportsBarcode =>
      globalContext.hasProperty('BarcodeDetector'.toJS).toDart;
  @override
  bool get supportsVideo =>
      globalContext.hasProperty('MediaRecorder'.toJS).toDart;
  @override
  String? get previewView => isOpen ? 'live-camera' : null;
  @override
  Stream<CaptureIssue> get faults => _faults.stream;

  @override
  void attachPreview(Object element) {
    final host = element as web.HTMLElement;
    host.append(_video);
    _video.style
      ..width = '100%'
      ..height = '100%'
      ..objectFit = 'contain'
      ..pointerEvents = 'none';
  }

  web.MediaStreamTrack? get _track =>
      _stream?.getVideoTracks().toDart.firstOrNull;

  static double? _number(JSObject source, String key) =>
      source.getProperty<JSNumber?>(key.toJS)?.toDartDouble;

  MediaSettings? get _settings {
    final track = _track;
    if (track == null) return null;
    final settings = track.getSettings();
    return (
      width: _number(settings, 'width')?.round(),
      height: _number(settings, 'height')?.round(),
      fps: _number(settings, 'frameRate'),
    );
  }

  @override
  MediaSettings? get actualSettings => _settings;

  (double, double)? _range(String key) {
    final track = _track;
    if (track == null) return null;
    try {
      final range = track.getCapabilities().getProperty<JSObject?>(key.toJS);
      if (range == null) return null;
      final min = _number(range, 'min'), max = _number(range, 'max');
      return min == null || max == null ? null : (min, max);
    } catch (_) {
      return null;
    }
  }

  @override
  (double, double)? get zoomRange => _range('zoom');

  @override
  List<CameraQuality> get qualityOptions {
    final height = _range('height'), fps = _range('frameRate');
    if (height == null || fps == null) return const [];
    return [
      for (final pixels in [480, 720, 1080, 2160])
        if (pixels >= height.$1 && pixels <= height.$2)
          for (final rate in [24, 30, 60, 120, 240])
            if (rate >= fps.$1 && rate <= fps.$2) CameraQuality(pixels, rate),
    ];
  }

  @override
  List<String> get videoTypes => supportsVideo
      ? [
          for (final mime in ['video/webm', 'video/mp4', 'video/quicktime'])
            if (web.MediaRecorder.isTypeSupported(mime)) mime,
        ]
      : const [];

  @override
  Future<bool> cameraPermissionGranted() async {
    try {
      final permission = await web.window.navigator.permissions
          .query({'name': 'camera'}.jsify()! as JSObject)
          .toDart;
      return permission.state == 'granted';
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<CameraChoice>> devices() async {
    if (unavailable case final issue?) throw CaptureException(issue);
    try {
      final devices =
          (await web.window.navigator.mediaDevices
                  .enumerateDevices()
                  .toDart
                  .timeout(const Duration(seconds: 5)))
              .toDart;
      return [
        for (final item in devices)
          if (item.kind == 'videoinput' && item.deviceId.isNotEmpty)
            CameraChoice(item.deviceId, item.label),
      ];
    } catch (error) {
      throw browserFailure(error);
    }
  }

  @override
  Future<void> open(CameraOptions options) async {
    if (unavailable case final issue?) throw CaptureException(issue);
    if (recording || _opening || _startingRecording) {
      throw const CaptureException(CaptureIssue.busy);
    }
    _opening = true;
    final closing = close();
    final generation = _generation;
    try {
      await closing;
      if (generation != _generation || _disposed) {
        throw const CaptureException(CaptureIssue.disconnected);
      }
      final video = {
        if (options.deviceId != null) 'deviceId': {'exact': options.deviceId},
        if (options.deviceId == null && options.facing != null)
          'facingMode': {'ideal': options.facing},
        ..._videoConstraints(options.quality),
      };
      final stream = await _requestMedia(
        web.MediaStreamConstraints(video: video.jsify()!, audio: false.toJS),
      );
      if (generation != _generation || _disposed) {
        _stop(stream);
        throw const CaptureException(CaptureIssue.disconnected);
      }
      _stream = stream;
      _requested = options.quality ?? preferredCameraQuality;
      if (_track case final track? when options.quality == null) {
        await _preferFullHd(track);
      }
      if (generation != _generation || _disposed) {
        throw const CaptureException(CaptureIssue.disconnected);
      }
      for (final track in stream.getVideoTracks().toDart) {
        track.onended = ((web.Event _) {
          if (generation != _generation || _disposed) return;
          unawaited(suspend());
          _faults.add(CaptureIssue.disconnected);
        }).toJS;
      }
      _video.srcObject = stream;
      await _video.play().toDart.timeout(const Duration(seconds: 8));
    } catch (error) {
      if (generation == _generation) await close();
      throw browserFailure(error);
    } finally {
      _opening = false;
    }
  }

  Future<web.MediaStream> _requestMedia(
    web.MediaStreamConstraints constraints,
  ) async {
    if (web.document.hidden || _disposed) {
      throw const CaptureException(CaptureIssue.disconnected);
    }
    final cancelled = _mediaCancelled = Completer<void>();
    try {
      final opening = web.window.navigator.mediaDevices
          .getUserMedia(constraints)
          .toDart
          .then((stream) {
            if (!cancelled.isCompleted && !_disposed && !web.document.hidden) {
              return stream;
            }
            _stop(stream);
            throw const CaptureException(CaptureIssue.disconnected);
          });
      return await Future.any([
        opening,
        cancelled.future.then<web.MediaStream>((_) {
          throw const CaptureException(CaptureIssue.disconnected);
        }),
      ]).timeout(
        const Duration(seconds: 45),
        onTimeout: () {
          throw const CaptureException(CaptureIssue.permission);
        },
      );
    } finally {
      if (!cancelled.isCompleted) cancelled.complete();
      if (identical(_mediaCancelled, cancelled)) _mediaCancelled = null;
    }
  }

  static Map<String, Object> _videoConstraints(CameraQuality? quality) {
    final wanted = quality ?? preferredCameraQuality;
    final kind = quality == null ? 'ideal' : 'exact';
    return {
      if (wanted.width case final width?) 'width': {kind: width},
      'height': {kind: wanted.height},
      'frameRate': {kind: wanted.fps},
      'resizeMode': {'ideal': 'none'},
    };
  }

  Future<void> _preferFullHd(web.MediaStreamTrack track) => preferFullHd(
    actual: () => _settings,
    maxFrameRate: () => _range('frameRate')?.$2,
    apply: (quality) => _apply(track, quality),
  );

  Future<void> _apply(web.MediaStreamTrack track, CameraQuality quality) =>
      track
          .applyConstraints(
            _videoConstraints(quality).jsify()! as web.MediaTrackConstraints,
          )
          .toDart;

  @override
  Future<void> setQuality(CameraQuality? quality) async {
    final track = _track;
    if (track == null) throw const CaptureException(CaptureIssue.noCamera);
    if (recording || _opening || _startingRecording) {
      throw const CaptureException(CaptureIssue.busy);
    }
    try {
      if (quality == null) {
        await _preferFullHd(track);
        _requested = preferredCameraQuality;
      } else {
        await _apply(track, quality);
        _requested = quality;
      }
    } catch (error) {
      throw browserFailure(error, CaptureIssue.constraints);
    }
  }

  @override
  Future<void> zoom(double value) async {
    final range = zoomRange;
    final track = _track;
    if (range == null ||
        track == null ||
        !value.isFinite ||
        value < range.$1 ||
        value > range.$2) {
      throw const CaptureException(CaptureIssue.constraints);
    }
    try {
      await track
          .applyConstraints(
            {
                  'advanced': [
                    {'zoom': value},
                  ],
                }.jsify()!
                as web.MediaTrackConstraints,
          )
          .toDart;
    } catch (error) {
      throw browserFailure(error, CaptureIssue.constraints);
    }
  }

  @override
  Future<String?> scanBarcode() async {
    if (!supportsBarcode || !isOpen || _video.readyState < 2) {
      throw const CaptureException(CaptureIssue.unavailable);
    }
    try {
      final detector = _BarcodeDetector(
        {
              'formats': ['ean_13', 'ean_8'],
            }.jsify()!
            as JSObject,
      );
      final codes = (await detector.detect(_video).toDart).toDart;
      return codes.map((item) => item.rawValue).where(validBarcode).firstOrNull;
    } catch (error) {
      throw browserFailure(error);
    }
  }

  @override
  CameraFrame? frame(int ms) =>
      hasFrame && !web.document.hidden ? _sampler.sample(_video, ms) : null;

  @override
  CameraFrame? frameNear(int ms, OverlayBox region) =>
      hasFrame && !web.document.hidden
      ? _sampler.sample(_video, ms, region)
      : null;

  @override
  Future<void> beginRecording({
    required bool microphone,
    required String mime,
    RecordingOverlay Function()? overlay,
  }) async {
    if (recording || _startingRecording) {
      throw const CaptureException(CaptureIssue.busy);
    }
    final stream = _stream;
    if (stream == null || !videoTypes.contains(mime)) {
      throw const CaptureException(CaptureIssue.unavailable);
    }
    final generation = _generation;
    _startingRecording = true;
    try {
      if (microphone) {
        final audio = await _requestMedia(
          web.MediaStreamConstraints(video: false.toJS, audio: true.toJS),
        );
        if (_disposed || generation != _generation) {
          _stop(audio);
          throw const CaptureException(CaptureIssue.disconnected);
        }
        _audio = audio;
      }
      if (overlay != null) {
        final fps = _settings?.fps;
        if (!supportsOverlay || fps == null) {
          throw const CaptureException(CaptureIssue.constraints);
        }
        _overlay = OverlayStream(_video, fps, overlay);
      }
      final tracks = <web.MediaStreamTrack>[
        ...(_overlay?.stream ?? stream).getVideoTracks().toDart,
        ...?_audio?.getAudioTracks().toDart,
      ];
      final withAudio = _audio?.getAudioTracks().toDart.isNotEmpty ?? false;
      final recorder = web.MediaRecorder(
        web.MediaStream(tracks.toJS),
        web.MediaRecorderOptions(mimeType: mime),
      );
      final stopped = Completer<void>();
      var size = 0;
      void stopWith(CaptureIssue issue) {
        if (recorder.state != 'recording') return;
        _clock?.stop();
        recorder.stop();
        if (!_disposed) _faults.add(issue);
      }

      final settings = _settings;
      final draft = RecordingDraft(
        VideoEntry(
          id: 'interrupted-${web.window.crypto.randomUUID()}',
          created: DateTime.now(),
          durationMs: 0,
          mime: recorder.mimeType,
          size: 0,
          width: settings?.width,
          height: settings?.height,
          fps: settings?.fps,
          hasAudio: withAudio,
        ),
        stopWith,
      );
      _draft = draft;
      recorder.ondataavailable = ((web.BlobEvent event) {
        if (stopped.isCompleted || event.data.size == 0) return;
        if (size + event.data.size > 96 * 1024 * 1024) {
          if (recorder.state == 'recording') {
            stopWith(CaptureIssue.limit);
          } else if (!_disposed) {
            _faults.add(CaptureIssue.limit);
          }
          return;
        }
        size += event.data.size;
        draft.append(event.data, _clock?.elapsedMilliseconds ?? 0);
        if (size >= 88 * 1024 * 1024) stopWith(CaptureIssue.limit);
      }).toJS;
      recorder.onerror = ((web.Event _) => stopWith(
        CaptureIssue.invalidData,
      )).toJS;
      recorder.onstop = ((web.Event _) {
        if (identical(_recording, recorder)) {
          _clock?.stop();
          _stop(_audio);
          _audio = null;
          _overlay?.close();
          _overlay = null;
        }
        if (!stopped.isCompleted) stopped.complete();
      }).toJS;
      _thumbnail = _takeThumbnail();
      recorder.start(1000);
      _recording = recorder;
      _recordingStopped = stopped;
      _clock = Stopwatch()..start();
      _limit = Timer(
        const Duration(minutes: 10),
        () => stopWith(CaptureIssue.limit),
      );
    } catch (error) {
      _clearRecording();
      throw browserFailure(error);
    } finally {
      _startingRecording = false;
    }
  }

  String? _takeThumbnail() {
    if (_video.readyState < 2 || _video.videoWidth <= 0) return null;
    final preview = web.HTMLCanvasElement()
      ..width = 160
      ..height = 90;
    final context = preview.getContext('2d') as web.CanvasRenderingContext2D;
    context.drawImage(_video, 0, 0, 160, 90);
    final encoded = preview.toDataURL('image/jpeg', .65.toJS).split(',').last;
    return encoded.length > 18000 ? null : encoded;
  }

  @override
  Future<VideoEntry> endRecording({
    required String id,
    String? playerId,
    String? bottleId,
    String? sessionId,
  }) async {
    final draft = _draft, stopped = _recordingStopped;
    if (draft == null || stopped == null) {
      throw const CaptureException(CaptureIssue.disconnected);
    }
    if (_savingRecording) throw const CaptureException(CaptureIssue.busy);
    _savingRecording = true;
    try {
      _stopRecorder();
      await stopped.future.timeout(const Duration(seconds: 8));
      final size = await draft.size();
      if (size == 0) {
        _clearRecording();
        throw const CaptureException(CaptureIssue.invalidData);
      }
      final entry = VideoEntry(
        id: id,
        created: draft.metadata.created,
        durationMs: draft.durationMs,
        mime: draft.metadata.mime,
        size: size,
        width: draft.metadata.width,
        height: draft.metadata.height,
        fps: draft.metadata.fps,
        playerId: playerId,
        bottleId: bottleId,
        sessionId: sessionId,
        thumbnail: _thumbnail,
        hasAudio: draft.metadata.hasAudio,
      );
      final saved = await draft.save(entry);
      _clearRecording();
      return saved;
    } finally {
      _savingRecording = false;
    }
  }

  @override
  Future<void> downloadPendingVideo() async {
    final draft = _draft;
    if (!hasPendingVideo || draft == null) {
      throw const CaptureException(CaptureIssue.invalidData);
    }
    final blob = await draft.file();
    if (blob.size == 0) throw const CaptureException(CaptureIssue.invalidData);
    downloadVideoBlob(
      blob,
      'bottleflip-video-${draft.metadata.created.millisecondsSinceEpoch}.${draft.metadata.extension}',
    );
  }

  void _stopRecorder() {
    _clock?.stop();
    final recorder = _recording;
    if (recorder != null && recorder.state != 'inactive') recorder.stop();
  }

  void _clearRecording() {
    _limit?.cancel();
    _limit = null;
    final recorder = _recording;
    recorder?.ondataavailable = null;
    recorder?.onerror = null;
    recorder?.onstop = null;
    _recording = null;
    _recordingStopped = null;
    _draft = null;
    _thumbnail = null;
    _clock = null;
    _stop(_audio);
    _audio = null;
    _overlay?.close();
    _overlay = null;
  }

  static void _stop(web.MediaStream? stream) {
    for (final track
        in stream?.getTracks().toDart ?? <web.MediaStreamTrack>[]) {
      track.stop();
    }
  }

  @override
  Future<void> suspend() async {
    _sampler.clear();
    _generation++;
    final cancelled = _mediaCancelled;
    if (cancelled != null && !cancelled.isCompleted) cancelled.complete();
    _stopRecorder();
    _stop(_audio);
    _audio = null;
    _stop(_stream);
    _stream = null;
    _requested = null;
    _video.pause();
    _video.srcObject = null;
    _video.remove();
  }

  @override
  Future<void> close({bool discardRecording = false}) async {
    await suspend();
    if (discardRecording && _draft != null) {
      if (_savingRecording) throw const CaptureException(CaptureIssue.busy);
      await _recordingStopped?.future.timeout(const Duration(seconds: 8));
      await _draft?.discard();
    }
    _clearRecording();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(close());
    unawaited(_faults.close());
  }
}
