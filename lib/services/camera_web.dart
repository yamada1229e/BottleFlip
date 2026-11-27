import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../domain/models.dart';
import 'camera_quality.dart';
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

class _BrowserCamera implements CameraPort {
  final _faults = StreamController<CaptureIssue>.broadcast();
  final _video = web.HTMLVideoElement()
    ..muted = true
    ..setAttribute('playsinline', '');
  final _canvas = web.HTMLCanvasElement();
  web.MediaStream? _stream, _audio;
  web.MediaRecorder? _recording;
  Completer<({web.Blob? file, CaptureIssue? issue})>? _result;
  Stopwatch? _clock;
  DateTime? _started;
  String? _thumbnail;
  MediaSettings? _recordingSettings;
  OverlayStream? _overlay;
  bool _withAudio = false;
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
      recording && !recordingActive && _result?.isCompleted == true;
  @override
  bool get supportsOverlay =>
      supportsVideo &&
      _video.hasProperty('requestVideoFrameCallback'.toJS).toDart &&
      _canvas.hasProperty('captureStream'.toJS).toDart;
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
    final preview = element as web.HTMLVideoElement;
    preview
      ..srcObject = _stream
      ..muted = true
      ..autoplay = true
      ..setAttribute('playsinline', '');
    preview.style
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
          (await web.window.navigator.mediaDevices.enumerateDevices().toDart)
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
      final video = {
        if (options.deviceId != null) 'deviceId': {'exact': options.deviceId},
        if (options.deviceId == null && options.facing != null)
          'facingMode': {'ideal': options.facing},
        ..._videoConstraints(options.quality),
      };
      final stream = await web.window.navigator.mediaDevices
          .getUserMedia(
            web.MediaStreamConstraints(
              video: video.jsify()!,
              audio: false.toJS,
            ),
          )
          .toDart;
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
          unawaited(close());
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
  CameraFrame? frame(int ms) {
    if (!hasFrame) return null;
    final longSide = math.max(_video.videoWidth, _video.videoHeight);
    final scale = math.min(1.0, 320 / longSide);
    final width = math.max(1, (_video.videoWidth * scale).round());
    final height = math.max(1, (_video.videoHeight * scale).round());
    if (_canvas.width != width || _canvas.height != height) {
      _canvas
        ..width = width
        ..height = height;
    }
    final context = _canvas.getContext('2d') as web.CanvasRenderingContext2D;
    context.drawImage(_video, 0, 0, width, height);
    final rgba = context.getImageData(0, 0, width, height).data.toDart;
    return CameraFrame(width, height, Uint8List.fromList(rgba), ms);
  }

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
        final audio = await web.window.navigator.mediaDevices
            .getUserMedia(
              web.MediaStreamConstraints(video: false.toJS, audio: true.toJS),
            )
            .toDart;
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
      _withAudio = _audio?.getAudioTracks().toDart.isNotEmpty ?? false;
      final recorder = web.MediaRecorder(
        web.MediaStream(tracks.toJS),
        web.MediaRecorderOptions(mimeType: mime),
      );
      final result = Completer<({web.Blob? file, CaptureIssue? issue})>();
      final chunks = <web.Blob>[];
      var size = 0;
      void fail(CaptureIssue issue) {
        if (result.isCompleted) return;
        chunks.clear();
        result.complete((file: null, issue: issue));
        unawaited(close());
        if (!_disposed) _faults.add(issue);
      }

      void stopAtLimit() {
        if (recorder.state != 'recording') return;
        _clock?.stop();
        recorder.stop();
        if (!_disposed) _faults.add(CaptureIssue.limit);
      }

      recorder.ondataavailable = ((web.BlobEvent event) {
        if (result.isCompleted || event.data.size == 0) return;
        size += event.data.size;
        if (size > 96 * 1024 * 1024) {
          fail(CaptureIssue.limit);
        } else {
          chunks.add(event.data);
          if (size >= 88 * 1024 * 1024) stopAtLimit();
        }
      }).toJS;
      recorder.onerror = ((web.Event _) => fail(CaptureIssue.invalidData)).toJS;
      recorder.onstop = ((web.Event _) {
        if (identical(_recording, recorder)) {
          _clock?.stop();
          _stop(_audio);
          _audio = null;
          _overlay?.close();
          _overlay = null;
        }
        if (result.isCompleted) return;
        try {
          final file = web.Blob(
            <JSAny>[...chunks].toJS,
            web.BlobPropertyBag(type: recorder.mimeType),
          );
          result.complete((file: file, issue: null));
        } catch (_) {
          fail(CaptureIssue.invalidData);
        }
      }).toJS;
      _thumbnail = _takeThumbnail();
      recorder.start(1000);
      _recording = recorder;
      _result = result;
      _recordingSettings = _settings;
      _started = DateTime.now();
      _clock = Stopwatch()..start();
      _limit = Timer(const Duration(minutes: 10), stopAtLimit);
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
    final recorder = _recording, result = _result;
    if (recorder == null || result == null) {
      throw const CaptureException(CaptureIssue.disconnected);
    }
    final duration = _clock!.elapsedMilliseconds;
    final settings = _recordingSettings;
    final started = _started!;
    var retain = false;
    try {
      if (recorder.state != 'inactive') recorder.stop();
      final captured = await result.future.timeout(const Duration(seconds: 8));
      if (captured.issue case final issue?) throw CaptureException(issue);
      final blob = captured.file!;
      if (blob.size == 0) {
        throw const CaptureException(CaptureIssue.invalidData);
      }
      final entry = VideoEntry(
        id: id,
        created: started,
        durationMs: duration,
        mime: blob.type,
        size: blob.size,
        width: settings?.width,
        height: settings?.height,
        fps: settings?.fps,
        playerId: playerId,
        bottleId: bottleId,
        sessionId: sessionId,
        thumbnail: _thumbnail,
        hasAudio: _withAudio,
      );
      try {
        await storeRecording(entry, blob);
      } catch (_) {
        retain = true;
        throw const CaptureException(CaptureIssue.storage);
      }
      return entry;
    } finally {
      if (!retain) _clearRecording();
    }
  }

  @override
  Future<void> downloadPendingVideo() async {
    final pending = _result;
    if (!hasPendingVideo || pending == null) {
      throw const CaptureException(CaptureIssue.invalidData);
    }
    final captured = await pending.future;
    final blob = captured.file;
    if (blob == null) {
      throw CaptureException(captured.issue ?? CaptureIssue.invalidData);
    }
    final extension = blob.type.startsWith('video/mp4')
        ? 'mp4'
        : blob.type.startsWith('video/quicktime')
        ? 'mov'
        : 'webm';
    downloadVideoBlob(
      blob,
      'bottleflip-video-${_started!.millisecondsSinceEpoch}.$extension',
    );
  }

  void _clearRecording() {
    _limit?.cancel();
    _limit = null;
    _recording = null;
    _result = null;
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
  Future<void> close() async {
    _generation++;
    final recorder = _recording;
    final result = _result;
    if (result != null && !result.isCompleted) {
      result.complete((file: null, issue: CaptureIssue.disconnected));
    }
    if (recorder != null && recorder.state != 'inactive') recorder.stop();
    _clearRecording();
    _stop(_stream);
    _stream = null;
    _requested = null;
    _video.srcObject = null;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(close());
    unawaited(_faults.close());
  }
}
