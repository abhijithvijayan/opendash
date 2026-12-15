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
  // 0.5.0-beta.1
  'hotspot' => ['shade-hotspot'],
  'memory' => ['diag-memory'],
  'low-battery-ack' => null,
  'apex' => theme == 'apex' ? null : ['apex-hero'],
  'apps' => ['apps-sheet'],
  'passcode' => null,
  // 0.5.0-beta.2
  'low-battery-card' => null,
  'quieter' => null,
  'passcode-screen' => null,
  'dialogs' => null,
  'buttons' => null,
  // 0.5.0-beta.3
  // On stable the new ones are not listed; on Classic, Apex still is.
  'new-themes' =>
    theme == 'apex' ? null : ['theme-list-top', 'theme-family-classic'],
  'theme-cards' || 'theme-trying' || 'entrance' => null,
  // 0.5.0-beta.4: the helper's lines lead to nothing on OpenDash's own screens.
  'helper' || 'recovery' || 'updating' || 'landscape' || 'boot-key' => null,
  // 0.5.0-beta.5: these lines lead to no single destination.
  'helper-updates' ||
  'island' ||
  'diagnostics' ||
  'style-preview' ||
  'prompts' ||
  'trunk-key' => null,
  // 0.5.0-beta.6: these lines lead to no single destination.
  'companion-restart' ||
  'helper-more' ||
  'helper-update' ||
  'update-retry' => null,
  // 0.5.0-beta.7: these lines lead to no single destination.
  'lock-phone' ||
  'diagnostics-available' ||
  'side-stand-caption' ||
  'text-floor' => null,
  // 0.5.0-beta.8: these lines lead to no single destination.
  'island-controls' || 'island-more' || 'lock-progress' => null,
  // 0.6.0-beta.1: these lines lead to no single destination.
  'touch-diagnostics' ||
  'quick-controls-centered' ||
  'touch-failure-toast' ||
  'touch-event-tracing' => null,
  // 0.6.0-beta.2: these lines lead to no single destination.
  'diagnostics-island' ||
  'diagnostics-tuck' ||
  'diagnostics-latch' ||
  'diagnostics-untuck' => null,
  'island-position' ||
  'island-idle-tab' ||
  'island-ride-panel' ||
  'island-dashboard' ||
  'island-hill-hold' => null,
  // 0.6.0-beta.4
  'trip-this-ride' ||
  'temps-follow' ||
  'charging-modes' ||
  'phone-update' => null,
  // The trip page is off the battery page: the readout is in the strip.
  'battery-aside' =>
    theme == 'apex'
        ? ['apex-battery-aside']
        : theme == 'classic'
        ? ['battery-aside']
        : null,
  'warned-apps' => ['apps-sheet'],
  'lock-stable' => ['quick-shade'],
  'appearance' => ['appearance'],
  'storage' => ['diag-storage'],
  'theme-guide' => ['theme-guide-title'],
  'stable-themes' => ['theme-family-cockpit'],
  'helper-setup' => ['helper-status'],
  // 0.6.0-beta.5
  'island-pulls' ||
  'per-rider' ||
  'tyre-alerts' ||
  'motor-sound' ||
  'notices' => null,
  'diy-rename' => ['custom-ride-card'],
  'apps-sheet' => ['apps-sheet'],
  // 0.6.0-beta.6
  'settings-regrouped' ||
  'island-hold' ||
  'true-range-basis' ||
  'chime-level' ||
  'hazard-confirm' ||
  'shortcut-lock' => null,
  'dash-tour' => ['theme-guide-title'],
  // 0.6.0-beta.7
  'status-messages' ||
  'lock-in-park' ||
  'chime-real' ||
  'handlebar-lock' ||
  'download-why' ||
  'new-rider' => null,
  'apps-everywhere' => ['apps-sheet'],
  // 0.6.0-beta.8
  'island-shift-park' ||
  'shortcut-lock-default' ||
  'charging-look' ||
  'charging-ways-in' ||
  'ring-light' ||
  'restart-my-scooter' => null,
  // 0.6.0-beta.9: none has a Show me.
  'update-card' ||
  'update-wifi-nudge' ||
  'charging-tenth' ||
  'backup-controls' ||
  'chime-slider' ||
  'wifi-page' ||
  'apps-over-android' => null,
  'store-needs-you' => ['apps-sheet'],
  // 0.6.0-beta.10: none has a Show me.
  'themes-from-phone' ||
  'bt-dot' ||
  'true-range-rider' ||
  'keys-on-the-move' ||
  'slider-steps' ||
  'settings-crash' => null,
  // 0.6.0-beta.11: none has a Show me.
  'theme-updates' ||
  'theme-update-try' ||
  'theme-back-to-built-in' ||
  'cockpit-pack' ||
  'cockpit-charge-light' => null,
  // 0.6.0-beta.12: none has a Show me.
  'apps-front-window' ||
  'theme-handoff-restart' ||
  'auto-theme-restored' ||
  'theme-recovery' => null,
  // 0.6.0-beta.13: none has a Show me.
  'themes-carry-over' ||
  'theme-choices' ||
  'remove-gallery-theme' ||
  'classic-fallback' => null,
  // 0.6.0-beta.14: none has a Show me.
  'classic-offline' => null,
  // 0.6.0-beta.15: none has a Show me.
  'dim-beam-telltale' ||
  'charging-decimal-style' ||
  'theme-handoff-result' => null,
  // 0.6.0-beta.16
  'themes-library' =>
    theme == 'apex' ? null : ['theme-library-body', 'theme-family-classic'],
  'theme-preview-artwork' || 'theme-preview-return' => null,
  // 0.6.0-beta.19: none has a Show me.
  'live-pin-connection' ||
  'theme-ratings' ||
  'photo-first-wallpaper' ||
  'wallpaper-riding' ||
  'wallpaper-glass' ||
  'wallpaper-restore' => null,
  // 0.6.0-beta.20: none has a Show me.
  'wallpaper-pack-preview' || 'wallpaper-core-controls' => null,
  // 0.6.0-beta.21: neither wallpaper note has a Show me.
  'wallpaper-auto-choice' || 'wallpaper-local-glass' => null,
  // 0.6.0-beta.22: none has a Show me.
  'picture-sets' ||
  'photo-labels' ||
  'tenths-everywhere' ||
  'apps-themes-info' ||
  'shortcut-display' ||
  'pin-hold-clear' ||
  'apps-over-settings' => null,
  // 0.6.0-beta.23: none has a Show me.
  'settings-search' ||
  'diag-overview' ||
  'diag-cells' ||
  'diag-switch-test' ||
  'diag-faults' ||
  'diag-system' => null,
  // 0.6.0-beta.24: none has a Show me.
  'battery-figures' ||
  'battery-temps-rides' ||
  'pack-plain' ||
  'system-memory-storage' ||
  'overview-heat' ||
  'live-lights' => null,
  // 0.6.0-beta.25: no Show me.
  'update-newest' => null,
  // 0.6.0-beta.28: no Show me.
  'smart-park-mode' => null,
  'smart-park-reverse' => null,
  'smart-park-cruise' => null,
  // 0.6.0-beta.29: no Show me.
  'smart-park-label' => null,
  'firmware-block' => null,
  'cell-firewall' => null,
  'ota-shield-retired' => null,
  // 0.6.0-beta.27: no Show me.
  'helper-shown-on' => null,
  'helper-turn-on' => null,
  // 0.6.0-beta.26: no Show me.
  'memory-low' => null,
  'firefox-focus' => null,
  'two-part-messages' => null,
  'close-all' => null,
  'helper-repair' => null,
  'unlock-minute' => null,
  'locking-now' => null,
  // 0.6.0, for beta riders.
  'v060-quick' => ['quick-shade'],
  'v060-themes' => ['theme-library-body', 'theme-family-classic'],
  'v060-apps' => ['apps-sheet'],
  'v060-lock' => ['shortcut-key-choice'],
  'v060-photo' || 'v060-charging-photo' || 'v060-tenths' => null,
  // 0.6.0-beta.18 and .17: neither line has a Show me.
  'companion-theme-inbox' ||
  'classic-system-removal' ||
  'waze-ride-allowlist' => null,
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
  const versions = [
    '0.4.0',
    '0.5.0-beta.1',
    '0.5.0-beta.2',
    '0.5.0-beta.3',
    '0.5.0-beta.4',
    '0.5.0-beta.5',
    '0.5.0-beta.6',
    '0.5.0-beta.7',
    '0.5.0-beta.8',
    '0.5.0',
    '0.6.0-beta.1',
    '0.6.0-beta.2',
    '0.6.0-beta.3',
    '0.6.0-beta.4',
    '0.6.0-beta.5',
    '0.6.0-beta.6',
    '0.6.0-beta.7',
    '0.6.0-beta.8',
    '0.6.0-beta.9',
    '0.6.0-beta.10',
    '0.6.0-beta.11',
    '0.6.0-beta.12',
    '0.6.0-beta.13',
    '0.6.0-beta.14',
    '0.6.0-beta.15',
    '0.6.0-beta.16',
    '0.6.0-beta.17',
    '0.6.0-beta.18',
    '0.6.0-beta.19',
    '0.6.0-beta.20',
    '0.6.0-beta.21',
    '0.6.0-beta.22',
    '0.6.0-beta.23',
    '0.6.0-beta.24',
    '0.6.0-beta.25',
    '0.6.0-beta.26',
    '0.6.0-beta.27',
    '0.6.0-beta.28',
    '0.6.0-beta.29',
    '0.6.0',
  ];

  String previousNotesVersion(String version) => switch (version) {
    '0.5.0' => '0.4.0',
    // Beta riders see their preceding release, including after the guide began.
    '0.6.0-beta.9' => '0.6.0-beta.8',
    '0.6.0-beta.10' => '0.6.0-beta.9',
    '0.6.0-beta.11' => '0.6.0-beta.10',
    '0.6.0-beta.12' => '0.6.0-beta.11',
    '0.6.0-beta.13' => '0.6.0-beta.12',
    '0.6.0-beta.14' => '0.6.0-beta.13',
    '0.6.0-beta.15' => '0.6.0-beta.14',
    '0.6.0-beta.16' => '0.6.0-beta.15',
    '0.6.0-beta.17' => '0.6.0-beta.16',
    '0.6.0-beta.18' => '0.6.0-beta.17',
    '0.6.0-beta.19' => '0.6.0-beta.18',
    '0.6.0-beta.20' => '0.6.0-beta.19',
    '0.6.0-beta.21' => '0.6.0-beta.20',
    '0.6.0-beta.22' => '0.6.0-beta.21',
    '0.6.0-beta.23' => '0.6.0-beta.22',
    '0.6.0-beta.24' => '0.6.0-beta.23',
    '0.6.0-beta.25' => '0.6.0-beta.24',
    '0.6.0-beta.26' => '0.6.0-beta.25',
    '0.6.0-beta.27' => '0.6.0-beta.26',
    '0.6.0-beta.28' => '0.6.0-beta.27',
    '0.6.0-beta.29' => '0.6.0-beta.28',
    '0.6.0' => '0.6.0-beta.29',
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
              // From 0.6.0-beta.9 a rider who saw no 0.6 notes gets the guide
              // (its own tests): here a beta rider coming from the beta before.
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
