import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'package:bottleflip/services/capture_ports.dart';
import 'package:bottleflip/services/camera_web.dart';
import 'package:bottleflip/services/video_web.dart';

import 'indexeddb_browser.dart' show check;
import 'recording_draft_browser.dart';

@JS('denyTestCamera')
external void _denyCamera(bool denied);

@JS('blockTestVideoStorage')
external void _blockVideoStorage(bool blocked);

@JS('blockTestPartStorage')
external void _blockPartStorage(bool blocked);

@JS('holdTestCamera')
external void _holdCamera();

@JS('testCameraWaiting')
external bool _cameraWaiting();

@JS('releaseTestCamera')
external void _releaseCamera();

@JS('testLateCameraReleased')
external bool _lateCameraReleased();

Future<void> _waitFor(bool Function() value, String failure) async {
  final timer = Stopwatch()..start();
  while (!value() && timer.elapsed < const Duration(seconds: 4)) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  check(value(), failure);
}

@JS('audioRequests')
external int get _audioRequests;

@JS('disconnectFixtureCamera')
external void _disconnectCamera();

@JS('fixtureMicrophoneReleased')
external bool _microphoneReleased();

extension type _FrameMetadata(JSObject _) implements JSObject {
  external double get mediaTime;
}

Future<String> _inspectMovie(MediaLink link, VideoEntry entry) async {
  final element = web.HTMLVideoElement()
    ..muted = true
    ..src = link.url;
  try {
    await element.play().toDart.timeout(const Duration(seconds: 5));
    check(
      element.videoWidth == entry.width && element.videoHeight == entry.height,
      'Decoded dimensions differ from camera metadata',
    );
    final ticks = <double>[];
    final done = Completer<void>();
    late JSFunction next;
    next = ((double _, _FrameMetadata frame) {
      ticks.add(frame.mediaTime);
      if (ticks.length >= 6) {
        done.complete();
      } else {
        element.requestVideoFrameCallback(next);
      }
    }).toJS;
    element.requestVideoFrameCallback(next);
    await done.future.timeout(const Duration(seconds: 4));
    final fps = (ticks.length - 1) / (ticks.last - ticks.first);
    check(fps.isFinite && fps > 0, 'No advancing video timestamps');
    return '${element.videoWidth}x${element.videoHeight} ${fps.toStringAsFixed(1)} presented fps ${entry.mime}';
  } finally {
    element.pause();
    element.removeAttribute('src');
    element.load();
    link.release();
  }
}

Future<String> verifyBrowserCapture() async {
  final camera = createCamera();
  final library = createVideoLibrary();
  check(camera.unavailable == null, 'Camera unavailable even in fixture');
  var step = 'denied camera';
  try {
    await verifyDraftRecovery();
    _denyCamera(true);
    try {
      await camera.open(const CameraOptions());
      throw StateError('Camera should not open when access is denied');
    } on CaptureException catch (error) {
      check(
        error.issue == CaptureIssue.permission,
        'Expected permission error',
      );
      check(!camera.isOpen, 'Failed camera request leaked state');
    } finally {
      _denyCamera(false);
    }
    step = 'suspending a pending camera request';
    _holdCamera();
    final request = camera
        .open(const CameraOptions())
        .then<Object?>((_) => null, onError: (Object error) => error);
    await _waitFor(
      () => _cameraWaiting(),
      'Permission request was not captured by fixture',
    );
    await camera.suspend();
    final error = await request.timeout(const Duration(seconds: 2));
    check(
      error is CaptureException && error.issue == CaptureIssue.disconnected,
      'Suspending did not cancel the pending request',
    );
    _releaseCamera();
    await _waitFor(
      () => _lateCameraReleased(),
      'Late permission response left a camera track open',
    );
    check(!camera.isOpen, 'A late response reopened the camera');

    step = 'opening fake camera';
    await camera.open(const CameraOptions());
    check(camera.isOpen, 'Fake browser camera did not open');
    check(
      camera.requestedQuality == const CameraQuality(1080, 60),
      'Did not request FHD 60',
    );
    check(
      camera.actualSettings?.width != null,
      'Actual capture width was not reported',
    );
    final frame = camera.frame(10);
    check(frame != null, 'Local video frame not available');
    check(
      frame!.width <= 320 && frame.height <= 320,
      'Inference frame was not separately scaled',
    );
    check(camera.videoTypes.isNotEmpty, 'No recordable Chrome MIME type');
    step = 'starting recorder';
    await camera.beginRecording(
      microphone: false,
      mime: camera.videoTypes.first,
    );
    check(camera.recording, 'Recorder failed to start');
    await Future<void>.delayed(const Duration(milliseconds: 1300));
    step = 'stopping and saving recording';
    final video = await camera.endRecording(
      id: 'fixture-video',
      sessionId: 'test-session',
    );
    check(!camera.recording, 'Recorder did not stop');
    check(
      _audioRequests == 0,
      'Silent recording requested microphone permission',
    );
    check(video.durationMs > 1000 && video.size > 0, 'Invalid file metadata');
    step = 'loading recordings';
    check(
      (await library.inspect()).entries.single.sessionId == 'test-session',
      'Session link not preserved',
    );
    final media = await library.play(video.id);
    check(media.url.startsWith('blob:'), 'Playback escaped local storage');
    final format = await _inspectMovie(media, video);
    await library.favorite(video.id, true);
    check(
      (await library.inspect()).entries.single.favorite,
      'Favorite not persisted',
    );
    step = 'exporting a separate clip';
    final clip = await library.cut(video.id, 'fixture-clip', 230, 1000);
    check(
      clip.size > 0 && clip.sourceVideoId == video.id,
      'Clip was not generated',
    );
    check(
      (await library.inspect()).entries.length == 2,
      'Clip overwrote the source',
    );
    for (final saved in (await library.inspect()).entries) {
      await library.delete(saved.id, expectedRevision: saved.storageRevision);
    }
    check((await library.inspect()).entries.isEmpty, 'Video deletion failed');
    step = 'recording burned overlays';
    check(camera.supportsOverlay, 'Chrome did not offer recording overlays');
    _blockPartStorage(true);
    await camera.beginRecording(
      microphone: false,
      mime: camera.videoTypes.first,
      overlay: () => const RecordingOverlay(
        stats: 'TEST 1 / 1',
        boxes: [(x: .2, y: .2, width: .25, height: .4)],
      ),
    );
    try {
      await _waitFor(
        () => camera.hasPendingVideo,
        'Chunk quota failure did not stop recording',
      );
    } finally {
      _blockPartStorage(false);
    }
    step = 'saving a recording after rejected chunk and final storage writes';
    _blockVideoStorage(true);
    try {
      await camera.endRecording(id: 'fixture-overlay');
      throw StateError('Expected storage failure');
    } on CaptureException catch (error) {
      check(
        error.issue == CaptureIssue.storage,
        'Rejected write was not reported',
      );
      check(camera.hasPendingVideo, 'Rejected write discarded the recording');
    } finally {
      _blockVideoStorage(false);
    }
    await camera.suspend();
    check(
      !camera.isOpen && camera.hasPendingVideo,
      'Suspension lost the stopped recording',
    );
    final burned = await camera.endRecording(id: 'fixture-overlay');
    check(
      burned.size > 0 &&
          burned.width == video.width &&
          burned.height == video.height,
      'Composited recording changed the reported dimensions or was empty',
    );
    await _inspectMovie(await library.play(burned.id), burned);
    final savedBurned = (await library.inspect()).entries.single;
    await library.delete(
      burned.id,
      expectedRevision: savedBurned.storageRevision,
    );

    step = 'camera disconnect during microphone-enabled recording';
    await camera.open(const CameraOptions());
    await camera.beginRecording(
      microphone: true,
      mime: camera.videoTypes.first,
    );
    check(_audioRequests == 1, 'Expected one explicit microphone request');
    await Future<void>.delayed(const Duration(milliseconds: 1250));
    _disconnectCamera();
    await _waitFor(
      () => camera.hasPendingVideo,
      'Disconnection did not finalize the draft',
    );
    check(
      !camera.isOpen && _microphoneReleased(),
      'Track survived disconnection',
    );
    final disconnected = await camera.endRecording(id: 'fixture-disconnected');
    check(
      disconnected.hasAudio == true && disconnected.size > 0,
      'Did not preserve the stopped recording',
    );
    await _inspectMovie(await library.play(disconnected.id), disconnected);
    final savedDisconnected = (await library.inspect()).entries.single;
    await library.delete(
      disconnected.id,
      expectedRevision: savedDisconnected.storageRevision,
    );

    await camera.close();
    check(!camera.isOpen, 'Camera did not close');
    return format;
  } catch (error, stack) {
    Error.throwWithStackTrace(StateError('$step failed ($error)'), stack);
  } finally {
    camera.dispose();
  }
}
