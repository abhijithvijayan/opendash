import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/screens/apps/app_card.dart' show megabytes;
import 'package:opendash/screens/apps/apps_sheet.dart';
import 'package:opendash/screens/settings/settings_look.dart';
import 'package:opendash/widgets/overlays/alert_overlay.dart';
import 'package:opendash/screens/safety/safety_overlay.dart';
import 'package:opendash/state/dash_snapshot.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/recovery_service.dart';
import 'package:opendash/services/wifican_codec.dart';
import 'package:opendash/screens/settings/widgets.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/official_build.dart';
import 'package:opendash/state/qr_card.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/modal.dart' show DashModal;
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../support/accepted_terms.dart';

class _FakeRecoveryClient implements RecoveryClient {
  final executed = <String>[];
  @override
  Future<WifiCanResponse> execute(String command, Duration timeout) async {
    executed.add(command);
    return const WifiCanResponse(1, '');
  }

  @override
  Future<void> shutdown() async {}
}

void main() {
  late ProviderContainer container;
  late MockPlatformService platform;
  late _FakeRecoveryClient fakeRecovery;
  Finder k(String id) => find.byKey(ValueKey(id));

  setUp(() {
    fakeRecovery = _FakeRecoveryClient();
    recoveryService = RecoveryService(clientFactory: (_, _) => fakeRecovery);
  });

  tearDown(() {
    recoveryService = RecoveryService();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openApps(WidgetTester tester, {RecentRead? recent, void Function(MockPlatformService)? setUp, List<Override> extra = const []}) async {
    platform = MockPlatformService()..recent = recent;
    setUp?.call(platform);
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(platform), ...extra],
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
  }

  /// The Store group, where the catalogue's cards are.
  Future<void> store(WidgetTester tester) async {
    await tester.tap(k('apps-group-store'));
    await settle(tester);
  }

  Future<void> card(WidgetTester tester, String id) async {
    await tester.ensureVisible(k('app-$id'));
    await settle(tester);
  }

  Future<void> openStockDialog(WidgetTester tester) async {
    await tester.tap(k('apps-tile-stock-dashboard'));
    await settle(tester);
    expect(k('stock-dashboard-dialog'), findsOneWidget);
    // The dialog names both ways back before the rider leaves.
    expect(find.textContaining('tap "← OpenDash"'), findsOneWidget);
    expect(find.textContaining('stock Settings → Reboot Scooter) also brings OpenDash back'), findsOneWidget);
  }

  group('the Store\'s order', () {
    final browser = appCatalog.firstWhere((a) => a.id == 'browser');
    final weather = appCatalog.firstWhere((a) => a.id == 'weather');
    void older(MockPlatformService p) {
      for (final (app, asset) in [(browser, 'duckduckgo-9.9.9-play-release.apk'), (weather, 'breezy-weather-v9.9.9_standard.apk')]) {
        p
          ..setInstalled(app.package)
          ..installedInfos[app.package] = ApkInfo(package: app.package, versionCode: 1, versionName: '0.0.1', signer: app.signer)
          ..latest[app.releaseUrl] = (version: '9.9.9', asset: asset);
      }
    }

    testWidgets('updates first, with Update all; up-to-date apps folded under Installed', (tester) async {
      await openApps(tester, setUp: older);
      await container.read(appManagerProvider.notifier).refresh();
      await settle(tester);
      await store(tester);
      expect(container.read(appManagerProvider)[browser.id], AppStatus.updateAvailable);
      expect(container.read(appManagerProvider)[weather.id], AppStatus.updateAvailable);
      expect(find.text('Updates · 2'), findsOneWidget);
      final top = tester.getTopLeft(k('apps-store-section-todo')).dy;
      expect(tester.getTopLeft(k('app-browser')).dy, greaterThan(top));
      expect(tester.getTopLeft(k('app-browser')).dy, lessThan(tester.getTopLeft(k('apps-store-section-ride')).dy), reason: 'above what can be got');
      expect(k('apps-update-all'), findsOneWidget);
      expect(k('app-stock-dashboard'), findsNothing);
      await tester.tap(k('apps-update-all'));
      await settle(tester);
      final statuses = container.read(appManagerProvider);
      expect([statuses[browser.id], statuses[weather.id]], everyElement(isNot(AppStatus.updateAvailable)), reason: 'both on their way');
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('nothing to update: no Updates heading, no Update all', (tester) async {
      await openApps(tester);
      await store(tester);
      expect(k('apps-store-section-todo'), findsNothing);
      expect(k('apps-update-all'), findsNothing);
    });
  });

  testWidgets('the Store warns when the scooter is not on Wi-Fi, and says nothing on it', (tester) async {
    await openApps(tester);
    await store(tester);
    String hint() => tester.widget<Text>(k('apps-wifi-hint')).data!;
    container.read(vehicleProvider.notifier).setWifi(true);
    await settle(tester);
    expect(k('apps-wifi-hint'), findsNothing);

    container.read(vehicleProvider.notifier).setWifi(false);
    await settle(tester);
    expect(hint(), startsWith('Not on Wi-Fi.'));
    await card(tester, 'browser');
    await tester.tap(k('app-browser'));
    await settle(tester);
    expect(find.textContaining('downloaded from GitHub'), findsOneWidget);
    expect(find.textContaining('You are not on Wi-Fi'), findsOneWidget);
  });

  testWidgets('the install dialog says what is fetched and what it is checked against', (tester) async {
    await openApps(tester);
    final auto = appCatalog.firstWhere((a) => a.id == 'android-auto');
    await store(tester);
    await tester.tap(find.descendant(of: k('app-android-auto'), matching: find.text('Install')));
    await settle(tester);
    expect(find.textContaining('The newest ${auto.appName} release will be downloaded'), findsOneWidget);
    expect(find.textContaining("checked against its developer's signing key"), findsOneWidget);
    expect(find.text('Unverified'), findsNothing, reason: 'every catalog entry is pinned');
  });

  group('an unofficial build', () {
    final unofficial = <Override>[unofficialBuildProvider.overrideWith((ref) async => true)];
    final browser = appCatalog.firstWhere((a) => a.id == 'browser');

    for (final look in [Appearance.light, Appearance.dark]) {
      testWidgets('the Store says it gets none of OpenDash\'s apps, with the Companion\'s QR (${look.name})', (tester) async {
        await openApps(tester, extra: unofficial, setUp: (p) => p.setInstalled(browser.package));
        container.read(dayNightStylesProvider.notifier).setAppearance(look, source: 'test');
        await settle(tester);
        await store(tester);
        expect(k('catalog-withheld'), findsOneWidget);
        expect(find.text(kCatalogWithheldText), findsOneWidget);
        expect(k('apps-store-section-ride'), findsNothing, reason: 'nothing to get');
        expect(k('app-android-auto'), findsNothing);
        expect(k('apps-store-installed'), findsOneWidget, reason: 'what is installed stays');
        // Floors: the text, the button, and the text on its card.
        final text = tester.widget<Text>(k('catalog-withheld-text'));
        expect(text.style!.fontSize, greaterThanOrEqualTo(DashType.floor));
        final button = tester.getSize(k('catalog-withheld-companion'));
        expect(button.height, greaterThanOrEqualTo(DashTouch.control));
        expect(button.width, greaterThanOrEqualTo(DashTouch.min));
        final theme = container.read(uiThemeProvider);
        expect(theme.isLight, look == Appearance.light);
        expect(DashModal.contrastOf(text.style!.color!, theme.inkLift), greaterThanOrEqualTo(4.5));
        await tester.tap(k('catalog-withheld-companion'));
        await settle(tester);
        expect(container.read(qrCardProvider)?.id, 'companion');
      });
    }

    testWidgets('an install from the app list is refused; an installed app stays installed', (tester) async {
      await openApps(tester, extra: unofficial, setUp: (p) => p.setInstalled(browser.package));
      final manager = container.read(appManagerProvider.notifier);
      final auto = appCatalog.firstWhere((a) => a.id == 'android-auto');
      await manager.install(auto);
      await settle(tester);
      expect(container.read(appManagerProvider)[auto.id], AppStatus.notInstalled);
      expect(AnalyticsLogger.instance.recent('apps', 'install_refused').last['data'], {'id': auto.id, 'reason': 'unofficial'});
      expect(container.read(appManagerProvider)[browser.id], AppStatus.installed);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(k('apps-tile-browser'), findsOneWidget, reason: 'its tile stays in Apps');
    });
  });

  testWidgets('the stock dashboard tile is always installed and opens the dialog', (tester) async {
    await openApps(tester);
    expect(appCatalog.firstWhere((a) => a.id == 'stock-dashboard').package, stockDashboardPackage);
    expect(container.read(appManagerProvider)['stock-dashboard'], AppStatus.installed);
    await openStockDialog(tester);
    expect(find.text('Open stock dashboard'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
  });

  testWidgets('Open stock sends am start via the RecoveryService', (tester) async {
    await openApps(tester);
    await openStockDialog(tester);
    await tester.tap(find.text('Open stock dashboard'));
    await settle(tester);
    expect(fakeRecovery.executed, ['am start -n com.olaelectric.hmiclient/.MainActivity']);
    // The old platform-service launch path is no longer used.
    expect(platform.launched, isEmpty);
    expect(platform.homeSettingsOpened, 0);
    expect(k('stock-dashboard-dialog'), findsNothing);
  });

  testWidgets('Cancel closes without launching stock', (tester) async {
    await openApps(tester);
    await openStockDialog(tester);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(fakeRecovery.executed, isEmpty);
    expect(platform.launched, isEmpty);
    expect(platform.homeSettingsOpened, 0);
    expect(k('stock-dashboard-dialog'), findsNothing);
  });

  testWidgets('the bare Android launcher is not in the Apps grid', (tester) async {
    await openApps(tester);
    expect(appCatalog.map((a) => a.package), isNot(contains('com.android.launcher3')));
  });

  testWidgets('tapping the tile of an app that is not installed offers to install it', (tester) async {
    await openApps(tester);
    await store(tester);
    // Above the button: the tile itself, not its Install pill.
    await tester.tapAt(tester.getTopLeft(k('app-android-auto')) + const Offset(110, 60));
    await settle(tester);
    expect(find.text('Install Android Auto?'), findsOneWidget,
        reason: 'tapping the tiles once did nothing');
  });

  testWidgets('a queued tile carries Cancel, and Cancel puts it back to Install', (tester) async {
    await openApps(tester);
    await store(tester);
    final n = container.read(appManagerProvider.notifier);
    n.install(appCatalog.firstWhere((a) => a.id == 'browser'));
    n.install(appCatalog.firstWhere((a) => a.id == 'maps'));
    await tester.pump();
    expect(find.descendant(of: k('app-maps'), matching: find.text('Queued')), findsOneWidget);
    await tester.tap(find.descendant(of: k('app-maps'), matching: find.text('Cancel')));
    await tester.pump();
    expect(find.descendant(of: k('app-maps'), matching: find.text('Install')), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(container.read(appManagerProvider)['maps'], AppStatus.notInstalled);
    expect(platform.downloads, 1, reason: 'Maps was never fetched');
  });

  Finder toggle(String access) => find.descendant(of: k('access-row-$access'), matching: find.byType(DashSwitch));

  testWidgets('what an app needs is asked for before it opens, as switches that are already on; Continue, and it opens',
      (tester) async {
    await openApps(tester);
    platform
      ..setInstalled(appCatalog.firstWhere((a) => a.id == 'carplay').package)
      ..overlayAllowed = false
      ..notificationAccess = false;
    container.read(appManagerProvider.notifier).refresh();
    await settle(tester);
    await tester.tap(k('apps-tile-carplay'));
    await settle(tester);
    expect(find.text('Before CarPlay opens'), findsOneWidget);
    expect(container.read(appLauncherOpenProvider), isFalse, reason: 'the sheet closes first');
    expect(tester.widget<DashSwitch>(toggle('overlay')).value, isTrue);
    expect(tester.widget<DashSwitch>(toggle('music')).value, isTrue,
        reason: 'hollow circles did not say whether they were to be tapped');
    expect(find.textContaining('Needed for this.'), findsOneWidget, reason: 'only showing over other apps');
    expect(toggle('front'), findsNothing, reason: 'already allowed: a tick, not a switch');
    expect(find.text('Allowed'), findsOneWidget);
    expect(container.read(mockAppProvider), isNull, reason: 'not opened yet');
    await tester.tap(k('access-allow'));
    await settle(tester);
    expect(k('access-prompt'), findsNothing);
    expect(container.read(mockAppProvider)?.id, 'carplay');
    expect(platform.notificationAccess, isTrue);
  });

  testWidgets('an optional access can be switched off before Continue; what is needed cannot', (tester) async {
    await openApps(tester);
    platform
      ..setInstalled(appCatalog.firstWhere((a) => a.id == 'carplay').package)
      ..overlayAllowed = false
      ..notificationAccess = false;
    container.read(appManagerProvider.notifier).refresh();
    await settle(tester);
    await tester.tap(k('apps-tile-carplay'));
    await settle(tester);
    await tester.tap(toggle('music'));
    await tester.tap(toggle('overlay'));
    await settle(tester);
    expect(tester.widget<DashSwitch>(toggle('music')).value, isFalse);
    expect(tester.widget<DashSwitch>(toggle('overlay')).value, isTrue, reason: 'CarPlay cannot open without it');
    await tester.tap(k('access-allow'));
    await settle(tester);
    expect(container.read(mockAppProvider)?.id, 'carplay');
    expect(platform.overlayAllowed, isTrue);
    expect(platform.notificationAccess, isFalse, reason: 'left off, as chosen');
  });

  testWidgets('what could not be switched on from here gets the link to Android\'s page, and only then', (tester) async {
    await openApps(tester);
    platform
      ..usageAccess = false
      ..grantsRefused = true;
    await container.read(accessProvider.notifier).refresh();
    await settle(tester);
    await store(tester);
    expect(find.text('One thing OpenDash needs from Android is off'), findsOneWidget);
    await tester.tap(k('apps-access-review'));
    await settle(tester);
    expect(find.text('OpenDash access'), findsOneWidget);
    expect(k('access-open-front'), findsNothing);
    await tester.tap(k('access-allow'));
    await settle(tester);
    expect(k('access-open-front'), findsOneWidget);
    await tester.tap(k('access-open-front'));
    await settle(tester);
    expect(platform.systemPages, contains('usage_access'));
  });

  testWidgets('opened on an app from the dashboard, Apps shows its part', (tester) async {
    await openApps(tester);
    container.read(appLauncherOpenProvider.notifier).close();
    await settle(tester);
    container.read(appLauncherOpenProvider.notifier).open(focus: 'browser');
    await settle(tester);
    expect(k('app-focus-browser'), findsOneWidget, reason: 'the Store, on its card');
    final screen = Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
    expect(screen.contains(tester.getCenter(k('app-focus-browser'))), isTrue, reason: 'scrolled to');
    container.read(appLauncherOpenProvider.notifier).close();
    await settle(tester);
    container.read(appLauncherOpenProvider.notifier).open();
    await settle(tester);
    expect(k('app-focus-browser'), findsNothing);
    expect(k('apps-tile-stock-dashboard'), findsOneWidget, reason: 'opened plainly: every app');
  });

  testWidgets('the install dialog says how big the download is, and the install asks GitHub no more', (tester) async {
    await openApps(tester);
    final brave = appCatalog.firstWhere((a) => a.id == 'brave');
    var asked = 0;
    platform.releaseLists[brave.releaseUrl] = [
      const Release(version: '1.102.48', title: 'Nightly v1.102.48', prerelease: false, asset: 'Bravearm64Universal.apk', size: 224406200),
      const Release(version: '1.100.59', title: 'Release v1.100.59', prerelease: false, asset: 'Bravearm64Universal.apk', size: 213000000),
    ];
    platform.onReleases = () => asked++;
    await store(tester);
    await card(tester, 'brave');
    await tester.tap(k('app-brave'));
    await settle(tester);
    expect(find.textContaining('The download is 213 MB.'), findsOneWidget, reason: 'the Release, not the nightly above it');
    expect(asked, 1);
    await tester.tap(find.text('Install').last);
    await settle(tester);
    expect(asked, 1, reason: 'the answer the dialog had is used again');
    expect(platform.downloadedVersions.last, '1.100.59');
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
  });

  test('sizes read as a rider reads them', () {
    expect(megabytes(213000000), '213 MB');
    expect(megabytes(9500000), '9.5 MB');
  });

  group('new apps', () {
    // Every app on offer except Weather has been shown before.
    Future<void> weatherIsNew(WidgetTester tester) async {
      final ids = [for (final e in parseCatalog(CatalogStore.bundledJson)!.apps) e['id']! as String].where((id) => id != 'weather');
      SharedPreferences.setMockInitialValues({...acceptedTerms, PrefsKeys.appsSeen: ids.join(',')});
      await PrefsService.init();
      addTearDown(PrefsService.resetForTest);
    }

    testWidgets('the Store keeps the mark this visit and clears it next visit', (tester) async {
      await weatherIsNew(tester);
      await openApps(tester);
      await store(tester);
      await card(tester, 'weather');
      expect(k('app-new-weather'), findsOneWidget);
      expect(find.descendant(of: k('app-new-weather'), matching: find.text('New')), findsOneWidget);
      expect(PrefsService.getString(PrefsKeys.appsSeen, '').split(','), contains('weather'));
      await tester.tap(k('apps-group-all'));
      await settle(tester);
      await store(tester);
      await card(tester, 'weather');
      expect(k('app-new-weather'), findsOneWidget);

      container.read(appLauncherOpenProvider.notifier).close();
      await settle(tester);
      container.read(appLauncherOpenProvider.notifier).open();
      await settle(tester);
      await store(tester);
      await card(tester, 'weather');
      expect(k('app-weather'), findsOneWidget);
      expect(k('app-new-weather'), findsNothing);
    });

    testWidgets('no sheet or mark while riding', (tester) async {
      await weatherIsNew(tester);
      await openApps(tester);
      container.read(appLauncherOpenProvider.notifier).close();
      container.read(vehicleProvider.notifier).setSpeed(30);
      await settle(tester);
      container.read(appLauncherOpenProvider.notifier).open();
      await settle(tester);
      expect(container.read(appLauncherOpenProvider), isFalse);
      expect(k('apps-sheet'), findsNothing);
      expect(k('app-new-weather'), findsNothing);
    });
  });

  testWidgets('the bottom swipe up opens the sheet, not the old Apps page', (tester) async {
    await openApps(tester);
    container.read(appLauncherOpenProvider.notifier).close();
    await settle(tester);
    container.read(appLauncherOpenProvider.notifier).openBySwipe();
    await settle(tester);
    expect(k('apps-sheet'), findsOneWidget);
    expect(k('apps-body'), findsNothing);
  });

  testWidgets('Close returns to the dash and drops the snapshot', (tester) async {
    await openApps(tester);
    await tester.tap(k('apps-sheet-close'));
    await settle(tester);
    expect(container.read(appLauncherOpenProvider), isFalse);
    expect(container.read(dashSnapshotProvider), isNull);
    expect(k('apps-sheet'), findsNothing);
  });

  testWidgets('a tap beside the sheet closes it', (tester) async {
    await openApps(tester);
    await tester.tapAt(tester.getBottomLeft(k('apps-sheet')) + const Offset(-6, 6));
    await settle(tester);
    expect(container.read(appLauncherOpenProvider), isFalse);
  });

  testWidgets('riding closes the sheet', (tester) async {
    await openApps(tester);
    container.read(vehicleProvider.notifier)
      ..setVehicleState(VehicleState.riding)
      ..setSpeed(30);
    await settle(tester);
    expect(k('apps-sheet'), findsNothing);
  });

  testWidgets('a critical banner while the sheet is open pushes it down without overflowing', (tester) async {
    await openApps(tester, recent: const RecentRead(apps: [RecentApp('com.android.settings', 30)]));
    expect(k('apps-sheet-recent'), findsOneWidget);
    container.read(vehicleProvider.notifier).setNotice(
        const VehicleNotice(1, 'Side stand down', 'Lift it to ride', AlertPriority.critical));
    await settle(tester);
    expect(container.read(alertBannerShiftProvider), greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('safety overlays draw above the sheet', (tester) async {
    await openApps(tester);
    final stack = tester.widget<Stack>(find.ancestor(of: find.byType(SafetyOverlay), matching: find.byType(Stack)).first);
    int at(bool Function(Widget w) test) => stack.children.indexWhere(test);
    final sheet = at((w) => w is SettingsLookScope && w.child is DashAppsSheet);
    expect(sheet, greaterThanOrEqualTo(0));
    expect(at((w) => w is SafetyOverlay), greaterThan(sheet));
    expect(at((w) => w is AlertOverlay), greaterThan(sheet));
  });

  testWidgets('opening over the dash logs its open time', (tester) async {
    await openApps(tester);
    container.read(appLauncherOpenProvider.notifier).close();
    await settle(tester);
    AnalyticsLogger.instance.resetForTest();
    container.read(appLauncherOpenProvider.notifier).open();
    await tester.pump();
    final e = [for (final e in AnalyticsLogger.instance.recent('apps', 'sheet_open')) e['data']! as Map].single;
    expect(e['surface'], 'dash');
    expect(e['ms'], isA<int>());
  });

  testWidgets('closed: no timers, no tickers, no icon loads', (tester) async {
    await openApps(tester);
    await tester.tap(k('apps-sheet-close'));
    await settle(tester);
    final icons = platform.iconCalls.length;
    final closes = [for (final e in AnalyticsLogger.instance.recent('apps', 'sheet_close')) e['data']! as Map];
    expect(closes.last['surface'], 'dash');
    await tester.pump(const Duration(seconds: 10));
    expect(platform.iconCalls.length, icons);
    expect(k('apps-sheet'), findsNothing);
    expect(container.read(dashSnapshotProvider), isNull);
  });

  test('the old Apps page is gone', () => expect(File('lib/screens/apps/app_launcher_screen.dart').existsSync(), isFalse));
}
