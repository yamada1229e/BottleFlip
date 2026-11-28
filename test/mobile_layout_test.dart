import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/controller.dart';
import 'package:bottleflip/ui/app.dart';
import 'package:bottleflip/ui/bottles.dart';
import 'package:bottleflip/ui/capture.dart';
import 'package:bottleflip/ui/competition_pages.dart';
import 'package:bottleflip/ui/design.dart';
import 'package:bottleflip/ui/goals_page.dart';
import 'package:bottleflip/ui/planner.dart';
import 'package:bottleflip/ui/videos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'controller_test.dart' show MemoryStore, legacyRecord;

void main() {
  for (final width in [
    320,
    360,
    375,
    390,
    393,
    412,
    430,
    768,
    1024,
    1280,
    1920,
  ]) {
    testWidgets('Five tabs accept touches without overflow at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(
        width.toDouble(),
        width == 768 ? 390 : 740,
      );
      tester.view.padding = FakeViewPadding(top: 24, bottom: 20);
      tester.platformDispatcher.textScaleFactorTestValue =
          width == 320 || width == 412 ? 1.6 : 1;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final store = MemoryStore()
        ..data = FlipData(
          preferences: Preferences(
            language: width.isOdd ? 'ja' : 'en',
            dark: !width.isOdd,
          ),
          records: [legacyRecord()],
        );
      final controller = FlipController(store: store, data: store.data);
      addTearDown(controller.dispose);
      await tester.pumpWidget(BottleFlipApp(controller));
      await tester.pumpAndSettle();
      final nav = find.byType(NavigationDestination);
      final filterField = find.byType(PlayerFilter);
      if (filterField.evaluate().isEmpty) {
        await tester.drag(
          find.byType(CustomScrollView).first,
          const Offset(0, -90),
        );
        await tester.pumpAndSettle();
      }
      final filter = tester.getRect(filterField);
      final actions = find.byType(ActionChip);
      expect(actions, findsNWidgets(4));
      for (final chip in actions.evaluate()) {
        final bounds = tester.getRect(find.byWidget(chip.widget));
        expect(
          filter.top - bounds.bottom,
          greaterThanOrEqualTo(12),
          reason: 'User filter label clearance at width $width',
        );
      }
      expect(nav, findsNWidgets(5));
      for (var tab = 0; tab < 5; tab++) {
        await tester.tap(nav.at(tab));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<NavigationBar>(find.byType(NavigationBar))
              .selectedIndex,
          tab,
        );
        final scroller = find.byType(CustomScrollView).first;
        await tester.drag(scroller, const Offset(0, -440));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(nav.at(tab)).bottom,
          lessThanOrEqualTo(tester.view.physicalSize.height - 20),
        );
        expect(
          tester.takeException(),
          isNull,
          reason: 'width $width, tab $tab',
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'Secondary mobile pages, calendar and keyboard-safe form remain usable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final store = MemoryStore()
        ..data = FlipData(preferences: const Preferences(language: 'en'));
      final controller = FlipController(store: store, data: store.data);
      addTearDown(controller.dispose);
      for (final screen in [
        CapturePage(controller),
        VideosPage(controller),
        RankingPage(controller),
        TrainingHistoryPage(controller, versus: true),
        GoalsPage(controller),
        PlannerPage(controller),
        BottlesPage(controller),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(screen.runtimeType),
            home: screen,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
          ),
        );
        await tester.pumpAndSettle();
        if (screen is PlannerPage) {
          await tester.tap(find.byTooltip('Next month'));
          await tester.pumpAndSettle();
        }
        if (screen is BottlesPage) {
          await tester.tap(find.text('Add bottle'));
          await tester.pumpAndSettle();
          final field = find.byType(TextField).first;
          await tester.enterText(field, 'Practice bottle');
          tester.view.viewInsets = FakeViewPadding(bottom: 240);
          await tester.pumpAndSettle();
          expect(find.text('Practice bottle'), findsOneWidget);
          tester.view.resetViewInsets();
        }
        expect(
          tester.takeException(),
          isNull,
          reason: screen.runtimeType.toString(),
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
