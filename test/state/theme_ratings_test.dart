import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/theme_ratings.dart';

void main() {
  test('accepts only complete rating summaries in the five-star range', () {
    expect(
      ThemeRatingSummary.parse({'average': 4.25, 'count': 12})?.average,
      4.25,
    );
    expect(ThemeRatingSummary.parse({'average': 4, 'count': 12})?.count, 12);
    expect(ThemeRatingSummary.parse(null), isNull);
    expect(ThemeRatingSummary.parse({'average': 4.2}), isNull);
    expect(ThemeRatingSummary.parse({'average': 0, 'count': 12}), isNull);
    expect(ThemeRatingSummary.parse({'average': 5.1, 'count': 12}), isNull);
    expect(
      ThemeRatingSummary.parse({'average': double.nan, 'count': 12}),
      isNull,
    );
    expect(ThemeRatingSummary.parse({'average': 4.2, 'count': 0}), isNull);
  });

  test(
    'ratings are restricted to built-in themes supported by the service',
    () {
      expect(
        ratedThemeIds,
        containsAll([
          'classic',
          'apex',
          'pulse',
          'ember',
          'cockpit',
          'blades',
          'ribbon',
          'terrain',
        ]),
      );
      expect(ratedThemeIds, isNot(contains('photo-first')));
    },
  );
}
