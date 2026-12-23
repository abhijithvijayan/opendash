import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/prompt_turn.dart';
import 'package:opendash/state/theme_rate_ask.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/support.dart';

class _Ask extends ThemeRateAsk {
  final sent = <int>[];
  @override
  ThemeRateAskData build() => const ThemeRateAskData();
  @override
  Future<void> rate(String id, int stars) async => sent.add(stars);
}

/// A stray tap on a star is no vote: a star picks, Rate sends (owner,
/// 2026-12-23).
void main() {
  setUpAll(loadDashFonts);

  testWidgets('a star only picks; Rate sends the pick, and a later pick replaces it', (tester) async {
    final d = await Dash.boot(tester, profiles.first, theme: themeRegistry.first, overrides: [
      themeRateAskShownProvider.overrideWithValue('classic'),
      promptTurnProvider.overrideWithValue(DashPrompt.themeRating),
      themeRateAskProvider.overrideWith(_Ask.new),
    ]);
    await d.settle();
    final ask = d.container.read(themeRateAskProvider.notifier) as _Ask;
    Finder k(String id) => find.byKey(ValueKey(id));
    expect(k('theme-rate-send'), findsNothing);
    await tester.tap(k('theme-rate-star-1'));
    await d.settle();
    expect(ask.sent, isEmpty, reason: 'a tap on a star is no vote');
    expect(find.text('1 of 5. Tap Rate to send it.'), findsOneWidget);
    await tester.tap(k('theme-rate-star-4'));
    await d.settle();
    await tester.tap(k('theme-rate-send'));
    await d.settle();
    expect(ask.sent, [4]);
  });
}
