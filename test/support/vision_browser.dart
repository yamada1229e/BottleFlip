import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/capture_ports.dart';
import 'package:bottleflip/services/frame_sampler_web.dart';
import 'package:bottleflip/services/judgment.dart';
import 'package:bottleflip/services/inference_web.dart';
import 'package:bottleflip/services/vision.dart';
import 'package:web/web.dart' as web;

import 'indexeddb_browser.dart' show check;

Future<int> verifyBrowserVision() async {
  final inference = createInference();
  await (inference as PreparableInference).prepare();
  final camera = createInference();
  try {
    var detected = 0;
    for (final path in ['pet-photo-one.jpg', 'pet-photo-two.jpg']) {
      final response = await web.window.fetch('/$path'.toJS).toDart;
      check(response.ok, 'Missing licensed bottle photo');
      final source = await web.window
          .createImageBitmap((await response.blob().toDart))
          .toDart;
      final ratio = 320 / source.height;
      final canvas = web.HTMLCanvasElement()
        ..width = (ratio * source.width).round()
        ..height = 320;
      final context = canvas.getContext('2d') as web.CanvasRenderingContext2D;
      context.drawImage(source, 0, 0, canvas.width, canvas.height);
      source.close();
      final pixels = context
          .getImageData(0, 0, canvas.width, canvas.height)
          .data
          .toDart;
      final results = await camera.detect(
        CameraFrame(canvas.width, canvas.height, Uint8List.fromList(pixels), 0),
      );
      if (results.any((item) => item.valid)) detected++;
    }
    check(
      detected > 0,
      'The shipped model did not detect either licensed real bottle photo',
    );
    final blank = Uint8List(320 * 240 * 4);
    check(
      (await camera.detect(CameraFrame(320, 240, blank, 0))).isEmpty,
      'A blank frame unexpectedly had bottle detections',
    );
    return detected;
  } finally {
    await inference.dispose();
    await camera.dispose();
  }
}

Future<String> reviewPublicFlipVideo() async {
  final model = createInference();
  final init = Stopwatch()..start();
  await (model as PreparableInference).prepare();
  init.stop();
  final response = await web.window.fetch('/evaluation-clip'.toJS).toDart;
  check(response.ok, 'Could not load the local public flip fixture');
  final url = web.URL.createObjectURL(await response.blob().toDart);
  final video = web.HTMLVideoElement()..preload = 'auto';
  final ready = Completer<void>();
  try {
    video.onloadeddata = ((web.Event _) {
      if (!ready.isCompleted) ready.complete();
    }).toJS;
    video.src = url;
    await ready.future.timeout(const Duration(seconds: 10));
    final sampler = VideoFrameSampler();
    final latencies = <int>[];
    var roiFrames = 0;
    final tracker = VisionTracker(MeasurementRules.defaults);
    final fusion = MeasurementFusion(
      CaptureMode.camera,
      MeasurementRules.defaults,
    );
    final counts = <Outcome, int>{};
    var frames = 0, detections = 0, signed = 0;
    final duration = math.min(12000, (video.duration * 1000).floor());
    for (var ms = 0; ms < duration; ms += 66) {
      if (ms > 0) {
        final seeked = Completer<void>();
        video.onseeked = ((web.Event _) {
          if (!seeked.isCompleted) seeked.complete();
        }).toJS;
        video.currentTime = ms / 1000;
        if (video.seeking) {
          await seeked.future.timeout(const Duration(seconds: 3));
        }
      }
      final target = tracker.target;
      final watch = Stopwatch()..start();
      final frame = sampler.sample(
        video,
        ms,
        target == null
            ? null
            : (
                x: target.x,
                y: target.y,
                width: target.width,
                height: target.height,
              ),
      );
      if (frame.detail != null) roiFrames++;
      final candidates = await model.detect(frame);
      latencies.add(watch.elapsedMicroseconds);
      frames++;
      if (candidates.isNotEmpty) detections++;
      if (candidates.any((item) => item.neckDirectionX != null)) signed++;
      if (tracker.update(candidates, ms) case final reading?) {
        for (final judgment in fusion.add(reading, ms)) {
          counts.update(
            judgment.outcome,
            (value) => value + 1,
            ifAbsent: () => 1,
          );
        }
      }
    }
    sampler.clear();
    latencies.sort();
    final median = latencies[latencies.length ~/ 2] / 1000;
    final p95 = latencies[((latencies.length - 1) * .95).round()] / 1000;
    final classification = counts.entries
        .map((item) => '${item.key.name}=${item.value}')
        .join(', ');
    return 'public flip video: $detections/$frames frames with bottle detections, $signed with a signed pose, $roiFrames detailed ROIs, initialization ${init.elapsedMilliseconds}ms, sampled frame processing p50 ${median.toStringAsFixed(1)}ms/p95 ${p95.toStringAsFixed(1)}ms, judgments ${classification.isEmpty ? "none" : classification}';
  } finally {
    video.removeAttribute('src');
    video.load();
    web.URL.revokeObjectURL(url);
    await model.dispose();
  }
}
