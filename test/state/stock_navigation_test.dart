import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/stock_navigation.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/dash_theme.dart';

const _pkg = 'nav.example';

class FakeNavBridge implements StockNavigationBridge {
  NavSupport support = const NavSupport(
    installed: true,
    label: 'Maps App',
    package: _pkg,
    launchable: true,
    ok: true,
    screens: NavScreen.values,
    buttons: ['exit', 'home'],
  );
  bool bindOk = true;

  /// What each open answers, in turn; true once they run out.
  final opens = <bool>[];
  final calls = <String>[];
  void Function(String what)? handler;

  @override
  set onEvent(void Function(String what)? h) => handler = h;

  @override
  Future<NavSupport> probe() async => support;

  @override
  Future<bool> bind() async {
    calls.add('bind');
    return bindOk;
  }

  @override
  Future<bool> setTheme({required bool dark}) async {
    calls.add(dark ? 'theme:dark' : 'theme:light');
    return true;
  }

  @override
  Future<bool> open(String stockName) async {
    calls.add('open:$stockName');
    return opens.isEmpty ? true : opens.removeAt(0);
  }

  @override
  Future<void> unbind() async => calls.add('unbind');
}

void main() {
  late ProviderContainer c;
  late MockPlatformService platform;
  late FakeNavBridge bridge;

  void setUp_() {
    AnalyticsLogger.instance.resetForTest();
    platform = MockPlatformService()..setInstalled(_pkg);
    bridge = FakeNavBridge();
    c = ProviderContainer(overrides: [
      platformServiceProvider.overrideWithValue(platform),
      stockNavigationBridgeProvider.overrideWithValue(bridge),
    ]);
    for (final p in [appManagerProvider, stockNavigationProvider, appLauncherOpenProvider]) {
      c.listen(p, (_, _) {});
    }
    c.read(vehicleProvider.notifier).setConnected(true);
    c.read(vehicleProvider.notifier).setLocked(false);
  }

  tearDown(() => c.dispose());

  void open(FakeAsync async, NavScreen? screen) {
    c.read(stockNavigationProvider.notifier).open(screen);
    async.elapse(const Duration(seconds: 5));
  }

  test('binds, themes as the dash, then opens the screen picked', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      expect(c.read(stockNavigationProvider)?.name, 'Maps App');
      open(async, NavScreen.chargers);
      final dark = !c.read(activePaletteProvider).isLight;
      expect(bridge.calls, ['bind', dark ? 'theme:dark' : 'theme:light', 'open:HYPERCHARGER']);
      expect(platform.launched, isEmpty, reason: 'opened through the service, not its icon');
      expect(c.read(outsideAppProvider)?.id, stockNavigationId);
      expect(c.read(outsideAppProvider)?.usableWhileRiding, isTrue);
      expect((AnalyticsLogger.instance.recent('navigation', 'open').single['data'] as Map)['screen'], 'chargers');
      expect((AnalyticsLogger.instance.recent('navigation', 'bind').single['data'] as Map)['ok'], isTrue);
    });
  });

  test('a second open while bound does not bind again', () {
    fakeAsync((async) {
      setUp_();
      open(async, NavScreen.search);
      bridge.calls.clear();
      open(async, NavScreen.saved);
      expect(bridge.calls.where((x) => x == 'bind'), isEmpty);
      expect(bridge.calls.last, 'open:SAVED');
    });
  });

  test('the first open after a cold bind is asked again once', () {
    fakeAsync((async) {
      setUp_();
      bridge.opens.addAll([false, true]);
      open(async, NavScreen.search);
      expect(bridge.calls.where((x) => x == 'open:SEARCH').length, 2);
      final log = AnalyticsLogger.instance.recent('navigation', 'open').single['data'] as Map;
      expect(log['ok'], isTrue);
      expect(log['retried'], isTrue);
      expect(platform.launched, isEmpty);
    });
  });

  test('a warm open that fails is not retried, and the app is launched as an app', () {
    fakeAsync((async) {
      setUp_();
      open(async, NavScreen.search);
      bridge.calls.clear();
      bridge.opens.addAll([false, false]);
      open(async, NavScreen.recents);
      expect(bridge.calls.where((x) => x == 'open:RECENTS').length, 1);
      expect(platform.launched, [_pkg]);
    });
  });

  test('absent: launched exactly as before, nothing bound, absent logged once', () {
    fakeAsync((async) {
      setUp_();
      bridge.support = const NavSupport(installed: true, label: 'Maps App', package: _pkg, launchable: true, why: 'no_service_interface');
      c.read(stockNavigationProvider.notifier).probe();
      async.flushMicrotasks();
      c.read(stockNavigationProvider.notifier).probe();
      async.flushMicrotasks();
      expect(c.read(stockNavigationProvider)!.picks, isFalse);
      open(async, NavScreen.search);
      expect(bridge.calls, isEmpty);
      expect(platform.launched, [_pkg]);
      expect((AnalyticsLogger.instance.recent('navigation', 'absent').single['data'] as Map)['why'], 'no_service_interface');
    });
  });

  test('a bind that fails falls back to the plain launch', () {
    fakeAsync((async) {
      setUp_();
      bridge.bindOk = false;
      open(async, NavScreen.search);
      expect(bridge.calls, ['bind', 'unbind']);
      expect(platform.launched, [_pkg]);
      expect(c.read(stockNavigationProvider.notifier).bound, isFalse);
    });
  });

  test('the theme follows the dash while bound, and not after', () {
    fakeAsync((async) {
      setUp_();
      open(async, NavScreen.search);
      final wasLight = c.read(activePaletteProvider).isLight;
      bridge.calls.clear();
      c.read(themeProvider.notifier).setTheme(wasLight ? DashTheme.midnight : DashTheme.light);
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));
      expect(bridge.calls, [wasLight ? 'theme:dark' : 'theme:light']);
      bridge.handler!('exit');
      bridge.calls.clear();
      c.read(themeProvider.notifier).setTheme(wasLight ? DashTheme.light : DashTheme.midnight);
      async.elapse(const Duration(seconds: 1));
      expect(c.read(activePaletteProvider).isLight, wasLight);
      expect(bridge.calls, isEmpty);
    });
  });

  test('Exit brings the dash forward and lets the service go; the Home after it is the same press', () {
    fakeAsync((async) {
      setUp_();
      open(async, NavScreen.search);
      platform.callOrder.clear();
      bridge.calls.clear();
      bridge.handler!('exit');
      async.flushMicrotasks();
      bridge.handler!('home');
      async.flushMicrotasks();
      expect(platform.callOrder.where((x) => x == 'bringToFront').length, 1);
      expect(bridge.calls, ['unbind']);
      expect(c.read(stockNavigationProvider.notifier).bound, isFalse);
      final exits = [for (final e in AnalyticsLogger.instance.recent('navigation', 'exit')) e['data'] as Map];
      expect(exits.map((e) => e['button']), ['exit', 'home']);
      expect(exits.last['after_exit'], isTrue);
    });
  });

  test('Home alone brings the dash forward and unbinds', () {
    fakeAsync((async) {
      setUp_();
      open(async, NavScreen.search);
      platform.callOrder.clear();
      bridge.handler!('home');
      async.flushMicrotasks();
      expect(platform.callOrder, contains('bringToFront'));
      expect(bridge.calls.last, 'unbind');
    });
  });

  test('a binding that dies is forgotten, and the next open binds again', () {
    fakeAsync((async) {
      setUp_();
      open(async, NavScreen.search);
      bridge.handler!('died');
      expect(c.read(stockNavigationProvider.notifier).bound, isFalse);
      expect((AnalyticsLogger.instance.recent('navigation', 'unbound').single['data'] as Map)['why'], 'died');
      bridge.calls.clear();
      open(async, NavScreen.search);
      expect(bridge.calls.first, 'bind');
    });
  });

  test('the scooter locking lets the service go', () {
    fakeAsync((async) {
      setUp_();
      open(async, NavScreen.search);
      c.read(vehicleProvider.notifier).setLocked(true);
      async.flushMicrotasks();
      expect(bridge.calls.last, 'unbind');
      expect(c.read(stockNavigationProvider.notifier).bound, isFalse);
    });
  });

  test('not opened anew on the move', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(vehicleProvider.notifier).setSpeed(30);
      async.elapse(const Duration(seconds: 3));
      open(async, NavScreen.search);
      expect(bridge.calls, isEmpty);
      expect(platform.launched, isEmpty);
    });
  });

  test("Android's name, else Navigation", () {
    expect(const NavSupport(installed: true, label: ' ').name, 'Navigation');
    expect(NavSupport.fromMap({
      'installed': true,
      'label': 'X',
      'package': _pkg,
      'ok': true,
      'screens': ['SEARCH', 'FREE_ROAM', 'TPMS', 'GEOFENCE'],
    }).screens, [NavScreen.search, NavScreen.freeRide]);
  });
}
