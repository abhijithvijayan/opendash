import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/widgets/panel/widget_panel.dart';

import 'support.dart';

/// Every theme's swiped pages go round: a swipe on past the last page
/// lands on the first, and one back from the first on the last, as Classic's
/// panel always did. Apex's stopped at both ends (2026-12-01) and nothing
/// here asked.
void main() {
  setUpAll(loadDashFonts);
  setUp(AnalyticsLogger.instance.resetForTest);

  for (final theme in themeRegistry) {
    final panel = theme.tour?.panel;
    if (panel == null) continue;
    final classic = panel.id == ClassicParts.widgetPagesId;
    final last = panel.names.length - 1;
    String dot(int i) => classic ? 'dot-$i' : '${panel.id}-dot-$i';
    Finder area() => classic ? find.byType(WidgetPanel) : find.byKey(ValueKey(panel.id));
    final target = classic ? 'widget-panel' : panel.id;

    Future<void> boot(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(overrides: [chosenSkinProvider.overrideWithValue(theme)], child: const OpenDashApp()));
      final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
      await tester.pump(const Duration(seconds: 3));
      c.read(vehicleProvider.notifier).setLocked(false);
      await tester.pump(const Duration(seconds: 6));
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<int?> swipe(WidgetTester tester, double dx) async {
      final box = tester.getRect(area());
      await tester.timedDragFrom(box.center, Offset(dx * box.width, 0), const Duration(milliseconds: 300));
      await settle(tester);
      final swipes = [
        for (final e in AnalyticsLogger.instance.recent('ui', 'swipe'))
          if ((e['data']! as Map)['target'] == target) e['data']! as Map,
      ];
      return swipes.isEmpty ? null : swipes.last['to'] as int?;
    }

    testWidgets('${theme.id}: past the last page is the first, back from the first is the last', (tester) async {
      await boot(tester);
      final lastDot = find.byKey(ValueKey(dot(last)));
      if (lastDot.evaluate().isEmpty) {
        expect(await swipe(tester, 0.5), last, reason: 'back from the first page');
      } else {
        await tester.tap(lastDot);
        await settle(tester);
      }
      expect(await swipe(tester, -0.5), 0, reason: 'forward from the last page');
      expect(await swipe(tester, 0.5), last, reason: 'back from the first page');
    });
  }
}
