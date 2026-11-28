import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'capture_ports.dart';

bool get supportsClips {
  final video = web.HTMLVideoElement();
  return video.hasProperty('captureStream'.toJS).toDart &&
      globalContext.hasProperty('MediaRecorder'.toJS).toDart;
}

/// Re-encodes the selected media interval by recording local playback. The
/// captured audio comes from the original file; no new permissions are used.
Future<web.Blob> renderClip(
  web.Blob original,
  VideoEntry entry,
  int startMs,
  int endMs,
) async {
  if (!supportsClips) throw const CaptureException(CaptureIssue.unavailable);
  if (startMs < 0 ||
      endMs > entry.durationMs ||
      endMs - startMs < 250 ||
      endMs - startMs > 15000) {
    throw const CaptureException(CaptureIssue.constraints);
  }
  final originalType = entry.mime.split(';').first;
  final type = [
    originalType,
    'video/webm',
    'video/mp4',
  ].where((type) => web.MediaRecorder.isTypeSupported(type)).firstOrNull;
  if (type == null) throw const CaptureException(CaptureIssue.unavailable);
  final url = web.URL.createObjectURL(original);
  final video = web.HTMLVideoElement()
    ..preload = 'auto'
    ..muted = true
    ..setAttribute('playsinline', '');
  final ready = Completer<void>();
  final seeked = Completer<void>();
  final result = Completer<web.Blob?>();
  web.MediaStream? source;
  web.MediaRecorder? recorder;
  Timer? guard;
  final chunks = <web.Blob>[];
  var bytes = 0;
  var failed = false;

  void stop() {
    final active = recorder;
    if (active != null && active.state != 'inactive') active.stop();
  }

  try {
    video.onloadeddata = ((web.Event _) {
      if (!ready.isCompleted) ready.complete();
    }).toJS;
    video.onerror = ((web.Event _) {
      const error = CaptureException(CaptureIssue.invalidData);
      if (!ready.isCompleted) {
        ready.completeError(error);
      } else {
        failed = true;
        stop();
      }
    }).toJS;
    video.src = url;
    await ready.future.timeout(const Duration(seconds: 8));
    final begin = startMs / 1000, end = endMs / 1000;
    if (startMs > 0) {
      video.onseeked = ((web.Event _) {
        if (!seeked.isCompleted) seeked.complete();
      }).toJS;
      video.currentTime = begin;
      if (video.seeking) {
        await seeked.future.timeout(const Duration(seconds: 8));
      }
      if ((video.currentTime - begin).abs() > .25) {
        throw const CaptureException(CaptureIssue.constraints);
      }
    }
    source = video.captureStream();
    if (source.getVideoTracks().toDart.isEmpty ||
        entry.hasAudio == true && source.getAudioTracks().toDart.isEmpty) {
      throw const CaptureException(CaptureIssue.unavailable);
    }
    final active = web.MediaRecorder(
      source,
      web.MediaRecorderOptions(mimeType: type),
    );
    recorder = active;
    active.ondataavailable = ((web.BlobEvent event) {
      if (event.data.size == 0 || failed) return;
      bytes += event.data.size;
      if (bytes > 32 * 1024 * 1024) {
        failed = true;
        stop();
      } else {
        chunks.add(event.data);
      }
    }).toJS;
    active.onerror = ((web.Event _) {
      failed = true;
      stop();
    }).toJS;
    active.onstop = ((web.Event _) {
      if (result.isCompleted) return;
      try {
        result.complete(
          failed || chunks.isEmpty
              ? null
              : web.Blob(
                  <JSAny>[...chunks].toJS,
                  web.BlobPropertyBag(type: active.mimeType),
                ),
        );
      } catch (_) {
        result.complete(null);
      }
    }).toJS;
    video.onended = ((web.Event _) => stop()).toJS;
    video.ontimeupdate = ((web.Event _) {
      if (video.currentTime >= end) {
        video.pause();
        stop();
      }
    }).toJS;
    guard = Timer(Duration(milliseconds: endMs - startMs + 5500), () {
      failed = video.currentTime < end - .25;
      stop();
    });
    active.start(500);
    await video.play().toDart.timeout(const Duration(seconds: 5));
    final blob = await result.future.timeout(
      Duration(milliseconds: endMs - startMs + 8000),
    );
    if (blob == null || blob.size == 0) {
      throw const CaptureException(CaptureIssue.invalidData);
    }
    return blob;
  } on TimeoutException {
    throw const CaptureException(CaptureIssue.invalidData);
  } finally {
    guard?.cancel();
    stop();
    recorder?.ondataavailable = null;
    recorder?.onerror = null;
    recorder?.onstop = null;
    chunks.clear();
    video.pause();
    video.onloadeddata = null;
    video.onerror = null;
    video.onseeked = null;
    video.onended = null;
    video.ontimeupdate = null;
    video.removeAttribute('src');
    video.load();
    for (final track
        in source?.getTracks().toDart ?? const <web.MediaStreamTrack>[]) {
      track.stop();
    }
    web.URL.revokeObjectURL(url);
  }
}
