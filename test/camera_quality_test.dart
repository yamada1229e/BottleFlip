import 'package:bottleflip/services/camera_quality.dart';
import 'package:bottleflip/services/capture_ports.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('requests 1080p60 first and keeps an actual 1080p capture', () async {
    MediaSettings settings = (width: 1280, height: 720, fps: 30);
    final checked = <CameraQuality>[];
    await preferFullHd(
      actual: () => settings,
      maxFrameRate: () => 60,
      apply: (option) async {
        checked.add(option);
        settings = (
          width: option.width,
          height: option.height,
          fps: option.fps.toDouble(),
        );
      },
    );
    expect(checked, [const CameraQuality(1080, 60)]);
    expect(settings, (width: 1920, height: 1080, fps: 60.0));
  });

  test('uses FHD 30 when FHD 60 cannot be applied and reports real fallback dimensions', () async {
    MediaSettings settings = (width: 1280, height: 720, fps: 24);
    final checked = <CameraQuality>[];
    await preferFullHd(
      actual: () => settings,
      maxFrameRate: () => 30,
      apply: (option) async {
        checked.add(option);
        settings = (
          width: option.width,
          height: option.height,
          fps: option.fps.toDouble(),
        );
      },
    );
    expect(checked, [const CameraQuality(1080, 30)]);
    expect(settings, (width: 1920, height: 1080, fps: 30.0));

    settings = (width: 1280, height: 720, fps: 24);
    await preferFullHd(
      actual: () => settings,
      maxFrameRate: () => 60,
      apply: (_) async =>
          throw const CaptureException(CaptureIssue.constraints),
    );
    expect(settings, (width: 1280, height: 720, fps: 24.0));
  });
}
