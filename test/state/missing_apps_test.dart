import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/recovery_panel.dart';
import 'package:opendash/state/toast_state.dart';

void main() {
  late ProviderContainer c;
  late MockPlatformService platform;
  final maps = appCatalog.firstWhere((a) => a.id == 'maps');
  final stock = appCatalog.firstWhere((a) => a.id == CatalogApp.stockDashboardId);
  String? toast() => c.read(toastProvider)?.message;

  Future<void> boot() async {
    platform = MockPlatformService();
    c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
    for (final p in [toastProvider, appManagerProvider, appLauncherOpenProvider, appsFocusProvider, stockMissingProvider, projectionResumeProvider]) {
      c.listen(p, (_, _) {});
    }
    c.read(vehicleProvider.notifier)
      ..setConnected(true)
      ..setLocked(false)
      ..setVehicleState(VehicleState.parked);
    await pumpEventQueue();
  }

  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    StockMissing.resetForTest();
  });
  tearDown(() => c.dispose());

  group('an app that is not there', () {
    test('Maps absent: no launch, no failed toast, Apps opens on its tile at a stop', () async {
      await boot();
      await c.read(appManagerProvider.notifier).launch(maps);
      expect(platform.launched, isEmpty);
      expect(toast(), isNull);
      expect(c.read(appLauncherOpenProvider), isTrue);
      expect(c.read(appsFocusProvider), 'maps');
      expect(AnalyticsLogger.instance.recent('apps', 'get_offered').single['data'], {'id': 'maps', 'from': 'launch', 'opened': true});
    });

    test('Maps absent on the move: Apps stays shut and the rider is told to stop', () async {
      await boot();
      c.read(vehicleProvider.notifier)
        ..setVehicleState(VehicleState.ready)
        ..setSideStand(false)
        ..setSpeed(30);
      c.read(appManagerProvider.notifier).offerInstall(maps, from: 'maps_key');
      expect(c.read(appLauncherOpenProvider), isFalse);
      expect(toast(), "Maps isn't installed. Get it from Apps when stopped");
      expect(toast(), isNot(contains('launch')));
    });

    test('Apps closing lets go of the tile it was opened on', () async {
      await boot();
      c.read(appManagerProvider.notifier).offerInstall(maps, from: 'maps_key');
      c.read(appLauncherOpenProvider.notifier).close();
      expect(c.read(appsFocusProvider), isNull);
    });

    test('removed behind the dashboard: the stale status is corrected at the tap', () async {
      await boot();
      platform.setInstalled(maps.package);
      await c.read(appManagerProvider.notifier).refresh();
      expect(c.read(appManagerProvider)['maps'], AppStatus.installed);
      platform.setInstalled(maps.package, installed: false);
      await c.read(appManagerProvider.notifier).launch(maps);
      expect(platform.launched, isEmpty);
      expect(c.read(appManagerProvider)['maps'], AppStatus.notInstalled);
    });

    test('installed again: the status follows on the way back to the dashboard', () async {
      await boot();
      expect(c.read(appManagerProvider)['maps'], AppStatus.notInstalled);
      platform.setInstalled(maps.package);
      await c.read(appManagerProvider.notifier).onResume();
      expect(c.read(appManagerProvider)['maps'], AppStatus.installed);
    });

    test('the way back to an app that has since gone is withdrawn', () async {
      await boot();
      platform.setInstalled(maps.package);
      await c.read(appManagerProvider.notifier).refresh();
      c.read(projectionResumeProvider.notifier).offer(maps);
      platform.setInstalled(maps.package, installed: false);
      await c.read(appManagerProvider.notifier).onResume();
      expect(c.read(projectionResumeProvider), isNull);
    });
  });

  group('the stock dashboard', () {
    test('present: nothing missing, nothing logged', () async {
      await boot();
      expect(c.read(stockMissingProvider), isNull);
      expect(AnalyticsLogger.instance.recent('apps', 'stock_missing'), isEmpty);
    });

    for (final reason in ['disabled', 'uninstalled', 'no_launcher']) {
      test('$reason: known, logged once, and never launched', () async {
        await boot();
        platform.appStates[stockDashboardPackage] = reason;
        await c.read(stockMissingProvider.notifier).check();
        await c.read(stockMissingProvider.notifier).check();
        expect(c.read(stockMissingProvider), reason);
        expect(AnalyticsLogger.instance.recent('apps', 'stock_missing').map((e) => e['data']), [{'reason': reason}]);
        await c.read(crashRecoveryProvider.notifier).launchStockApp();
        await c.read(appManagerProvider.notifier).openStock(stock);
        expect(platform.launched, isEmpty);
        expect(toast(), StockMissing.text(reason));
        expect(toast(), isNot(contains("Couldn't")));
        expect(toast(), isNot(contains('Could not')));
      });
    }

    test('the reason reads plainly', () {
      expect(StockMissing.text('disabled'), 'The stock dashboard is turned off on this scooter');
    });

    test('found missing at the tap even before the first answer', () async {
      await boot();
      platform.appStates[stockDashboardPackage] = 'disabled';
      await c.read(crashRecoveryProvider.notifier).launchStockApp();
      expect(platform.launched, isEmpty);
      expect(c.read(stockMissingProvider), 'disabled');
    });

    test('turned back on elsewhere: offered again after a return to the dashboard', () async {
      await boot();
      platform.appStates[stockDashboardPackage] = 'disabled';
      await c.read(stockMissingProvider.notifier).check();
      platform.appStates.remove(stockDashboardPackage);
      await c.read(appManagerProvider.notifier).onResume();
      expect(c.read(stockMissingProvider), isNull);
    });

    test('Recovery: Open stock refuses with the reason, the other actions still run', () async {
      await boot();
      c.listen(recoveryPanelProvider, (_, _) {});
      platform.appStates[stockDashboardPackage] = 'disabled';
      await c.read(stockMissingProvider.notifier).check();
      await c.read(recoveryPanelProvider.notifier).openStock();
      expect(platform.launched, isEmpty);
      expect(toast(), StockMissing.text('disabled'));
      c.read(recoveryPanelProvider.notifier).askRestartStock();
      expect(c.read(recoveryPanelProvider), isNull);
    });

    test('Safe Mode still leaves: Retry works with the stock dashboard gone', () async {
      await boot();
      platform.appStates[stockDashboardPackage] = 'uninstalled';
      await c.read(stockMissingProvider.notifier).check();
      final r = c.read(crashRecoveryProvider.notifier);
      r.enterSafeMode();
      r.retry();
      expect(c.read(crashRecoveryProvider).safeMode, isFalse);
    });
  });
}
