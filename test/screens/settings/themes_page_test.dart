import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/settings/sections/theme_rating.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/gallery_state.dart' show galleryFocusProvider, openThemeListAtGallery;
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_ratings.dart';
import 'package:opendash/state/themes_tab.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/accepted_terms.dart';

class _Ratings extends ThemeRatingsNotifier {
  final sent = <(String, int)>[];
  @override
  ThemeRatingsState build() => const ThemeRatingsState(rated: {'classic'}, summaries: {'classic': ThemeRatingSummary(4.5, 12)});
  @override
  Future<String?> rate(String themeId, int stars) async {
    sent.add((themeId, stars));
    state = state.copyWith(votes: {...state.votes, themeId: stars});
    return null;
  }
}

/// The Themes page (owner, 2026-12-23): two tabs, the theme on the dash
/// with its rating and one Customise first, your themes on the same screen.
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
    RatingGate.on = () => true;
  });
  tearDown(() {
    PrefsService.resetForTest();
    RatingGate.on = () => themeRatingsEnabled;
  });

  Future<ProviderContainer> openPage(WidgetTester tester, {int badge = 0}) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(overrides: [
      themeRatingsProvider.overrideWith(_Ratings.new),
      galleryBadgeProvider.overrideWithValue(badge),
    ], child: const OpenDashApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 3));
    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 6));
    c.read(vehicleProvider.notifier).setWifi(false);
    c.read(settingsScreenOpenProvider.notifier).open();
    await tester.pump();
    c.read(settingsSectionProvider.notifier).set(SettingsSection.display);
    c.read(themeLibraryOpenProvider.notifier).open();
    // The page slides in: frames, not one long pump.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return c;
  }

  Finder k(String id) => find.byKey(ValueKey(id));

  testWidgets('on arrival: the theme on the dash, its rating, Customise closed and your themes, with no scrolling', (tester) async {
    await openPage(tester);
    for (final id in ['themes-tab-yours', 'themes-tab-get', 'current-theme-card', 'theme-rating', 'current-theme-customise', 'theme-family-classic']) {
      expect(k(id), findsOneWidget, reason: id);
      expect(tester.getRect(k(id)).top, lessThan(768), reason: '$id on the first screen');
    }
    expect(k('theme-customise'), findsNothing);
    expect(k('themes-tab-badge'), findsNothing, reason: 'nothing new, no badge');
  });

  testWidgets('Customise opens the panel under the card, and closes it again', (tester) async {
    await openPage(tester);
    await tester.tap(k('current-theme-customise'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(k('theme-customise'), findsOneWidget);
    expect(tester.getRect(k('theme-customise')).top, greaterThanOrEqualTo(tester.getRect(k('current-theme-card')).bottom));
    await tester.tap(k('current-theme-customise'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(k('theme-customise'), findsNothing);
  });

  testWidgets('a star on the card picks; Rate sends it', (tester) async {
    final c = await openPage(tester);
    final ratings = c.read(themeRatingsProvider.notifier) as _Ratings;
    await tester.tap(k('rate-star-2'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(ratings.sent, isEmpty, reason: 'a stray tap is no vote');
    expect(find.text('2 of 5. Tap Rate to send it.'), findsOneWidget);
    await tester.tap(k('current-theme-rate'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(ratings.sent, [('classic', 2)]);
  });

  testWidgets('Get themes: the badge, then the gallery, then theme makers last', (tester) async {
    await openPage(tester, badge: 3);
    expect(find.text('3 new'), findsOneWidget);
    await tester.tap(k('themes-tab-get'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('current-theme-card'), findsNothing);
    expect(k('more-themes'), findsOneWidget);
    expect(tester.getRect(k('theme-makers')).top, greaterThan(tester.getRect(k('more-themes')).top));
  });

  testWidgets('a gallery entry in a fresh app opens Get themes', (tester) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 3));
    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 6));
    c.read(_run.notifier).run(openThemeListAtGallery);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull);
    expect(k('more-themes'), findsOneWidget);
    expect(k('current-theme-card'), findsNothing);
    expect(c.read(galleryFocusProvider), isFalse);
  });
}

class _Run extends Notifier<int> {
  @override
  int build() => 0;
  void run(void Function(Ref) f) => f(ref);
}

final _run = NotifierProvider<_Run, int>(_Run.new);
