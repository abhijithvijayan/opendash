import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';

import 'conformance/support.dart';

// 2026-12-07: Display → Custom accents ran its names together ("NORMAL
// SPORT HYPER CHARGING"). Each name under its own circle, clear of the next,
// with the real typeface.
void main() {
  setUpAll(loadDashFonts);

  testWidgets('each accent\'s name sits under its own circle, clear of the next', (tester) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 3));
    c.read(vehicleProvider.notifier)
      ..setLocked(false)
      ..setCustomRideSetUp(true);
    await tester.pump(const Duration(seconds: 6));
    c.read(settingsScreenOpenProvider.notifier).open();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final link = find.byKey(const ValueKey('theme-library-link'));
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pump(const Duration(milliseconds: 500));
    // The accents are under the kept theme's Customise, once the page has
    // slid in.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.byKey(const ValueKey('current-theme-customise')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.ensureVisible(find.byKey(const ValueKey('accent-PARKED')));
    await tester.pump(const Duration(milliseconds: 500));

    final rects = <String, Rect>{};
    for (final mode in DashTheme.accentModes) {
      final tile = find.byKey(ValueKey('accent-$mode'));
      if (tile.evaluate().isEmpty) continue;
      final text = find.descendant(of: tile, matching: find.byType(Text));
      final box = tester.getRect(tile), words = tester.getRect(text);
      expect(box.width, greaterThanOrEqualTo(DashTouch.min), reason: mode);
      expect(box.height, greaterThanOrEqualTo(DashTouch.min), reason: mode);
      expect(words.left, greaterThanOrEqualTo(box.left), reason: mode);
      expect(words.right, lessThanOrEqualTo(box.right), reason: mode);
      expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse, reason: mode);
      expect(tester.widget<Text>(text).style!.fontSize, greaterThanOrEqualTo(DashType.floor), reason: mode);
      rects[mode] = words;
    }
    expect(rects.keys, containsAll(['ECO', 'NORMAL', 'SPORT', 'HYPER', 'DIY', 'CHARGING', 'PARKED']));
    final all = rects.entries.toList();
    for (var i = 0; i < all.length; i++) {
      for (var j = i + 1; j < all.length; j++) {
        final a = all[i].value, b = all[j].value;
        if (a.bottom <= b.top || b.bottom <= a.top) continue;
        final gap = a.left < b.left ? b.left - a.right : a.left - b.right;
        expect(gap, greaterThanOrEqualTo(24), reason: '${all[i].key} and ${all[j].key}');
      }
    }
  });
}
