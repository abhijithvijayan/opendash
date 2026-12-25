import 'dart:convert';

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
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/helper_status.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_offer.dart';
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/state/whats_new.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart' show loadDashFonts;
import '../helpers/stock.dart';
import '../support/accepted_terms.dart';

/// What each line of the newest notes shows, by key, on [theme] with True
/// Range on or off; null where the line must have no Show me. A line with
/// no entry here fails the audit: a new line says where it goes, or that it
/// goes nowhere.
List<String>? target(
  String id, {
  required String theme,
  required bool trueRange,
}) => switch (id) {
  // On Apex the rider is looking at it already.
  'themes' => theme == 'apex' ? null : ['apex-hero'],
  'trip' =>
    theme == 'apex'
        ? ['apex-today-ride', 'apex-today-regen']
        : ['trip-this-ride', 'trip-regen'],
  // Its figures are in Diagnostics only while it is on.
  'true-range' => trueRange ? ['diag-true-range'] : null,
  'my-mode' => ['custom-ride-card'],
  'quick-controls' => ['quick-shade'],
  // The Wi-Fi rows' top (the name, on the head unit, is right above).
  'connectivity' => ['wifi-panel'],
  'fixes' => null,
  // 0.5.0
  'theme-guide' => ['theme-guide-title'],
  'helper-setup' => ['helper-status'],
  'hotspot' => ['shade-hotspot'],
  'appearance' => ['appearance'],
  'memory' => ['diag-memory'],
  'storage' => ['diag-storage'],
  // 0.5.0 has a themes line under the same id as 0.6.0's: 0.5.0's lands on
  // Your themes, 0.6.0's (the gallery) on Get themes. Both on Themes.
  'v060-themes' => ['theme-library-body'],
  // 0.6.0
  'v060-apps' => ['apps-sheet'],
  'v060-firmware' => ['fw-block-line'],
  'v060-safety' => null,
  'v060-settings' => ['settings-search'],
  'v060-diagnostics' => ['diag-overview'],
  'v060-lock' => ['shortcut-key-choice'],
  // 0.6.3
  'v063-themes' => ['current-theme-card', 'current-theme-customise'],
  'v063-new' => null,
  'v063-rate' => null,
  'v063-ask' => null,
  'v063-asks' => null,
  'v063-makers' => null,
  // 0.6.4
  'v064-projection' => null,
  'v064-turns' => null,
  'v064-get-more' => null,
  'v064-navigation' => null,
  'v064-replaced' => null,
  'v064-island' => null,
  'v064-storage' => ['cut-writes-line'],
  _ => throw StateError('no Show me audit entry for "$id"'),
};

Future<ProviderContainer> boot(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (whatsNewVersion == '0.5.0')
          catalogThemesProvider.overrideWithValue([
            for (final theme in themeRegistry)
              {'id': theme.id, 'name': theme.name},
          ]),
      ],
      child: const OpenDashApp(),
    ),
  );
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  c.read(vehicleProvider.notifier)
    ..setLocked(false)
    ..setVehicleState(VehicleState.parked);
  await tester.pump(const Duration(seconds: 6));
  return c;
}

void main() {
  // The real typeface: Apex's pages are laid out for it.
  setUpAll(loadDashFonts);
  setUp(() {
    whatsNewVersion = '0.4.0';
    AnalyticsLogger.instance.resetForTest();
  });
  tearDown(() {
    whatsNewVersion = appVersion;
    PrefsService.resetForTest();
  });

  // Each version's own notes, as a rider updating to it sees them.
  const versions = ['0.4.0', '0.5.0', '0.6.0', '0.6.3', '0.6.4'];

  String previousNotesVersion(String version) => switch (version) {
    '0.5.0' => '0.4.0',
    // A rider from 0.5 gets the guide (its own tests): a beta rider here.
    '0.6.0' => '0.6.0-beta.29',
    // A rider on 0.6: 0.6.3's own notes. From 0.4 or 0.5 it is the guide.
    '0.6.3' => '0.6.2',
    '0.6.4' => '0.6.3',
    _ => '0',
  };

  test('every line of every audited version is in the audit, and the newest notes are audited', () {
    expect(
      versions,
      contains(
        releaseNotes.keys.reduce((a, b) => compareVersions(a, b) >= 0 ? a : b),
      ),
    );
    for (final n in [for (final v in versions) ...releaseNotes[v]!.items]) {
      for (final theme in ['classic', 'apex']) {
        for (final tr in [true, false]) {
          expect(
            () => target(n.id, theme: theme, trueRange: tr),
            returnsNormally,
            reason: n.id,
          );
        }
      }
    }
  });

  for (final (version, theme) in [
    for (final v in versions)
      for (final t in ['classic', 'apex']) (v, t),
  ]) {
    for (final trueRange in [true, false]) {
      for (final stock in ['gen1-moveos5-5.0.2', 'gen1-moveos4-4.6.14']) {
        testWidgets(
          '$version on $theme, True Range ${trueRange ? 'on' : 'off'}, $stock: a Show me lands on what its line says, or there is none',
          (tester) async {
            whatsNewVersion = version;
            SharedPreferences.setMockInitialValues({
              ...acceptedTerms,
              PrefsKeys.whatsNewSeen: previousNotesVersion(version),
              PrefsKeys.usagePingCounted: true,
              // A 0.4.0 rider could already have tried Classic and Apex.
              PrefsKeys.themeSeen: version == '0.5.0'
                  ? 'classic,apex'
                  : themeRegistry.map((t) => t.id).join(','),
              PrefsKeys.themeChoice: jsonEncode(
                ThemeChoice.defaultsFor(themeById(theme)).toJson(),
              ),
            });
            await PrefsService.init();
            WhatsNew.decideSeen();
            ThemeOffer.decideSeen();
            final c = await boot(tester);
            if (version == '0.5.0') {
              c.read(helperStatusProvider.notifier).report({
                'bundled': 10,
                'installed': -1,
              });
            }
            final v = c.read(vehicleProvider.notifier);
            v.software.value = stockIdentity(stock);
            v.setCustomRideSetUp(true);
            c
                .read(ridingSettingsProvider.notifier)
                .setFeature(RidingFeature.predictedRange, trueRange);
            await tester.pump(const Duration(seconds: 1));
            final notes = c.read(whatsNewPendingProvider)!;
            final lines = c.read(whatsNewLinesProvider(notes));
            expect(lines.length, inInclusiveRange(1, 7));

            for (final (i, n) in lines.indexed) {
              c.read(whatsNewListProvider.notifier).open(via: 'about');
              await tester.pump(const Duration(milliseconds: 600));
              expect(
                find.byKey(const ValueKey('whats-new-list')),
                findsOneWidget,
                reason: n.id,
              );
              final show = find.byKey(ValueKey('whats-new-show-$i'));
              final want = target(n.id, theme: theme, trueRange: trueRange);
              if (want == null) {
                expect(
                  show,
                  findsNothing,
                  reason: '${n.id}: nothing on $theme to show',
                );
                continue;
              }
              expect(
                show,
                findsOneWidget,
                reason: '${n.id}: a Show me on $theme',
              );
              await tester.ensureVisible(show);
              await tester.pump();
              await tester.tap(show);
              await tester.pump(const Duration(milliseconds: 600));
              await tester.pump(const Duration(milliseconds: 600));
              for (final k in want) {
                expect(
                  // A row of chips is touched on a chip, not in the gap at
                  // its centre.
                  find.byKey(ValueKey(k)).hitTestable(at: k == 'shortcut-key-choice' ? Alignment.centerLeft : Alignment.center),
                  findsOneWidget,
                  reason: '${n.id} on $theme: $k in view',
                );
              }

              // Back to the dash for the next line.
              c.read(otaScreenOpenProvider.notifier).close();
              if (c.read(themeGuideProvider) != null) {
                await tester.tap(
                  find.byKey(const ValueKey('theme-guide-done')),
                );
              }
              c.read(settingsScreenOpenProvider.notifier).close();
              c.read(diagnosticsOpenProvider.notifier).close();
              c.read(controlPanelOpenProvider.notifier).close();
              c.read(appLauncherOpenProvider.notifier).close();
              if (c.read(themeTrialProvider) != null) {
                c.read(themeTrialProvider.notifier).revert('go_back');
              }
              await tester.pump(const Duration(milliseconds: 600));
            }
          },
        );
      }
    }
  }
}
