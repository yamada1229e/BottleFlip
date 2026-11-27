import 'capture_ports.dart';

const preferredCameraQuality = CameraQuality(1080, 60);

/// Try the advertised combinations against the track; capabilities alone
/// cannot prove that resolution and frame rate work together.
Future<void> preferFullHd({
  required MediaSettings? Function() actual,
  required double? Function() maxFrameRate,
  required Future<void> Function(CameraQuality) apply,
}) async {
  bool matches(CameraQuality choice) {
    final current = actual();
    return current?.width == choice.width &&
        current?.height == choice.height &&
        ((current?.fps ?? 0) - choice.fps).abs() < .15;
  }

  for (final choice in [
    preferredCameraQuality,
    const CameraQuality(1080, 30),
  ]) {
    if (matches(choice)) return;
    final limit = maxFrameRate();
    if (limit != null && choice.fps > limit + .15) continue;
    try {
      await apply(choice);
      if (matches(choice)) return;
    } catch (_) {
      // Exact unsupported settings leave the last working browser track in use.
    }
  }
}
