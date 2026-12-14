import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/helper_status.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/outside_apps.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/remove_apps.dart';

import '../../conformance/support.dart' show loadDashFonts;

const _key = 'abababababababababababababababababababababababababababababababab';

/// Apps on a scooter that has an app the catalogue warns about, and one it
/// does not list.
void main() {
  // The real typeface: the test font's square glyphs make the group chips
  // wider than the sheet once System and Not trusted are both there.
  setUpAll(loadDashFonts);

  late ProviderContainer container;
  late MockPlatformService platform;
  Finder k(String id) => find.byKey(ValueKey(id));
  var platformExtra = const <InstalledApp>[];

  final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
  final json = jsonEncode({
    ...doc,
    'flagged': [
      {
        'id': 's1mods',
        'name': 'S1 Mods',
        'reason': 'Switches the scooter to service mode.',
        'leavesChanged': 'Removing it does not undo service mode.',
        'signers': [_key],
      },
    ],
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openApps(WidgetTester tester) async {
    platform = MockPlatformService()
      ..addLaunchable(const InstalledApp(package: 'com.mod.hmi', label: 'Mod Home', signers: [_key]))
      ..addLaunchable(const InstalledApp(package: 'org.notes', label: 'Notes'));
    for (final a in platformExtra) {
      platform.addLaunchable(a);
    }
    platformExtra = const [];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServiceProvider.overrideWithValue(platform),
        catalogPublicKeyProvider.overrideWithValue(''),
        bundledCatalogProvider.overrideWithValue(json),
      ],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    container.read(vehicleProvider.notifier).setLocked(false);
    await settle(tester);
    container.read(appLauncherOpenProvider.notifier).open();
    await settle(tester);
    // Apps opens on the rider's group; the warned apps are one tap away.
    await tester.tap(k('apps-group-notTrusted'));
    await settle(tester);
  }

  testWidgets('Not trusted: the reason and Remove; marked wherever it shows', (tester) async {
    await openApps(tester);
    expect(tester.widget<Text>(k('flagged-count')).data,
        'One app OpenDash hasn\'t checked. Some change scooter settings or run while you ride.');
    expect(k('flagged-review'), findsOneWidget);
    expect(k('flagged-app-com.mod.hmi'), findsOneWidget);
    expect(find.text('Switches the scooter to service mode.'), findsOneWidget);
    expect(find.textContaining('S1 Mods'), findsNothing, reason: 'the flagged list names no mod to riders');

    await tester.tap(k('apps-group-all'));
    await settle(tester);
    expect(k('apps-tile-warn-com.mod.hmi'), findsOneWidget);
    await tester.tap(k('apps-group-notTrusted'));
    await settle(tester);

    await tester.tap(k('flagged-remove-com.mod.hmi'));
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(platform.uninstallRequests, ['com.mod.hmi']);
    expect(k('flagged-app-com.mod.hmi'), findsNothing);
    expect(k('apps-group-notTrusted'), findsNothing, reason: 'nothing left to warn about');
    expect(k('apps-tile-com.mod.hmi'), findsNothing);
  });

  testWidgets('the review: nothing ticked, Select all, then Android\'s dialog for each with k of N', (tester) async {
    platformExtra = const [InstalledApp(package: 'com.mod.two', label: 'Mod Two', signers: [_key])];
    await openApps(tester);
    platform.uninstallTakes = const Duration(milliseconds: 1500);
    await tester.tap(k('flagged-review'));
    await settle(tester);
    expect(k('remove-review'), findsOneWidget);
    expect(find.text('Remove selected (0)'), findsOneWidget);
    expect(container.read(removeAppsProvider).selected, isEmpty);
    expect(k('remove-leaves-com.mod.hmi'), findsOneWidget, reason: 'says what removing it does not undo');
    expect(find.text('Removing it does not undo service mode.'), findsNWidgets(2));
    await tester.tap(k('remove-selected'));
    await settle(tester);
    expect(platform.uninstallRequests, isEmpty, reason: 'disabled at 0');

    await tester.tap(k('remove-check-com.mod.two'));
    await settle(tester);
    expect(find.text('Remove selected (1)'), findsOneWidget);
    await tester.tap(k('remove-select-all'));
    await settle(tester);
    expect(find.text('Remove selected (2)'), findsOneWidget);
    await tester.tap(k('remove-selected'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Removing 1 of 2'), findsOneWidget);
    expect(k('remove-stop'), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await settle(tester);
    expect(platform.uninstallRequests, ['com.mod.hmi', 'com.mod.two']);
    expect(find.textContaining('Removed 2.'), findsOneWidget);
    expect(k('remove-empty'), findsOneWidget);
  });

  testWidgets('Keep in the review: the app stays marked, and the header stops counting it', (tester) async {
    await openApps(tester);
    await tester.tap(k('flagged-review'));
    await settle(tester);
    await tester.tap(k('remove-keep-com.mod.hmi'));
    await settle(tester);
    expect(k('remove-kept-com.mod.hmi'), findsOneWidget);
    expect(k('remove-keep-com.mod.hmi'), findsNothing);
    await tester.tap(k('remove-back'));
    await settle(tester);
    expect(tester.widget<Text>(k('flagged-count')).data, 'You chose to keep the one app OpenDash hasn\'t checked.');
    expect(k('flagged-kept-com.mod.hmi'), findsOneWidget);
    await tester.tap(k('apps-group-all'));
    await settle(tester);
    expect(k('apps-tile-warn-com.mod.hmi'), findsOneWidget, reason: 'still marked');
  });

  testWidgets('a long press offers Remove on an app the rider installed, and never on OpenDash\'s own', (tester) async {
    await openApps(tester);
    await tester.tap(k('apps-group-all'));
    await settle(tester);
    expect(find.text('Hold an app: App info or Remove'), findsOneWidget, reason: 'the page has an app that can go');
    expect(tester.renderObject<RenderParagraph>(find.text('Hold an app: App info or Remove')).didExceedMaxLines, isFalse, reason: 'whole, not cut');
    await tester.longPress(k('apps-tile-org.notes'));
    await settle(tester);
    expect(find.text('Remove Notes?'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(platform.uninstallRequests, ['org.notes']);
    expect(k('apps-tile-org.notes'), findsNothing);

    await tester.longPress(k('apps-tile-${CatalogApp.stockDashboardId}'));
    await settle(tester);
    expect(find.textContaining(' stays'), findsOneWidget);
    expect(find.text('Remove'), findsNothing);
    await tester.tap(find.text('Got it'));
    await settle(tester);
    expect(platform.uninstallRequests, ['org.notes']);
  });

  testWidgets('a long press also offers App info: Android\'s page for the app, from the dashboard', (tester) async {
    await openApps(tester);
    await tester.tap(k('apps-group-all'));
    await settle(tester);
    await tester.longPress(k('apps-tile-org.notes'));
    await settle(tester);
    expect(find.text('App info'), findsOneWidget);
    await tester.tap(find.text('App info'));
    await settle(tester);
    expect(find.text('Remove Notes?'), findsNothing);
    expect(platform.uninstallRequests, isEmpty);
    expect(container.read(passcodeGateProvider).open, isTrue, reason: 'behind the passcode, as Android Settings');
    expect(platform.openedAppInfo, isEmpty);
    for (final d in [1, 2, 3, 4, 5, 6]) {
      container.read(passcodeGateProvider.notifier).enterDigit(d);
    }
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(platform.openedAppInfo, ['org.notes']);
  });

  testWidgets('Themes is a tile: no long press, and a tap opens the themes in Settings when stopped', (tester) async {
    await openApps(tester);
    await tester.tap(k('apps-group-all'));
    await settle(tester);
    expect(k('apps-tile-themes-icon'), findsOneWidget);
    await tester.longPress(k('apps-tile-themes'));
    await settle(tester);
    expect(k('app-remove-dialog'), findsNothing);
    await tester.tap(k('apps-tile-themes'));
    await settle(tester);
    expect(container.read(settingsScreenOpenProvider), isTrue);
    expect(container.read(settingsSectionProvider), SettingsSection.display);
    expect(container.read(themeLibraryOpenProvider), isTrue);
    expect(container.read(appLauncherOpenProvider), isFalse);
  });

  testWidgets('the hold hint shows only on a page with an app that can be removed', (tester) async {
    await openApps(tester);
    await tester.tap(k('apps-group-all'));
    await settle(tester);
    expect(k('apps-remove-hint'), findsOneWidget);
    final stock = container.read(catalogProvider).firstWhere((a) => a.id == CatalogApp.stockDashboardId);
    await tester.enterText(k('apps-sheet-search-field'), stock.name);
    await settle(tester);
    expect(k('apps-tile-${CatalogApp.stockDashboardId}'), findsOneWidget);
    expect(k('apps-tile-org.notes'), findsNothing);
    expect(k('apps-remove-hint'), findsNothing, reason: 'nothing on this page can be removed');
  });

  testWidgets('other apps are tiles like any other, and open from there', (tester) async {
    await openApps(tester);
    await tester.tap(k('apps-group-all'));
    await settle(tester);
    expect(k('apps-tile-org.notes'), findsOneWidget);
    expect(k('apps-tile-warn-org.notes'), findsNothing);
    await tester.tap(k('apps-tile-org.notes'));
    await settle(tester);
    expect(container.read(mockAppProvider)?.package, 'org.notes');
  });

  testWidgets('Open anyway: the passcode, then a full-screen warning that counts down', (tester) async {
    await openApps(tester);
    await tester.tap(k('flagged-open-com.mod.hmi'));
    await settle(tester);
    expect(container.read(passcodeGateProvider).open, isTrue);
    for (final d in [1, 2, 3, 4, 5, 6]) {
      container.read(passcodeGateProvider.notifier).enterDigit(d);
    }
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(k('flagged-open-screen'), findsOneWidget);
    expect(find.text('Mod Home can harm your scooter'), findsOneWidget);
    expect(find.textContaining('S1 Mods'), findsNothing);
    expect(find.textContaining('Open anyway in'), findsOneWidget);
    await tester.tap(k('flagged-open-anyway'));
    await settle(tester);
    expect(container.read(mockAppProvider), isNull);
    for (var i = 0; i < WarnedOpenNotifier.hold; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await settle(tester);
    expect(find.descendant(of: k('flagged-open-anyway'), matching: find.text('Open anyway')), findsOneWidget);
    await tester.tap(k('flagged-open-cancel'));
    await settle(tester);
    expect(k('flagged-open-screen'), findsNothing);
    expect(container.read(mockAppProvider), isNull);
  });

  testWidgets('Diagnostics says service mode is on, and that another app switched the helper off', (tester) async {
    await openApps(tester);
    container.read(appLauncherOpenProvider.notifier).close();
    platform.scooterModeValue = 'serv';
    container.read(helperStatusProvider.notifier).report({'connected': true, 'a11y': false, 'installed': 13, 'bundled': 13});
    container.read(diagTabProvider.notifier).set(DiagTab.system);
    container.read(diagnosticsOpenProvider.notifier).open();
    await settle(tester);
    await tester.scrollUntilVisible(k('diag-helper-off'), 200, scrollable: find.descendant(of: k('diag-system'), matching: find.byType(Scrollable)).first);
    expect(find.text('Service mode is on'), findsOneWidget);
    expect(k('diag-scooter-mode-help'), findsOneWidget);
    expect(find.text('Another app switched OpenDash Helper off'), findsOneWidget);
    expect(k('diag-helper-on'), findsOneWidget);
    await tester.ensureVisible(k('diag-flagged'));
    await settle(tester);
    await tester.tap(k('diag-flagged'));
    await settle(tester);
    expect(container.read(appLauncherOpenProvider), isTrue, reason: 'the warned apps are reviewed in Apps');
    expect(k('flagged-count'), findsOneWidget, reason: 'Apps opens on Not trusted');
  });
}
