import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/theme_ratings.dart';

// Owner, 2026-12-22: More themes in the order riders like them, the rest by
// name.
void main() {
  const names = {'apex': 'Apex', 'blades': 'Blades', 'chrono': 'Chrono', 'dune': 'dune', 'ember': 'Ember'};
  List<String> order(Map<String, ThemeRatingSummary> s, {Set<String> fresh = const {}}) =>
      byPopularity(['ember', 'dune', 'chrono', 'blades', 'apex'], s, fresh, (id) => names[id]!);

  test('with no rating anywhere, by name', () {
    expect(order(const {}), ['apex', 'blades', 'chrono', 'dune', 'ember']);
  });

  test('rated themes first, best first; the unrated after them by name', () {
    expect(
      order(const {'chrono': ThemeRatingSummary(4.6, 50), 'ember': ThemeRatingSummary(3.9, 40), 'apex': ThemeRatingSummary(0, 0)}),
      ['chrono', 'ember', 'apex', 'blades', 'dune'],
    );
  });

  test('one five-star vote does not stand above fifty at 4.6, nor three at 4.7', () {
    expect(order(const {'chrono': ThemeRatingSummary(4.6, 50), 'blades': ThemeRatingSummary(5, 1)}).take(2), ['chrono', 'blades']);
    // The owner's case, 2026-12-22, in a gallery rated about 4.5.
    expect(
      order(const {'blades': ThemeRatingSummary(5, 1), 'dune': ThemeRatingSummary(4.7, 3), 'chrono': ThemeRatingSummary(4.5, 20)}).take(3),
      ['chrono', 'dune', 'blades'],
    );
    // Enough votes at five do.
    expect(order(const {'chrono': ThemeRatingSummary(4.6, 50), 'blades': ThemeRatingSummary(5, 40)}).first, 'blades');
  });

  test('a better average wins at equal votes, and more votes win at an equal average', () {
    expect(order(const {'dune': ThemeRatingSummary(4.2, 10), 'ember': ThemeRatingSummary(4.6, 10)}).take(2), ['ember', 'dune']);
    expect(order(const {'dune': ThemeRatingSummary(4.6, 30), 'ember': ThemeRatingSummary(4.6, 5)}).take(2), ['dune', 'ember']);
  });

  test('a theme new to the gallery comes first for its week, rated or not', () {
    expect(order(const {'chrono': ThemeRatingSummary(4.6, 50)}, fresh: {'dune'}), ['dune', 'chrono', 'apex', 'blades', 'ember']);
  });

  test('equal scores fall back to the name, whatever its case', () {
    expect(order(const {'dune': ThemeRatingSummary(4, 10), 'ember': ThemeRatingSummary(4, 10)}).take(2), ['dune', 'ember']);
  });
}
