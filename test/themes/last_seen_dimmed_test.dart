import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/last_known.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/support.dart';

// Motion drew a stale SoC and range at full strength and live ones dimmed
// (fixed 2026-12-05): on every theme the last values seen are drawn in ash.
void main() {
  setUpAll(loadDashFonts);

  for (final theme in themeRegistry) {
    testWidgets('${theme.id}: the last SoC and range seen are drawn in ash', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chosenSkinProvider.overrideWithValue(theme),
            lastKnownProvider.overrideWith(_Seen.new),
          ],
          child: const OpenDashApp(),
        ),
      );
      final c = ProviderScope.containerOf(
        tester.element(find.byType(OpenDashApp)),
      );
      await tester.pump(const Duration(seconds: 3));
      final n = c.read(vehicleProvider.notifier)..setLocked(false);
      await tester.pump(const Duration(seconds: 6));
      n.state = n.state.copyWith(hhmisStale: true);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 700));

      final ash = c.read(uiThemeProvider).ash;
      final found = <String, List<Color?>>{'66': [], '81': []};
      void collectReadouts() {
        for (final e
            in find
                .byWidgetPredicate((w) => w is Text || w is RichText)
                .evaluate()) {
          final w = e.widget;
          final InlineSpan span = switch (w) {
            Text(:final textSpan?) => textSpan,
            Text(:final data, :final style) => TextSpan(
              text: data,
              style: style,
            ),
            RichText(:final text) => text,
            _ => const TextSpan(),
          };
          span.visitChildren((s) {
            if (s is TextSpan) {
              final t = s.text
                  ?.replaceAll(RegExp(r'[~%]'), '')
                  .replaceFirst(RegExp(r' (km|mi)$'), '')
                  .trim();
              if (found.containsKey(t)) found[t]!.add(s.style?.color);
            }
            return true;
          });
        }
      }

      collectReadouts();
      final batteryToggle = find.byKey(const ValueKey('wild-battery'));
      if (batteryToggle.evaluate().isNotEmpty) {
        await tester.tap(batteryToggle);
        await tester.pump(const Duration(milliseconds: 700));
        collectReadouts();
      }
      for (final MapEntry(:key, :value) in found.entries) {
        expect(value, isNotEmpty, reason: '$key is drawn');
        expect(value.toSet(), {ash}, reason: '$key is drawn in ash');
      }
    });
  }
}

class _Seen extends LastKnownNotifier {
  @override
  LastKnown build() => const LastKnown(soc: 66, rangeKm: 81, odometer: 12408);
}
