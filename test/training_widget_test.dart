import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/controller.dart';
import 'package:bottleflip/ui/app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'controller_test.dart' show MemoryStore;

void main() {
  testWidgets(
    'home cards can be reordered with labeled buttons on a narrow viewport',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = MemoryStore()
        ..data = FlipData(
          preferences: const Preferences(language: 'en', dark: false),
        );
      final app = FlipController(store: store, data: store.data);
      addTearDown(app.dispose);
      await tester.pumpWidget(BottleFlipApp(app));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, 'Customize home'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move down').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(app.data.journal.layouts.single.order.take(2), [
        HomeCard.attempts,
        HomeCard.rings,
      ]);
      expect(
        app.data.journal.layouts.single.hidden,
        contains(HomeCard.attempts),
      );

      await tester.tap(find.widgetWithText(ActionChip, 'Calendar'));
      await tester.pumpAndSettle();
      expect(find.text('Practice calendar'), findsOneWidget);
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
