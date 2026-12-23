import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/screens/settings/licenses_screen.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/themes_tab.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opendash/theme/dash_theme.dart';
import '../../support/accepted_terms.dart';

void main() {
  late ProviderContainer c;
  Finder k(String id) => find.byKey(ValueKey(id));

  Future<void> open(WidgetTester tester, {List<Map<String, Object?>>? themes, bool themeLibrary = true}) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [if (themes != null) catalogThemesProvider.overrideWithValue(themes)],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 3));
    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 6));
    c.read(settingsScreenOpenProvider.notifier).open();
    await tester.pump();
    c.read(settingsSectionProvider.notifier).set(SettingsSection.display);
    if (themeLibrary) {
      c.read(themeLibraryOpenProvider.notifier).open();
      // The styles are in the kept theme's Customise panel.
      c.read(themeCustomiseOpenProvider.notifier).open();
    }
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> tapChip(WidgetTester tester, String label) async {
    if (c.read(themeLibraryOpenProvider)) {
      c.read(themeLibraryOpenProvider.notifier).close();
      await tester.pump(const Duration(milliseconds: 300));
    }
    final chip = find.descendant(of: k('appearance'), matching: find.text(label));
    Scrollable.ensureVisible(tester.element(chip), alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(chip);
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> tapCard(WidgetTester tester, String id) async {
    if (!c.read(themeLibraryOpenProvider)) {
      c.read(themeLibraryOpenProvider.notifier).open();
      c.read(themeCustomiseOpenProvider.notifier).open();
      await tester.pump(const Duration(milliseconds: 300));
    }
    // Mid-screen, clear of the toolbar over the top of the list.
    Scrollable.ensureVisible(tester.element(k(id)), alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(k(id));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('the theme on the dash and its Customise first, your themes next, more themes on their own tab', (tester) async {
    await open(tester);
    final card = tester.getTopLeft(k('current-theme-card')).dy;
    final customise = tester.getTopLeft(k('theme-customise')).dy;
    final list = tester.getTopLeft(k('theme-list')).dy;
    expect(card, lessThan(customise));
    expect(customise, lessThan(list));
    expect(find.text('Customise Classic'), findsOneWidget);
    expect(k('more-themes'), findsNothing);
    c.read(themesTabProvider.notifier).select(ThemesTab.get);
    await tester.pump(const Duration(milliseconds: 300));
    expect(k('more-themes'), findsOneWidget);
  });

  testWidgets('Display opens Themes, and its back arrow returns to Settings', (tester) async {
    await open(tester, themeLibrary: false);
    expect(k('theme-library-link'), findsOneWidget);
    expect(k('theme-family-classic'), findsNothing);
    await tester.tap(k('theme-library-link'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(k('theme-library-body'), findsOneWidget);
    expect(k('theme-family-classic'), findsOneWidget);
    await tester.tap(k('toolbar-back'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(c.read(settingsScreenOpenProvider), isTrue);
    expect(k('theme-library-body'), findsNothing);
    expect(k('theme-library-link'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Classic is kept; Apex is offered to try, its credit in Licences, and trying it stores nothing', (tester) async {
    await open(tester);
    expect(k('theme-family-classic'), findsOneWidget);
    expect(find.descendant(of: k('theme-family-apex'), matching: find.text('Try it')), findsOneWidget);
    expect(find.descendant(of: k('theme-family-classic'), matching: find.text('Try it')), findsNothing);
    expect(find.textContaining('hrishiuttekar'), findsNothing, reason: 'credit is noise on a card');
    expect(themeCredits().map((e) => e.$2.single), contains(startsWith('By hrishiuttekar.')));
    final before = c.read(themeProvider);
    await tapCard(tester, 'theme-family-apex');
    expect(c.read(themeTrialProvider)?.to, 'apex');
    expect(c.read(settingsScreenOpenProvider), isFalse, reason: 'the trial is shown on the dash');
    expect(c.read(themeProvider), before);
    expect(c.read(storedThemeIdProvider), 'classic');
  });

  testWidgets('with auto theme on, a day style and a night style, each its own row', (tester) async {
    await open(tester);
    expect(c.read(autoDarkModeProvider).mode, AutoThemeMode.timeBased, reason: 'the default');
    expect(k('styles-day'), findsOneWidget);
    expect(k('styles-night'), findsOneWidget);
    expect(k('styles-all'), findsNothing);
    expect(find.descendant(of: k('styles-day'), matching: k('theme-glacier light')), findsOneWidget);
    expect(find.descendant(of: k('styles-day'), matching: k('theme-dark')), findsNothing);
    expect(find.descendant(of: k('styles-night'), matching: k('theme-ember')), findsOneWidget);
    expect(find.descendant(of: k('styles-night'), matching: k('theme-light')), findsNothing);

    // Noon in the tests: a dark style picked now is shown for a moment,
    // kept for the night, and the day comes back.
    final onScreen = c.read(themeProvider);
    expect(onScreen.isLight, isTrue);
    await tapCard(tester, 'theme-ember');
    expect(c.read(themeProvider), DashTheme.ember, reason: 'seen, not only saved for later');
    expect(c.read(dayNightStylesProvider).night, DashTheme.ember);
    await tester.pump(DayNightStyles.previewFor);
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(themeProvider), onScreen);
    await tapCard(tester, 'theme-glacier light');
    expect(c.read(themeProvider), DashTheme.glacierLight);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a style of the other half of the day: a bar names it and counts down, no toast, and ends at a tap', (tester) async {
    await open(tester);
    final onScreen = c.read(themeProvider);
    expect(onScreen.isLight, isTrue, reason: 'noon in the tests');
    c.read(toastProvider.notifier).dismiss();
    await tapCard(tester, 'theme-ember');
    expect(c.read(toastProvider), isNull);
    expect(find.text('Showing Ember'), findsOneWidget);
    expect(find.text('Kept for the night · Light returns in 15 s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Kept for the night · Light returns in 12 s'), findsOneWidget);
    final end = k('style-preview-end');
    expect(tester.getSize(end).height, greaterThanOrEqualTo(80));
    await tester.tap(end);
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('style-preview-bar'), findsNothing);
    expect(c.read(themeProvider), onScreen);
    expect(c.read(dayNightStylesProvider).night, DashTheme.ember, reason: 'still kept for the night');
    expect(c.read(toastProvider), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('appearance: light and dark hold the side, auto lets the schedule decide', (tester) async {
    await open(tester);
    expect(c.read(appearanceProvider), Appearance.auto);
    await tapChip(tester, 'Dark');
    expect(c.read(appearanceProvider), Appearance.dark);
    expect(c.read(autoDarkModeProvider).enabled, isFalse);
    expect(c.read(themeProvider), c.read(dayNightStylesProvider).night);
    await tapChip(tester, 'Light');
    expect(c.read(themeProvider), c.read(dayNightStylesProvider).day);
    expect(k('auto-theme-schedule'), findsNothing);
    await tapCard(tester, 'theme-ember');
    expect(c.read(appearanceProvider), Appearance.dark, reason: 'a dark style picked by hand is a switch to dark');
    await tapChip(tester, 'Auto');
    expect(c.read(autoDarkModeProvider).enabled, isTrue);
    expect(c.read(themeProvider).isLight, isTrue, reason: 'noon in the tests');
    expect(k('auto-theme-schedule'), findsOneWidget);
    expect(c.read(autoDarkModeProvider).followSun, isTrue, reason: 'sunset to sunrise by default');
    expect(find.textContaining('Light from sunrise (6:00 AM), dark from sunset (6:00 PM)'), findsOneWidget, reason: '12-hour by default');
    c.read(use24HourProvider.notifier).set(true);
    await tester.pump();
    expect(find.textContaining('Light from sunrise (06:00), dark from sunset (18:00)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Apex kept: Apex Light by day, Apex at night, no "no day palette" note', (tester) async {
    await open(tester);
    c.read(themeTrialProvider.notifier).start('apex', source: 'test');
    c.read(themeTrialProvider.notifier).keep();
    c.read(settingsScreenOpenProvider.notifier).open();
    await tester.pump();
    c.read(settingsSectionProvider.notifier).set(SettingsSection.display);
    c.read(themeLibraryOpenProvider.notifier).open();
    // Another theme kept: its Customise starts closed.
    c.read(themeCustomiseOpenProvider.notifier).open();
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('no-day-note'), findsNothing);
    expect(k('styles-all'), findsNothing);
    expect(find.descendant(of: k('styles-day'), matching: k('theme-apex light')), findsOneWidget);
    expect(find.descendant(of: k('styles-day'), matching: k('theme-apex')), findsNothing);
    expect(find.descendant(of: k('styles-night'), matching: k('theme-apex')), findsOneWidget);
    expect(find.descendant(of: k('styles-night'), matching: k('theme-glacier light')), findsNothing);
    expect(c.read(themeProvider).name, 'Apex Light', reason: 'noon in the tests');
    expect(tester.takeException(), isNull);
  });

  testWidgets('with auto theme off, both rows still, and a tap puts the style on screen', (tester) async {
    await open(tester);
    c.read(autoDarkModeProvider.notifier).setMode(AutoThemeMode.off);
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('styles-all'), findsNothing);
    expect(k('styles-day'), findsOneWidget);
    expect(k('styles-night'), findsOneWidget);
    await tapCard(tester, 'theme-ember');
    expect(c.read(themeProvider), DashTheme.ember);
    expect(tester.takeException(), isNull);
  });

  group('the list follows the catalogue and the rider\'s channel', () {
    const apexBeta = [
      {'id': 'classic', 'name': 'Classic'},
      {'id': 'apex', 'name': 'Apex', 'channel': 'beta', 'minOpenDash': 40001},
    ];
    setUp(() async {
      SharedPreferences.setMockInitialValues({...acceptedTerms});
      await PrefsService.init();
    });
    tearDown(PrefsService.resetForTest);

    testWidgets('a beta theme is hidden from a stable rider and shown on beta', (tester) async {
      await open(tester, themes: apexBeta);
      expect(k('theme-family-classic'), findsOneWidget);
      expect(k('theme-family-apex'), findsNothing);
      c.read(otaProvider.notifier).setBeta(true);
      await tester.pump(const Duration(milliseconds: 600));
      expect(k('theme-family-apex'), findsOneWidget);
    });

    testWidgets('a withdrawn theme is not listed', (tester) async {
      await open(tester, themes: const [
        {'id': 'apex', 'name': 'Apex', 'withdrawn': true},
      ]);
      expect(k('theme-family-classic'), findsOneWidget);
      expect(k('theme-family-apex'), findsNothing);
    });

    testWidgets('leaving beta keeps the current beta theme listed, and kept', (tester) async {
      await open(tester, themes: apexBeta);
      c.read(otaProvider.notifier).setBeta(true);
      c.read(themeTrialProvider.notifier).start('apex', source: 'test');
      c.read(themeTrialProvider.notifier).keep();
      c.read(otaProvider.notifier).setBeta(false);
      c.read(settingsScreenOpenProvider.notifier).open();
      await tester.pump();
      c.read(settingsSectionProvider.notifier).set(SettingsSection.display);
      c.read(themeLibraryOpenProvider.notifier).open();
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.read(storedThemeIdProvider), 'apex');
      expect(k('theme-family-apex'), findsOneWidget);
      expect(k('theme-family-classic'), findsOneWidget);
      expect(find.descendant(of: k('theme-family-classic'), matching: find.text('Try it')), findsOneWidget, reason: 'Classic is offered: Apex is the one kept');
      expect(find.descendant(of: k('theme-family-apex'), matching: find.text('Try it')), findsNothing);
    });
  });
}
