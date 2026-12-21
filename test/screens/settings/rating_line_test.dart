import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/screens/settings/sections/theme_rating.dart';
import 'package:opendash/state/theme_ratings.dart';

class _Ratings extends ThemeRatingsNotifier {
  _Ratings(this.summaries);
  final Map<String, ThemeRatingSummary> summaries;

  @override
  ThemeRatingsState build() => ThemeRatingsState(summaries: summaries);
}

void main() {
  Future<void> pump(WidgetTester tester, Map<String, ThemeRatingSummary> summaries) => tester.pumpWidget(
    ProviderScope(
      key: ValueKey(summaries.length),
      overrides: [themeRatingsProvider.overrideWith(() => _Ratings(summaries))],
      child: const Directionality(
        textDirection: TextDirection.ltr,
        child: Align(alignment: Alignment.topLeft, child: RatingLine('dusk', key: ValueKey('line'))),
      ),
    ),
  );

  // The owner, 2026-12-21: cards with a rating and cards without stood at
  // different heights along a row.
  testWidgets('once any theme is rated, a card without a rating keeps the line; before, none has it', (tester) async {
    await pump(tester, const {});
    expect(tester.getSize(find.byKey(const ValueKey('line'))).height, 0);
    await pump(tester, const {'apex': ThemeRatingSummary(4.5, 3)});
    expect(find.byKey(const ValueKey('rating-none-dusk')), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('line'))).height, greaterThanOrEqualTo(20));
  });
}
