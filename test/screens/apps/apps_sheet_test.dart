import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/apps/apps_sheet.dart';
import 'package:opendash/screens/settings/settings_look.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/low_memory.dart';
import 'package:opendash/services/app_icon_cache.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/app_surface.dart';
import 'package:opendash/state/apps_sheet_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/outside_apps.dart';
import 'package:opendash/state/qr_card.dart';

import '../../conformance/support.dart' show loadDashFonts;
import '../../helpers/test_icons.dart';

const _key = 'abababababababababababababababababababababababababababababababab';

final _flaggedJson = () {
  final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
  return jsonEncode({
    ...doc,
    'flagged': [
      {'id': 's1mods', 'name': 'S1 Mods', 'reason': 'Switches the scooter to service mode.', 'signers': [_key]},
    ],
  });
}();

Finder k(String id) => find.byKey(ValueKey(id));

Iterable<String> tileIds(WidgetTester t) => t
    .widgetList(find.byWidgetPredicate((w) {
      final key = w.key;
      return key is ValueKey<String> && key.value.startsWith('apps-tile-') && !key.value.startsWith('apps-tile-warn-');
    }))
    .map((w) => (w.key! as ValueKey<String>).value);

/// The sheet alone on the 1280x768 canvas, over a mock scooter with
/// [others] apps besides one the catalogue warns about.
Future<(ProviderContainer, MockPlatformService)> pumpSheet(
  WidgetTester t, {
  AppSurface surface = AppSurface.dash,
  int others = 19,
  RecentRead? recent = const RecentRead(apps: [RecentApp('org.videolan.vlc', 30)]),
  Duration iconDelay = Duration.zero,
  bool warned = true,
  bool asOverlayRoot = false,
  bool canBack = true,
  String? catalog,
}) async {
  AnalyticsLogger.instance.resetForTest();
  t.view.physicalSize = const Size(1280, 768);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final platform = MockPlatformService()
    ..recent = recent
    ..iconDelay = iconDelay
    ..islandBackOn = canBack
    ..addLaunchable(const InstalledApp(package: 'org.videolan.vlc', label: 'VLC', audio: true));
  for (var i = 1; i < others; i++) {
    platform.addLaunchable(InstalledApp(package: 'org.app$i', label: 'App ${i.toString().padLeft(2, '0')}'));
  }
  if (warned) platform.addLaunchable(const InstalledApp(package: 'com.mod.hmi', label: 'Mod Home', signers: [_key]));
  await t.pumpWidget(ProviderScope(
    overrides: _overrides(platform, catalog: catalog),
    // As the app's root builds it over another app: outside the Navigator.
    child: asOverlayRoot
        ? MaterialApp(home: const SizedBox(), builder: (_, _) => const OverlayAppsSheet())
        : MaterialApp(
            home: SettingsLookScope(child: SizedBox(width: 1280, height: 768, child: AppsSheet(surface: surface))),
          ),
  ));
  final c = ProviderScope.containerOf(t.element(find.byType(AppsSheet)));
  await t.pump();
  await t.pump(const Duration(milliseconds: 500));
  return (c, platform);
}

List<Override> _overrides(MockPlatformService platform, {String? catalog}) => [
      platformServiceProvider.overrideWithValue(platform),
      appIconDecoderProvider.overrideWithValue(testIconDecoder),
      catalogPublicKeyProvider.overrideWithValue(''),
      bundledCatalogProvider.overrideWithValue(catalog ?? _flaggedJson),
    ];

const _googleSigner = 'f0fd6c5b410f25cb25c3b53346c8972fae30f8ee7411df910480ad6b2d60db83';

/// The bundled catalogue with an outside app that has a community guide.
final _withGuideJson = () {
  final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
  return jsonEncode({
    ...doc,
    'apps': [
      ...(doc['apps']! as List),
      {
        'id': 'google-maps',
        'name': 'Google Maps',
        'package': 'com.google.android.apps.maps',
        'description': 'd',
        'signer': _googleSigner,
        'usableWhileRiding': true,
        'icon': 'map',
        'howTo': 'https://t.me/opendash_official/18/52',
      },
    ],
  });
}();

/// A fresh sheet over the same app's state, as the next opening is.
Future<void> reopenSheet(WidgetTester t, MockPlatformService platform) async {
  await t.pumpWidget(ProviderScope(
    overrides: _overrides(platform),
    child: MaterialApp(home: SettingsLookScope(child: SizedBox(width: 1280, height: 768, child: AppsSheet(key: UniqueKey(), surface: AppSurface.overlay)))),
  ));
  await t.pump();
}

void main() {
  // The real typeface: the test font's square glyphs make the group chips
  // wider than the sheet once System and Not trusted are both there.
  setUpAll(loadDashFonts);

  testWidgets('over the dash: no Dashboard or Back, search and Close always', (t) async {
    await pumpSheet(t);
    expect(k('apps-sheet-dashboard'), findsNothing);
    expect(k('apps-sheet-back'), findsNothing);
    expect(k('apps-sheet-search'), findsOneWidget);
    expect(k('apps-sheet-close'), findsOneWidget);
  });

  testWidgets('over an app: Dashboard and Back lead the header', (t) async {
    await pumpSheet(t, surface: AppSurface.overlay);
    expect(k('apps-sheet-dashboard'), findsOneWidget);
    expect(k('apps-sheet-back'), findsOneWidget);
  });

  // With the helper carrying Back, OpenDash's own Back service is off; a
  // Back key nothing can press did nothing (audit 2026-12-12 I4).
  testWidgets('over an app with nothing to press Android\'s Back: no Back key', (t) async {
    await pumpSheet(t, surface: AppSurface.overlay, canBack: false);
    expect(k('apps-sheet-dashboard'), findsOneWidget);
    expect(k('apps-sheet-back'), findsNothing);
  });

  testWidgets('14 tiles a page, and the next page has the rest', (t) async {
    await pumpSheet(t);
    await t.tap(k('apps-group-tools'));
    await t.pumpAndSettle();
    final first = tileIds(t).toList();
    expect(first.length, AppsSheet.perPage);
    expect(k('apps-page-dot-1'), findsOneWidget);
    await t.tap(k('apps-page-next'));
    await t.pumpAndSettle();
    final second = tileIds(t).where((id) => !first.contains(id)).toList();
    expect(second, isNotEmpty);
  });

  testWidgets('search filters by label across groups, and says when nothing matches', (t) async {
    await pumpSheet(t);
    await t.tap(k('apps-group-tools'));
    await t.pump();
    await t.enterText(k('apps-sheet-search'), 'vl');
    await t.pump();
    expect(k('apps-tile-org.videolan.vlc'), findsOneWidget);
    expect(tileIds(t).length, 1);
    await t.enterText(k('apps-sheet-search'), 'zzz');
    await t.pump();
    expect(k('apps-sheet-empty'), findsOneWidget);
  });

  testWidgets('Music holds the audio apps', (t) async {
    await pumpSheet(t);
    await t.tap(k('apps-group-music'));
    await t.pump();
    expect(tileIds(t).toList(), ['apps-tile-org.videolan.vlc']);
  });

  testWidgets('System holds Android Settings and the stock dashboard; Tools does not', (t) async {
    await pumpSheet(t);
    await t.tap(k('apps-group-system'));
    await t.pump();
    final system = tileIds(t).toSet()..removeAll(['apps-tile-themes', 'apps-tile-themes-icon']);
    expect(tileIds(t), contains('apps-tile-themes'), reason: 'OpenDash\'s own setting, with Android\'s');
    expect(system, isNotEmpty);
    for (final id in system) {
      expect(systemAppIds.any((s) => id == 'apps-tile-$s'), isTrue, reason: id);
    }
    await t.tap(k('apps-group-tools'));
    await t.pump();
    expect(tileIds(t).toSet().intersection(system), isEmpty);
  });

  testWidgets('Not trusted shows only when present, and its apps carry the mark everywhere', (t) async {
    await pumpSheet(t);
    expect(k('apps-group-notTrusted'), findsOneWidget);
    await t.enterText(k('apps-sheet-search'), 'mod');
    await t.pump();
    expect(k('apps-tile-warn-com.mod.hmi'), findsOneWidget);
    await t.enterText(k('apps-sheet-search'), '');
    // While typing the chips stand aside for the keyboard; a tap away brings them.
    expect(k('apps-group-notTrusted'), findsNothing);
    await t.tapAt(t.getCenter(k('apps-sheet-search')) + const Offset(0, 300));
    await t.pump();
    await t.tap(k('apps-group-notTrusted'));
    await t.pump();
    expect(k('flagged-app-com.mod.hmi'), findsOneWidget);
  });

  testWidgets('with a flagged app installed it opens on All, Not trusted marked, and on All again', (t) async {
    final (c, platform) = await pumpSheet(t, surface: AppSurface.overlay, others: 3);
    // Apps opened from the dashboard (the guide's Show me among them).
    c.read(appLauncherOpenProvider.notifier).open();
    await t.pump();
    expect(k('flagged-app-com.mod.hmi'), findsNothing, reason: 'not the Not trusted list');
    expect(k('apps-group-notTrusted'), findsOneWidget);
    expect(k('apps-tile-org.videolan.vlc'), findsOneWidget, reason: 'All');
    await t.tap(k('apps-group-music'));
    await t.pump();
    await reopenSheet(t, platform);
    expect(k('apps-tile-org.videolan.vlc'), findsOneWidget, reason: 'All again');
    expect(k('flagged-app-com.mod.hmi'), findsNothing);
  });

  testWidgets('a flagged app\'s review opens Not trusted once; the next opening is the rider\'s', (t) async {
    final (c, platform) = await pumpSheet(t, surface: AppSurface.overlay);
    c.read(appsSectionProvider.notifier).set(AppSection.warned);
    await t.pump();
    expect(k('flagged-app-com.mod.hmi'), findsOneWidget);
    await reopenSheet(t, platform);
    expect(k('flagged-app-com.mod.hmi'), findsNothing);
  });

  testWidgets('no Not trusted group without a warned app', (t) async {
    await pumpSheet(t, warned: false);
    expect(k('apps-group-notTrusted'), findsNothing);
  });

  testWidgets('Store holds the catalogue cards with the update count', (t) async {
    final (c, platform) = await pumpSheet(t);
    await t.tap(k('apps-group-store'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(k('app-maps'), findsOneWidget);
    final updates = appCatalog.where((a) => c.read(appManagerProvider)[a.id] == AppStatus.updateAvailable).length;
    if (updates > 0) {
      expect(find.descendant(of: k('apps-store-badge'), matching: find.text('$updates')), findsOneWidget);
    } else {
      expect(k('apps-store-badge'), findsNothing);
    }
  });

  testWidgets('a download shows its share on the Store card: 25 % and the bar', (t) async {
    final (c, platform) = await pumpSheet(t);
    final maps = appCatalog.firstWhere((a) => a.id == 'maps');
    platform.releaseLists[maps.releaseUrl] = const [
      Release(version: '2.0', title: '2.0', prerelease: false, asset: 'mock.apk', size: 20000000),
    ];
    platform.downloadBytes['maps.apk'] = 5000000;
    await t.tap(k('apps-group-store'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    unawaited(c.read(appManagerProvider.notifier).install(maps));
    await t.pump(const Duration(milliseconds: 600));
    await t.pump();
    expect(find.descendant(of: k('app-maps'), matching: find.text('25 %')), findsOneWidget);
    expect(find.descendant(of: k('app-maps'), matching: k('app-download-bar')), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    expect(find.descendant(of: k('app-maps'), matching: k('app-download-bar')), findsNothing);
  });

  testWidgets('Recent row: an app for the ride has its own Close, and Close all closes it too', (t) async {
    final auto = appCatalog.firstWhere((a) => a.id == 'android-auto').package;
    final (_, platform) = await pumpSheet(t, recent: RecentRead(apps: [const RecentApp('org.videolan.vlc', 30), RecentApp(auto, 20)]));
    await t.tap(k('apps-recent-close-$auto'));
    await t.pump();
    expect(platform.closed, [auto]);
    expect(k('apps-sheet-recent'), findsOneWidget);
    await t.tap(k('apps-recent-close-all'));
    await t.pump();
    expect(platform.closed, [auto, 'org.videolan.vlc']);
    expect(k('apps-sheet-recent'), findsNothing);
  });

  testWidgets('Recent row: Close all closes an app for the ride when it is the only one there', (t) async {
    final auto = appCatalog.firstWhere((a) => a.id == 'android-auto').package;
    final (_, platform) = await pumpSheet(t, recent: RecentRead(apps: [RecentApp(auto, 20)]));
    await t.tap(k('apps-recent-close-all'));
    await t.pump();
    expect(platform.closed, [auto]);
    expect(k('apps-sheet-recent'), findsNothing);
  });

  testWidgets('Recent row: titled Recent, per-app Close and Close all', (t) async {
    final (_, platform) = await pumpSheet(t);
    expect(find.text('Recent'), findsOneWidget);
    await t.tap(k('apps-recent-close-org.videolan.vlc'));
    await t.pump();
    expect(platform.closed, ['org.videolan.vlc']);
    expect(k('apps-sheet-recent'), findsNothing, reason: 'nothing left to show');
  });

  testWidgets('a flagged app in Recent goes through the passcode and the warning, never one tap past them', (t) async {
    final (c, platform) = await pumpSheet(t, recent: const RecentRead(apps: [RecentApp('com.mod.hmi', 30)]));
    c.read(vehicleProvider.notifier).setLocked(false);
    await t.tap(k('apps-recent-com.mod.hmi'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(platform.launched, isEmpty);
    expect(c.read(outsideAppProvider), isNull);
    expect(c.read(passcodeGateProvider).open, isTrue);
  });

  testWidgets('a flagged app is refused on any way in but the warning', (t) async {
    final (c, platform) = await pumpSheet(t);
    c.read(vehicleProvider.notifier).setLocked(false);
    await c.read(appManagerProvider.notifier).launchOutside(const InstalledApp(package: 'com.mod.hmi', label: 'Mod Home'), id: 'recent');
    expect(platform.launched, isEmpty);
    expect(c.read(outsideAppProvider), isNull);
    expect(AnalyticsLogger.instance.recent('apps', 'flagged_launch_refused').single['data'], {'via': 'recent'});
  });

  testWidgets('no Recent row without usage access', (t) async {
    await pumpSheet(t, recent: null);
    expect(k('apps-sheet-recent'), findsNothing);
  });

  testWidgets('icons not yet loaded draw a placeholder and do not block the first frame', (t) async {
    await pumpSheet(t, iconDelay: const Duration(seconds: 1));
    expect(k('apps-sheet'), findsOneWidget);
    expect(tileIds(t), isNotEmpty);
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('opening an app from the dash sheet closes the sheet first', (t) async {
    final (c, platform) = await pumpSheet(t);
    c.read(vehicleProvider.notifier).setLocked(false);
    await t.pump();
    c.read(appLauncherOpenProvider.notifier).open();
    expect(c.read(appLauncherOpenProvider), isTrue);
    await t.tap(k('apps-group-tools'));
    await t.pump();
    await t.tap(k('apps-tile-org.app1'));
    await t.pump();
    expect(c.read(appLauncherOpenProvider), isFalse);
    await t.pump(const Duration(seconds: 1));
    expect(c.read(outsideAppProvider)?.package, 'org.app1');
  });

  testWidgets('over an app the first tile is Dashboard: it closes the sheet, then brings OpenDash forward', (t) async {
    final (c, platform) = await pumpSheet(t, surface: AppSurface.overlay);
    c.read(vehicleProvider.notifier).setLocked(false);
    expect(await c.read(overlaySheetProvider.notifier).open(SheetOrigin.island), isTrue);
    await t.pump();
    expect(tileIds(t).first, 'apps-tile-dashboard');
    expect(find.descendant(of: k('apps-tile-dashboard'), matching: find.text('Dashboard')), findsOneWidget);
    expect(find.descendant(of: k('apps-tile-dashboard'), matching: k('apps-tile-dashboard-icon')), findsOneWidget, reason: 'the gauge, not a letter');
    await t.longPress(k('apps-tile-dashboard'));
    await t.pump();
    expect(k('app-remove-dialog'), findsNothing, reason: 'OpenDash is not removed from its own sheet');
    await t.tap(k('apps-tile-dashboard'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(c.read(overlaySheetProvider), isNull);
    expect(platform.callOrder.where((m) => m == 'closeAppsOverlay' || m == 'bringToFront').toList(), ['closeAppsOverlay', 'bringToFront']);
    expect(AnalyticsLogger.instance.recent('ui', 'tap').last['data'], {'target': 'apps-tile', 'id': 'dashboard'});
  });

  testWidgets('Dashboard leads every group but Not trusted; Themes is in All and System; a search finds both', (t) async {
    final (c, _) = await pumpSheet(t, surface: AppSurface.overlay);
    c.read(vehicleProvider.notifier).setLocked(false);
    expect(await c.read(overlaySheetProvider.notifier).open(SheetOrigin.island), isTrue);
    for (final (group, themes) in [('tools', false), ('music', false), ('system', true), ('all', true)]) {
      await t.tap(k('apps-group-$group'));
      await t.pump();
      expect(tileIds(t).first, 'apps-tile-dashboard', reason: group);
      expect(tileIds(t).contains('apps-tile-themes'), themes, reason: group);
    }
    await t.tap(k('apps-group-notTrusted'));
    await t.pump();
    expect(tileIds(t), isNot(contains('apps-tile-dashboard')));
    expect(tileIds(t), isNot(contains('apps-tile-themes')));
    await t.tap(k('apps-group-tools'));
    await t.pump();
    await t.enterText(k('apps-sheet-search-field'), 'dash');
    await t.pump();
    expect(tileIds(t), contains('apps-tile-dashboard'));
  });

  testWidgets('over the dash there is no Dashboard tile', (t) async {
    await pumpSheet(t);
    expect(tileIds(t), isNot(contains('apps-tile-dashboard')));
  });

  // Install over an app took the rider to the dash first (owner, 2026-12-12):
  // it stays in the sheet, and the installer opens over the app.
  testWidgets('over an app, Install on a Store card asks in the sheet and installs from there', (t) async {
    final (c, platform) = await pumpSheet(t, surface: AppSurface.overlay);
    c.read(outsideAppProvider.notifier).set(appCatalog.firstWhere((a) => a.id == 'weather'));
    c.read(vehicleProvider.notifier).setLocked(false);
    expect(await c.read(overlaySheetProvider.notifier).open(SheetOrigin.island), isTrue);
    await t.tap(k('apps-group-store'));
    await t.pump();
    await t.tap(find.descendant(of: k('app-maps'), matching: find.text('Install')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(platform.callOrder, isNot(contains('bringToFront')));
    expect(c.read(overlaySheetProvider), isNotNull, reason: 'still over the app');
    expect(find.byKey(const ValueKey('apps-install-on-dash')), findsNothing);
    expect(find.text('Install'), findsWidgets);
    expect(AnalyticsLogger.instance.recent('apps', 'sheet_handover'), isEmpty);
    expect(AnalyticsLogger.instance.recent('modal', 'show').last['data'], containsPair('name', 'install_confirm'));
  });

  for (final allowed in [false, true]) {
    final over = allowed ? 'over Android\'s Wi-Fi page' : 'over an app without "Install unknown apps"';
    testWidgets('$over, Install hands over to the dash', (t) async {
      final (c, platform) = await pumpSheet(t, surface: AppSurface.overlay);
      platform.installAllowed = allowed;
      c.read(outsideAppProvider.notifier).set(allowed
          ? const CatalogApp(id: 'system-wifi', name: 'Wi-Fi', package: '', description: '', releaseUrl: '', license: '')
          : appCatalog.firstWhere((a) => a.id == 'weather'));
      c.read(vehicleProvider.notifier).setLocked(false);
      expect(await c.read(overlaySheetProvider.notifier).open(SheetOrigin.island), isTrue);
      await t.tap(k('apps-group-store'));
      await t.pump();
      expect(find.byKey(const ValueKey('apps-install-on-dash')), findsOneWidget, reason: 'said before the tap');
      await t.tap(find.descendant(of: k('app-maps'), matching: find.text('Install')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(platform.downloads, 0);
      expect(platform.overlayCalls.last, 'close');
      expect(platform.callOrder.where((m) => m == 'closeAppsOverlay' || m == 'bringToFront').toList(), ['closeAppsOverlay', 'bringToFront']);
      expect(c.read(appsFocusProvider), 'maps');
    });
  }

  testWidgets('over an app, the not-trusted Open anyway runs on the dash', (t) async {
    final (c, platform) = await pumpSheet(t, surface: AppSurface.overlay);
    c.read(vehicleProvider.notifier).setLocked(false);
    c.read(appSurfaceProvider.notifier).set(AppSurface.overlay);
    expect(await c.read(overlaySheetProvider.notifier).open(SheetOrigin.island), isTrue);
    await t.tap(k('apps-group-notTrusted'));
    await t.pump();
    await t.tap(k('flagged-open-com.mod.hmi'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(platform.overlayCalls.last, 'close');
    expect(platform.callOrder, contains('bringToFront'));
    expect(c.read(passcodeGateProvider).open, isTrue, reason: 'asked on the dash');
  });

  testWidgets('over an app, opening an app hands back and opens it', (t) async {
    final (c, platform) = await pumpSheet(t, surface: AppSurface.overlay);
    c.read(vehicleProvider.notifier).setLocked(false);
    expect(await c.read(overlaySheetProvider.notifier).open(SheetOrigin.island), isTrue);
    await t.tap(k('apps-group-tools'));
    await t.pump();
    await t.tap(k('apps-tile-org.app1'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(platform.overlayCalls, ['open', 'close']);
    expect(c.read(outsideAppProvider)?.package, 'org.app1');
  });

  testWidgets('the search field makes the overlay window take keys only while it has focus', (t) async {
    final (c, platform) = await pumpSheet(t, surface: AppSurface.overlay);
    c.read(appSurfaceProvider.notifier).set(AppSurface.overlay);
    await t.tap(k('apps-sheet-search'));
    await t.pump();
    expect(platform.overlayFocusable, [true]);
    await t.tapAt(t.getCenter(k('apps-sheet-search')) + const Offset(0, 300));
    await t.pump();
    expect(platform.overlayFocusable, [true, false]);
  });

  testWidgets('over an app, as the root builds it, search filters with no framework error', (t) async {
    await pumpSheet(t, surface: AppSurface.overlay, asOverlayRoot: true);
    await t.tap(k('apps-sheet-search'));
    await t.pump();
    await t.enterText(k('apps-sheet-search-field'), 'vl');
    await t.pump();
    expect(t.takeException(), isNull);
    expect(k('apps-tile-org.videolan.vlc'), findsOneWidget);
    expect(tileIds(t).length, 1);
  });

  testWidgets('a tap outside the search field puts the keyboard away', (t) async {
    await pumpSheet(t);
    await t.tap(k('apps-sheet-search'));
    await t.pump();
    final field = t.widget<TextField>(k('apps-sheet-search-field'));
    expect(field.focusNode!.hasFocus, isTrue);
    await t.tapAt(t.getCenter(k('apps-sheet-search')) + const Offset(0, 300));
    await t.pump();
    expect(field.focusNode!.hasFocus, isFalse);
  });

  testWidgets('free memory shows quietly; low, it names the app and Close closes it', (t) async {
    var free = 1400;
    final was = LowMemoryNotifier.readAvailable;
    LowMemoryNotifier.readAvailable = () => free;
    addTearDown(() => LowMemoryNotifier.readAvailable = was);
    final (c, platform) = await pumpSheet(t);
    expect(find.text('1.4 GB free'), findsOneWidget);
    // Close all reads it again at once, not at the next sample.
    free = 1700;
    await t.tap(k('apps-recent-close-all'));
    await t.pump();
    expect(find.text('1.7 GB free'), findsOneWidget);
    await t.pump(LowMemoryNotifier.afterClose);
    expect(k('apps-sheet-memory-close'), findsNothing);
    c.read(lowMemoryProvider.notifier).simulate(
        const LowMemory(availableMb: 190, critical: false, apps: [MemoryHog('org.videolan.vlc', 'VLC', 900)]));
    await t.pump();
    expect(find.text('190 MB free'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(k('apps-sheet-memory-close'));
    await t.pump();
    expect(platform.closed, ['org.videolan.vlc', 'org.videolan.vlc'], reason: 'by Close all, then by the warning Close');
    await t.pump(LowMemoryNotifier.afterClose);
  });

  testWidgets('a long Recent row scrolls within its space, beside Close all', (t) async {
    await pumpSheet(t, recent: RecentRead(apps: [for (var i = 1; i <= 6; i++) RecentApp('org.app$i', 100 - i)]));
    expect(t.takeException(), isNull);
    final row = t.getRect(k('apps-sheet-recent'));
    final closeAll = t.getRect(k('apps-recent-close-all'));
    expect(closeAll.right, lessThanOrEqualTo(row.right));
    final last = k('apps-recent-org.app6');
    await t.drag(find.descendant(of: k('apps-sheet-recent'), matching: find.byType(ListView)), const Offset(-1200, 0));
    await t.pumpAndSettle();
    expect(t.getRect(last).right, lessThanOrEqualTo(closeAll.left));
  });

  testWidgets('over an app, the reads at open wait for the window\'s first frame on screen', (t) async {
    final platform = MockPlatformService()..recent = const RecentRead(apps: []);
    final c = ProviderContainer(overrides: [
      platformServiceProvider.overrideWithValue(platform),
      appIconDecoderProvider.overrideWithValue(testIconDecoder),
      catalogPublicKeyProvider.overrideWithValue(''),
      bundledCatalogProvider.overrideWithValue(_flaggedJson),
    ]);
    addTearDown(c.dispose);
    surfaceChanged(c, AppSurface.overlay, reason: 'open');
    await t.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(home: const SizedBox(), builder: (_, _) => const OverlayAppsSheet()),
    ));
    await t.pump();
    expect(platform.recentReads, 0);
    overlayFirstFrameShown();
    await t.pump();
    expect(platform.recentReads, 1);
    await t.pump(overlayShownWait);
  });

  group('an outside app with a guide', () {
    testWidgets('not installed: a How to install tile in Ride that shows the guide as a QR code', (t) async {
      final (c, _) = await pumpSheet(t, others: 3, warned: false, catalog: _withGuideJson);
      await t.tap(k('apps-group-ride'));
      await t.pump();
      expect(k('apps-tile-google-maps'), findsOneWidget);
      expect(k('apps-tile-how-to-google-maps'), findsOneWidget);
      expect(find.text('How to install'), findsOneWidget);
      await t.tap(k('apps-tile-google-maps'));
      await t.pump();
      final card = c.read(qrCardProvider)!;
      expect(card.url, 'https://t.me/opendash_official/18/52');
      expect(card.shown, 't.me/opendash_official/18/52');
      expect(card.title, 'Google Maps: how to install it');
      expect(AnalyticsLogger.instance.recent('ui', 'tap').map((e) => e['data']), containsAll([
        {'target': 'apps-tile', 'id': 'google-maps', 'how_to': true},
        {'target': 'qr-card', 'card': 'how-to-google-maps', 'from': 'apps'},
      ]));
    });

    testWidgets('a long press on it asks nothing', (t) async {
      await pumpSheet(t, others: 3, warned: false, catalog: _withGuideJson);
      await t.tap(k('apps-group-ride'));
      await t.pump();
      await t.longPress(k('apps-tile-google-maps'));
      await t.pump();
      expect(AnalyticsLogger.instance.recent('modal', 'show').where((e) => (e['data'] as Map)['name'] == 'app_remove'), isEmpty);
    });

    testWidgets('over another app: the dashboard comes forward with the card', (t) async {
      final (c, platform) = await pumpSheet(t, surface: AppSurface.overlay, others: 3, warned: false, catalog: _withGuideJson);
      await t.tap(k('apps-group-ride'));
      await t.pump();
      await t.tap(k('apps-tile-google-maps'));
      await t.pump();
      await t.pump();
      expect(AnalyticsLogger.instance.recent('apps', 'sheet_handover').last['data'], {'then': 'howTo'});
      expect(c.read(qrCardProvider)?.id, 'how-to-google-maps');
      expect(platform.callOrder, contains('bringToFront'));
    });

    testWidgets('installed, signed by Google: the usual tile, no guide', (t) async {
      final (c, platform) = await pumpSheet(t, others: 3, warned: false, catalog: _withGuideJson);
      platform
        ..addLaunchable(const InstalledApp(package: 'com.google.android.apps.maps', label: 'Maps'))
        ..installedInfos['com.google.android.apps.maps'] =
            ApkInfo(package: 'com.google.android.apps.maps', versionCode: 1, versionName: '11.99.0501', signer: _googleSigner, signers: [_googleSigner]);
      await c.read(outsideAppsProvider.notifier).refresh();
      c.read(appManagerProvider.notifier).refresh();
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(c.read(appManagerProvider)['google-maps'], AppStatus.installed);
      await t.tap(k('apps-group-ride'));
      await t.pump();
      expect(k('apps-tile-google-maps'), findsOneWidget);
      expect(k('apps-tile-how-to-google-maps'), findsNothing);
    });

    testWidgets('another copy under the name: its own tile, no guide beside it', (t) async {
      final (c, platform) = await pumpSheet(t, others: 3, warned: false, catalog: _withGuideJson);
      platform.addLaunchable(InstalledApp(package: 'com.google.android.apps.maps', label: 'Maps', signers: ['ef' * 32]));
      await c.read(outsideAppsProvider.notifier).refresh();
      await t.pump();
      expect(k('apps-tile-how-to-google-maps'), findsNothing);
      expect(k('apps-tile-google-maps'), findsNothing);
    });
  });
}
