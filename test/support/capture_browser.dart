import 'dart:js_interop';

import 'package:bottleflip/services/capture_ports.dart';
import 'package:bottleflip/services/camera_web.dart';
import 'package:bottleflip/services/video_web.dart';

import 'indexeddb_browser.dart' show check;

@JS('denyTestCamera')
external void _denyCamera(bool denied);

@JS('blockTestVideoStorage')
external void _blockVideoStorage(bool blocked);

@JS('audioRequests')
external int get _audioRequests;

Future<void> verifyBrowserCapture() async {
  final camera = createCamera();
  final library = createVideoLibrary();
  check(camera.unavailable == null, 'Camera unavailable even in fixture');
  var step = 'denied camera';
  try {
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
      (await library.list()).single.sessionId == 'test-session',
      'Session link not preserved',
    );
    final media = await library.play(video.id);
    check(media.url.startsWith('blob:'), 'Playback escaped local storage');
    media.release();
    await library.favorite(video.id, true);
    check((await library.list()).single.favorite, 'Favorite not persisted');
    step = 'exporting a separate clip';
    final clip = await library.cut(video.id, 'fixture-clip', 230, 1000);
    check(
      clip.size > 0 && clip.sourceVideoId == video.id,
      'Clip was not generated',
    );
    check((await library.list()).length == 2, 'Clip overwrote the source');
    await library.delete(clip.id);
    await library.delete(video.id);
    check((await library.list()).isEmpty, 'Video deletion failed');
    step = 'recording burned overlays';
    check(camera.supportsOverlay, 'Chrome did not offer recording overlays');
    await camera.beginRecording(
      microphone: false,
      mime: camera.videoTypes.first,
      overlay: () => const RecordingOverlay(
        stats: 'TEST 1 / 1',
        boxes: [(x: .2, y: .2, width: .25, height: .4)],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    step = 'saving a recording after a rejected storage write';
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
    final burned = await camera.endRecording(id: 'fixture-overlay');
    check(
      burned.size > 0 &&
          burned.width == video.width &&
          burned.height == video.height,
      'Composited recording changed the reported dimensions or was empty',
    );
    await library.delete(burned.id);
    await camera.close();
    check(!camera.isOpen, 'Camera did not close');
  } catch (error, stack) {
    Error.throwWithStackTrace(StateError('$step failed ($error)'), stack);
  } finally {
    camera.dispose();
  }
}
