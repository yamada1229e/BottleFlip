import 'dart:math' as math;

import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/controller.dart';
import 'package:bottleflip/services/sensor.dart';
import 'package:bottleflip/ui/app.dart';
import 'package:bottleflip/ui/graphics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'controller_test.dart' show MemoryStore;

class _CapJudgment implements JudgmentEngine {
  @override
  Outcome judge(SensorTrace trace) => Outcome.cap;

  @override
  String get version => 'test-cap';
}

void main() {
  testWidgets(
    'automatic capture lands cap down and lets the user correct the judgment',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = MemoryStore();
      final controller = FlipController(
        store: store,
        data: FlipData(preferences: const Preferences(language: 'en')),
        sensor: DemoSensor(random: math.Random(3)),
        engine: _CapJudgment(),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(BottleFlipApp(controller));
      await tester.pumpAndSettle();

      expect(find.text('Today’s flips'), findsOneWidget);
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      expect(find.text('Manual'), findsNothing);
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      BottleIllustration scene() => tester
          .widgetList<BottleIllustration>(find.byType(BottleIllustration))
          .singleWhere((art) => art.showSurface);
      expect(scene().angle, 0);
      await tester.tap(find.text('Generate demo flip'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(find.text('Scoring…'), findsOneWidget);
      expect(scene().lift, greaterThan(0));
      expect(find.byTooltip('Review judgment'), findsNothing);
      await tester.pumpAndSettle();
      final original = store.data.records.single;
      expect(original.original, Outcome.cap);
      expect(scene().angle, math.pi);
      expect(scene().lift, 0);

      await tester.tap(find.byTooltip('Review judgment'));
      await tester.pumpAndSettle();
      expect(find.text('Was this judgment correct?'), findsOneWidget);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      await tester.tap(find.widgetWithText(RadioListTile<Outcome>, 'Miss'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save judgment'));
      await tester.pumpAndSettle();
      expect(store.data.records.single.original, Outcome.cap);
      expect(store.data.records.single.outcome, Outcome.miss);
      expect(scene().angle, math.pi / 2);

      await tester.tap(find.text('End session'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, 'History'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Miss'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Correct result'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cap landing').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(controller.data.records.single.outcome, Outcome.cap);

      await tester.tap(find.widgetWithText(NavigationDestination, 'Badges'));
      await tester.pumpAndSettle();
      expect(find.text('2 of 20 badges unlocked'), findsOneWidget);
      await tester.tap(find.byTooltip('日本語に切り替え'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 20 個のバッジを解除'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
