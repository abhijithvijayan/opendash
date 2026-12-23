import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/release_notes.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/scooter_capabilities.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/themes_tab.dart';
import 'package:opendash/state/theme_offer.dart';
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/state/whats_new.dart';
import 'package:opendash/theme/tokens.dart' show DashSpace;
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

/// Several themes at once read as a choice, not a queue: one card, one
/// What's new line, a picker that shows which belong together, and a way
/// back to it from each trial.
void main() {
  final contributed = [
    for (final t in themeRegistry)
      if (t.id != 'classic' && t.id != 'apex') t.id,
  ];

  Future<ProviderContainer> boot(
    WidgetTester tester, {
    String seen = 'classic,apex',
  }) async {
    SharedPreferences.setMockInitialValues({
      ...acceptedTerms,
      PrefsKeys.usagePingCounted: true,
      PrefsKeys.whatsNewSeen: appVersion,
      PrefsKeys.updateBeta: true,
      PrefsKeys.themeSeen: seen,
    });
    await PrefsService.init();
    WhatsNew.decideSeen();
    ThemeOffer.decideSeen();
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Exercise the picker with a family of beta themes.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogThemesProvider.overrideWithValue([
            {'id': 'classic', 'name': 'Classic'},
            {'id': 'apex', 'name': 'Apex'},
            for (final id in contributed)
              {'id': id, 'name': id, 'channel': 'beta', 'minOpenDash': 40001},
          ]),
        ],
        child: const OpenDashApp(),
      ),
    );
    final c = ProviderScope.containerOf(
      tester.element(find.byType(OpenDashApp)),
    );
    await tester.pump(const Duration(seconds: 3));
    c.read(vehicleProvider.notifier)
      ..setLocked(false)
      ..setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 6));
    expect(c.read(betaChannelProvider), isTrue);
    return c;
  }

  Finder k(String key) => find.byKey(ValueKey(key));
  List<String> seen() =>
      PrefsService.getString(PrefsKeys.themeSeen, '').split(',');

  setUp(AnalyticsLogger.instance.resetForTest);
  tearDown(PrefsService.resetForTest);

  testWidgets(
    'several new themes are one card; See them answers all and opens the theme list',
    (tester) async {
      final c = await boot(tester);
      expect(c.read(themeOfferBatchProvider), contributed);
      expect(k('theme-offer-title'), findsOneWidget);
      expect(
        k('theme-offer-try'),
        findsNothing,
        reason: 'no single theme to try from here',
      );
      await tester.tap(k('theme-offer-see'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(seen(), containsAll(contributed));
      expect(c.read(settingsScreenOpenProvider), isTrue);
      expect(c.read(settingsSectionProvider), SettingsSection.display);
      expect(k('theme-list'), findsOneWidget);
      expect(k('theme-offer-card'), findsNothing);
      expect(
        AnalyticsLogger.instance
            .recent('theme', 'offered')
            .where((e) => (e['data'] as Map)['answer'] == 'see_all'),
        hasLength(contributed.length),
      );
    },
  );

  testWidgets('Not now answers every one of them, once', (tester) async {
    final c = await boot(tester);
    await tester.tap(k('theme-offer-not-now'));
    await tester.pump();
    expect(seen(), containsAll(contributed));
    expect(c.read(themeOfferProvider), isNull);
    expect(c.read(themeDotProvider), isTrue);
  });

  testWidgets('one new theme keeps its own card with Try it', (tester) async {
    final c = await boot(
      tester,
      seen: ['classic', 'apex', ...contributed.skip(1)].join(','),
    );
    expect(c.read(themeOfferBatchProvider), [contributed.first]);
    expect(k('theme-offer-try'), findsOneWidget);
  });

  testWidgets(
    'the picker shows each family under its name, its themes together, beta marked',
    (tester) async {
      final c = await boot(
        tester,
        seen: themeRegistry.map((t) => t.id).join(','),
      );
      openThemeListForTest(c);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(k('theme-group-motion'), findsOneWidget);
      final groupY = tester.getTopLeft(k('theme-group-motion')).dy;
      for (final t in themeRegistry) {
        final y = tester.getTopLeft(k('theme-family-${t.id}')).dy;
        expect(
          y > groupY,
          t.family?.id == 'motion',
          reason: '${t.id}: under the Motion heading only if it is one',
        );
      }
      expect(
        find.descendant(
          of: k('theme-family-cockpit'),
          matching: find.text('BETA'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: k('theme-family-classic'),
          matching: find.text('BETA'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Go back on a trial from the picker returns to the theme list; from elsewhere, to the dash',
    (tester) async {
      final c = await boot(
        tester,
        seen: themeRegistry.map((t) => t.id).join(','),
      );
      openThemeListForTest(c);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.ensureVisible(k('theme-family-pulse'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(k('theme-family-pulse'));
      await tester.pump();
      expect(c.read(themeTrialProvider)?.to, 'pulse');
      expect(
        c.read(settingsScreenOpenProvider),
        isFalse,
        reason: 'the trial is on the dash',
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(k('theme-trial-back'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.read(themeTrialProvider), isNull);
      expect(c.read(settingsScreenOpenProvider), isTrue);
      expect(k('theme-list'), findsOneWidget);

      c.read(settingsScreenOpenProvider.notifier).close();
      await tester.pump(const Duration(milliseconds: 600));
      c.read(themeTrialProvider.notifier).start('ember', source: 'card');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(k('theme-trial-back'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.read(settingsScreenOpenProvider), isFalse);
    },
  );

  testWidgets(
    'skipping a gallery preview or letting a picker preview expire returns to Themes',
    (tester) async {
      final c = await boot(
        tester,
        seen: themeRegistry.map((t) => t.id).join(','),
      );
      openThemeListForTest(c);
      await tester.pump(const Duration(milliseconds: 600));
      // Opened from elsewhere (the Apps tile, an offer), the page starts at its tabs, whole.
      expect(tester.getRect(k('themes-tab-yours')).top, greaterThanOrEqualTo(DashSpace.overlayTop));

      expect(
        c.read(themeTrialProvider.notifier).start('pulse', source: 'gallery'),
        isTrue,
      );
      c.read(settingsScreenOpenProvider.notifier).close();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Back to themes'), findsOneWidget);
      await tester.tap(k('theme-trial-back'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.read(themeTrialProvider), isNull);
      expect(c.read(themeLibraryOpenProvider), isTrue);
      // A gallery preview goes back to the gallery: Get themes.
      expect(c.read(themesTabProvider), ThemesTab.get);

      c.read(themeTrialProvider.notifier).start('ember', source: 'picker');
      c.read(settingsScreenOpenProvider.notifier).close();
      await tester.pump(const Duration(seconds: ThemeTrialNotifier.length));
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.read(themeTrialProvider), isNull);
      expect(c.read(themeLibraryOpenProvider), isTrue);
      expect(k('theme-list'), findsOneWidget);
    },
  );

  test('What\'s new: several on offer are one line to the themes; one keeps its Try line', () {
    const notes = ReleaseNotes('x', []);
    const scooter = ScooterCapabilities();
    final many = linesFor(notes, contributed, scooter);
    expect([for (final l in many) l.id], ['themes-new']);
    expect(many.single.showMe, ShowMe.themes);
    expect(many.single.text.length, lessThanOrEqualTo(90));
    final one = linesFor(notes, [contributed.first], scooter);
    expect(one.single.showMe, ShowMe.tryTheme);
  });
}

/// As the offer's See them does, without a card in the way.
void openThemeListForTest(ProviderContainer c) {
  c.read(settingsScreenOpenProvider.notifier).open();
  c.read(settingsSectionProvider.notifier).set(SettingsSection.display);
  c.read(themeListFocusProvider.notifier).request();
  c.read(themeLibraryOpenProvider.notifier).open();
}
