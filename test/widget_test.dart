import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/controller.dart';
import 'package:bottleflip/ui/app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'controller_test.dart' show MemoryStore, legacyRecord;

void main() {
  testWidgets(
    'shows live modes rather than demo controls and localizes the app',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = MemoryStore()
        ..data = FlipData(preferences: const Preferences(language: 'en'));
      final controller = FlipController(store: store, data: store.data);
      addTearDown(controller.dispose);
      await tester.pumpWidget(BottleFlipApp(controller));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Measurement & recording'));
      await tester.pumpAndSettle();
      expect(find.text('AI camera'), findsOneWidget);
      expect(find.text('BLE sensor'), findsOneWidget);
      expect(find.text('Hybrid measurement'), findsOneWidget);
      expect(find.text('Generate demo flip'), findsNothing);
      expect(find.text('Unavailable on this platform'), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('日本語に切り替え'));
      await tester.pumpAndSettle();
      expect(find.text('計測と録画'), findsOneWidget);
      await controller.setPreferences((p) => p.copyWith(dark: false));
      await tester.pumpAndSettle();
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.light);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('keeps old records and editable outcomes in history', (
    tester,
  ) async {
    final store = MemoryStore()
      ..data = FlipData(
        preferences: const Preferences(language: 'en'),
        records: [legacyRecord()],
      );
    final controller = FlipController(store: store, data: store.data);
    addTearDown(controller.dispose);
    await tester.pumpWidget(BottleFlipApp(controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Miss').last);
    await tester.pumpAndSettle();
    expect(find.text('Flip details'), findsOneWidget);
    expect(find.text('Original: Miss'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Review judgment'));
    await tester.pumpAndSettle();
    expect(find.text('Was this judgment correct?'), findsOneWidget);
    final sharing = tester.widget<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(sharing.value, isFalse);
    await tester.tap(
      find.widgetWithText(RadioListTile<Outcome>, 'Cap landing'),
    );
    await tester.tap(find.text('Save judgment'));
    await tester.pumpAndSettle();
    expect(controller.record('old')!.outcome, Outcome.cap);
    expect(controller.record('old')!.original, Outcome.miss);
  });
}
