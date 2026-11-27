import 'package:bottleflip/domain/analytics.dart';
import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/domain/video_scenes.dart';
import 'package:bottleflip/services/capture_ports.dart';
import 'package:bottleflip/services/judgment.dart';
import 'package:bottleflip/services/motion.dart';
import 'package:bottleflip/services/vision.dart';
import 'package:flutter_test/flutter_test.dart';

SourceReading reading(
  MeasurementSource source,
  String id,
  Outcome outcome, {
  int begin = 100,
  int end = 1200,
  double confidence = .9,
  int stable = 650,
}) => SourceReading(
  id: id,
  source: source,
  startMs: begin,
  endMs: end,
  outcome: outcome,
  confidence: confidence,
  stableMs: stable,
);

void main() {
  test(
    'hybrid joins one flip, preserves evidence and rejects duplicate readings',
    () {
      final fusion = MeasurementFusion(
        CaptureMode.hybrid,
        MeasurementRules.defaults,
      );
      final camera = reading(MeasurementSource.camera, 'cam', Outcome.cap);
      final sensor = reading(
        MeasurementSource.ble,
        'ble',
        Outcome.cap,
        begin: 175,
      );
      expect(fusion.add(camera, 1250), isEmpty);
      final fused = fusion.add(sensor, 1300).single;
      expect(fused.outcome, Outcome.cap);
      expect(fused.evidence.readings, [camera, sensor]);
      expect(fusion.add(camera, 1300), isEmpty);
      expect(
        fusion.add(
          reading(MeasurementSource.ble, 'ble-repeat', Outcome.cap),
          1300,
        ),
        isEmpty,
      );
    },
  );

  test(
    'conflicting, delayed and unreliable captures cannot count as successful',
    () {
      final fusion = MeasurementFusion(
        CaptureMode.hybrid,
        MeasurementRules.defaults,
      );
      fusion.add(reading(MeasurementSource.camera, 'a', Outcome.upright), 1300);
      final mismatch = fusion
          .add(reading(MeasurementSource.ble, 'b', Outcome.cap), 1400)
          .single;
      expect(mismatch.outcome, Outcome.review);
      expect(mismatch.evidence.reason, ReviewReason.disagreement);
      fusion.add(
        reading(
          MeasurementSource.camera,
          'c',
          Outcome.cap,
          begin: 2300,
          end: 3400,
        ),
        3500,
      );
      final missing = fusion.expire(5900).single;
      expect(missing.evidence.reason, ReviewReason.missingSource);
      expect(
        fusion.add(
          reading(
            MeasurementSource.ble,
            'late',
            Outcome.cap,
            begin: 2300,
            end: 3400,
          ),
          5950,
        ),
        isEmpty,
      );
      final single = MeasurementFusion(
        CaptureMode.camera,
        MeasurementRules.defaults,
      );
      expect(
        single
            .add(
              reading(
                MeasurementSource.camera,
                'unstable',
                Outcome.cap,
                stable: 200,
              ),
              1300,
            )
            .single
            .outcome,
        Outcome.review,
      );
      final stats = FlipStats()
        ..add(mismatch.outcome)
        ..add(Outcome.upright)
        ..add(Outcome.cap);
      expect(stats.attempts, 2);
      expect(stats.caps, 1);
    },
  );

  test('sensor normalizes clocks, filters repeats and requires stable measurements', () {
    final timeline = SensorTimeline();
    expect(timeline.normalize(10000, 12), 12);
    expect(timeline.normalize(10005, 23), 17);
    expect(timeline.normalize(10005, 24), isNull);
    expect(timeline.normalize(80000, 25), isNull);
    final baseline = List.generate(
      30,
      (i) => MotionSample(i, 0, 0, 1, gx: 3, gy: 4, gz: 5),
    );
    expect(MotionCalibration.from(baseline).apply(baseline.first).gx, 0);
    expect(
      () => MotionCalibration.from(baseline.take(3)),
      throwsA(isA<CaptureException>()),
    );
    SourceReading? simulate({required bool gyro, bool turned = true}) {
      final detector = MotionFlipDetector(MeasurementRules.defaults);
      SourceReading? last;
      for (var i = 0; i < 60; i++) {
        final now = i * 25;
        final az = now == 0
            ? 2.1
            : now < 450
            ? .2
            : now == 450
            ? (turned ? -3.0 : 3.0)
            : (turned ? -1.0 : 1.0);
        final spin = turned && now > 0 && now < 450 ? 450.0 : 0.0;
        last =
            detector.add(
              MotionSample(
                now,
                0,
                0,
                az,
                gx: gyro ? spin : null,
                gy: gyro ? 0 : null,
                gz: gyro ? 0 : null,
              ),
              now,
            ) ??
            last;
      }
      return last;
    }

    expect(simulate(gyro: true)?.outcome, Outcome.cap);
    expect(simulate(gyro: false)?.outcome, Outcome.review);
    expect(simulate(gyro: true, turned: false)?.outcome, Outcome.excluded);
  });

  test(
    'vision tracks orientation and surfaces a lost target without a pass',
    () {
      final tracker = VisionTracker(MeasurementRules.defaults);
      TrackedBottle sample(double angle, bool flying) => TrackedBottle(
        x: .2,
        y: .2,
        width: .2,
        height: .4,
        confidence: .9,
        neckDirectionY: angle,
        inFlight: flying,
      );
      tracker.select(sample(-1, false));
      tracker.update([sample(-1, true)], 100);
      tracker.update([sample(1, true)], 250);
      tracker.update([sample(1, false)], 400);
      expect(tracker.update([sample(1, false)], 960)?.outcome, Outcome.cap);
      tracker.update([sample(1, true)], 1000);
      expect(tracker.update([], 1500)?.outcome, Outcome.review);
    },
  );

  test(
    'tuning needs enough fresh corrections and does not mutate prior settings',
    () {
      final bottle = BottleProfile(id: 'bottle', name: 'Water', autoTune: true);
      final at = DateTime.utc(2026);
      final records = List.generate(
        12,
        (i) => FlipRecord(
          id: 'id$i',
          at: at,
          sessionId: 's',
          playerId: null,
          mode: CaptureMode.camera,
          original: Outcome.cap,
          bottleId: bottle.id,
          evidence: MeasurementEvidence(
            rules: bottle.rules,
            readings: [reading(MeasurementSource.camera, 'r$i', Outcome.cap)],
          ),
          corrections: [Correction(Outcome.miss, at.add(Duration(seconds: i)))],
        ),
      );
      expect(RuleTuner.update(bottle, records.take(11), at), same(bottle));
      final updated = RuleTuner.update(
        bottle,
        records,
        at.add(const Duration(minutes: 1)),
      );
      expect(
        updated.rules.minConfidence,
        closeTo(bottle.rules.minConfidence + .015, .0001),
      );
      expect(updated.changes.single.samples, 12);
      expect(
        records.first.evidence!.rules.minConfidence,
        bottle.rules.minConfidence,
      );
      expect(
        RuleTuner.update(updated, records, at.add(const Duration(minutes: 2))),
        same(updated),
      );
    },
  );

  test(
    'success scenes include both outcomes and stay inside the recording',
    () {
      final created = DateTime.utc(2026);
      FlipRecord flip(Outcome outcome, int offset) => FlipRecord(
        id: 'flip',
        at: created.add(Duration(milliseconds: offset)),
        sessionId: 'session',
        playerId: null,
        mode: CaptureMode.camera,
        original: outcome,
        evidence: MeasurementEvidence(
          rules: MeasurementRules.defaults,
          readings: [reading(MeasurementSource.camera, 'c', outcome)],
        ),
      );
      expect(
        videoScenes(
          [
            flip(Outcome.cap, 2200),
            flip(Outcome.miss, 800),
            flip(Outcome.upright, 100),
            flip(Outcome.upright, -1),
            flip(Outcome.cap, 2600),
          ],
          created,
          2500,
        ),
        [
          (startMs: 0, endMs: 1600, outcome: Outcome.upright),
          (startMs: 1850, endMs: 2500, outcome: Outcome.cap),
        ],
      );
    },
  );

  test(
    'stream backup preserves new evidence, bottle metadata and old JSON',
    () async {
      const ean = '4901234567894';
      expect(validBarcode(ean), isTrue);
      expect(validBarcode(ean.replaceRange(12, 13, '5')), isFalse);
      final bottle = BottleProfile(id: 'bottle', name: 'Water', barcode: ean);
      final record = FlipRecord(
        id: 'flip',
        at: DateTime.utc(2026),
        sessionId: 'session',
        playerId: null,
        mode: CaptureMode.hybrid,
        original: Outcome.review,
        bottleId: bottle.id,
        bottleName: bottle.name,
        waterMl: 150,
        evidence: MeasurementEvidence(
          rules: bottle.rules,
          reason: ReviewReason.missingSource,
          readings: [reading(MeasurementSource.camera, 'c', Outcome.cap)],
        ),
      );
      final data = FlipData(bottles: [bottle], records: [record]);
      expect(data.archiveVersion, 2);
      final imported = await BackupStream.read(BackupStream.write(data));
      expect(imported.encode(), data.encode());
      final old = await BackupStream.read(BackupStream.write(FlipData()));
      expect(old.archiveVersion, 1);
    },
  );
}
