import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/projection_nav.dart';
import 'package:opendash/state/stock_navigation.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/widgets/overlays/nav_bar.dart' show TurnKind;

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
    watches: ['state', 'progress'],
  );
  bool bindOk = true;

  /// What the app hands a callback the moment it gets it (its last press,
  /// its route's state), sent from inside [bind] as the app does.
  final onBind = <(String, Map<Object?, Object?>)>[];

  /// What each open answers, in turn; true once they run out.
  final opens = <bool>[];
  final calls = <String>[];
  void Function(String what, Map<Object?, Object?> data)? handler;

  void emit(String what, [Map<Object?, Object?> data = const {}]) => handler!(what, data);

  @override
  set onEvent(void Function(String what, Map<Object?, Object?> data)? h) => handler = h;

  @override
  Future<NavSupport> probe() async => support;

  @override
  Future<NavBind> bind() async {
    calls.add('bind');
    if (bindOk) {
      for (final (what, data) in onBind) {
        emit(what, data);
      }
    }
    return NavBind(bindOk, fresh: bindOk);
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
      expect(c.read(stockNavigationProvider)?.name, 'Ola Maps');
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

  test('a second tap while the rider is in it brings it back where it was: no bind, no screen', () {
    fakeAsync((async) {
      setUp_();
      open(async, NavScreen.search);
      expect(c.read(stockNavigationProvider.notifier).resumes, isTrue);
      bridge.calls.clear();
      open(async, NavScreen.saved);
      expect(bridge.calls.where((x) => x == 'bind'), isEmpty);
      expect(bridge.calls.where((x) => x.startsWith('open:')), isEmpty);
      expect(platform.launched, [_pkg]);
      expect((AnalyticsLogger.instance.recent('navigation', 'open').last['data'] as Map)['screen'], 'resume');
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

  test('an open that fails twice launches the app as an app', () {
    fakeAsync((async) {
      setUp_();
      bridge.opens.addAll([false, false]);
      open(async, NavScreen.recents);
      expect(bridge.calls.where((x) => x == 'open:RECENTS').length, 2);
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
      bridge.emit('exit');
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
      bridge.emit('exit');
      async.flushMicrotasks();
      bridge.emit('home');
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
      bridge.emit('home');
      async.flushMicrotasks();
      expect(platform.callOrder, contains('bringToFront'));
      expect(bridge.calls.last, 'unbind');
    });
  });

  test('a binding that dies is forgotten, and the next open binds again', () {
    fakeAsync((async) {
      setUp_();
      open(async, NavScreen.search);
      bridge.emit('died');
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

  test('named Ola Maps whatever Android calls it; screens and watches by name', () {
    expect(const NavSupport(installed: true, label: 'OlaEVNavigation').name, 'Ola Maps');
    expect(const NavSupport(installed: true, label: ' ').name, 'Ola Maps');
    expect(NavSupport.fromMap({'installed': true, 'watches': ['state', 'progress']}).watches, ['state', 'progress']);
    expect(NavSupport.fromMap({
      'installed': true,
      'label': 'X',
      'package': _pkg,
      'ok': true,
      'screens': ['SEARCH', 'FREE_ROAM', 'TPMS', 'GEOFENCE'],
    }).screens, [NavScreen.search, NavScreen.freeRide]);
  });

  group('the press the app hands a new callback (owner log 2026-12-24)', () {
    test('an Exit that comes with the bind is not the rider: the app opens, nothing is let go', () {
      fakeAsync((async) {
        setUp_();
        bridge.onBind.add(('exit', const {}));
        open(async, NavScreen.search);
        expect(bridge.calls, contains('open:SEARCH'));
        expect(bridge.calls, isNot(contains('unbind')));
        expect(c.read(stockNavigationProvider.notifier).bound, isTrue);
        expect(platform.callOrder, isNot(contains('bringToFront')));
        expect(AnalyticsLogger.instance.recent('navigation', 'exit'), isEmpty);
        expect((AnalyticsLogger.instance.recent('navigation', 'exit_ignored').single['data'] as Map)['why'], 'opening');
        expect((AnalyticsLogger.instance.recent('navigation', 'open').single['data'] as Map)['ok'], isTrue);
      });
    });

    test('an Exit just after the bind is ignored; one after the quiet is the rider', () {
      fakeAsync((async) {
        setUp_();
        c.read(stockNavigationProvider.notifier).open(NavScreen.search);
        // Past the open (and its wait for the route's state), inside the quiet.
        async.elapse(StockNavigation.stateSettle + const Duration(milliseconds: 400));
        expect(bridge.calls, contains('open:SEARCH'));
        bridge.emit('exit');
        async.flushMicrotasks();
        expect(c.read(stockNavigationProvider.notifier).bound, isTrue);
        expect((AnalyticsLogger.instance.recent('navigation', 'exit_ignored').single['data'] as Map)['why'], 'after_bind');
        async.elapse(StockNavigation.quietAfterBind);
        bridge.emit('exit');
        async.flushMicrotasks();
        expect(c.read(stockNavigationProvider.notifier).bound, isFalse);
        expect(AnalyticsLogger.instance.recent('navigation', 'exit'), hasLength(1));
      });
    });

    test('one press heard by every kept callback is one Exit', () {
      fakeAsync((async) {
        setUp_();
        open(async, NavScreen.search);
        platform.callOrder.clear();
        for (var i = 0; i < 4; i++) {
          bridge.emit('exit');
          async.elapse(const Duration(milliseconds: 5));
        }
        async.flushMicrotasks();
        expect(platform.callOrder.where((x) => x == 'bringToFront').length, 1);
        expect(AnalyticsLogger.instance.recent('navigation', 'exit'), hasLength(1));
        expect(bridge.calls.where((x) => x == 'unbind').length, 1);
        // A second press, later, is the rider's again.
        async.elapse(const Duration(seconds: 1));
        bridge.emit('exit');
        async.flushMicrotasks();
        expect(platform.callOrder.where((x) => x == 'bringToFront').length, 2);
      });
    });

    test('after Exit the next tap starts afresh: bind again, the screen picked', () {
      fakeAsync((async) {
        setUp_();
        open(async, NavScreen.search);
        bridge.emit('exit');
        async.flushMicrotasks();
        expect(c.read(stockNavigationProvider.notifier).resumes, isFalse);
        bridge.calls.clear();
        bridge.onBind.add(('exit', const {}));
        open(async, NavScreen.saved);
        expect(bridge.calls.first, 'bind');
        expect(bridge.calls, contains('open:SAVED'));
        expect(c.read(stockNavigationProvider.notifier).bound, isTrue);
      });
    });
  });

  group('a running route is kept', () {
    test('the picker\'s Open binds and launches: no screen asked for', () {
      fakeAsync((async) {
        setUp_();
        open(async, null);
        final dark = !c.read(activePaletteProvider).isLight;
        expect(bridge.calls, ['bind', dark ? 'theme:dark' : 'theme:light']);
        expect(platform.launched, [_pkg]);
        expect((AnalyticsLogger.instance.recent('navigation', 'open').single['data'] as Map)['screen'], 'app');
      });
    });

    test('a route the app hands over at the bind is never replaced by the screen picked', () {
      fakeAsync((async) {
        setUp_();
        bridge.onBind.add(('state', const {'state': 'TBT_STARTED'}));
        open(async, NavScreen.search);
        expect(bridge.calls.where((x) => x.startsWith('open:')), isEmpty);
        expect(platform.launched, [_pkg]);
        expect((AnalyticsLogger.instance.recent('navigation', 'open').single['data'] as Map)['screen'], 'route_kept');
      });
    });

    test('a route started: the tile resumes, Exit keeps the service, the route\'s end lets it go', () {
      fakeAsync((async) {
        setUp_();
        open(async, NavScreen.search);
        bridge.emit('state', const {'state': 'TBT_STARTED'});
        bridge.emit('exit');
        async.flushMicrotasks();
        final nav = c.read(stockNavigationProvider.notifier);
        expect(nav.bound, isTrue, reason: 'its turns stay on the bar');
        expect(nav.routeActive, isTrue);
        expect(nav.resumes, isTrue);
        bridge.calls.clear();
        platform.launched.clear();
        open(async, NavScreen.search);
        expect(bridge.calls.where((x) => x.startsWith('open:') || x == 'bind'), isEmpty);
        expect(platform.launched, [_pkg]);
        bridge.emit('exit');
        async.elapse(const Duration(seconds: 1));
        bridge.emit('state', const {'state': 'TBT_ENDED'});
        async.flushMicrotasks();
        expect(nav.bound, isFalse);
        expect(bridge.calls.last, 'unbind');
        expect((AnalyticsLogger.instance.recent('navigation', 'unbound').last['data'] as Map)['why'], 'route_end');
        expect(nav.resumes, isFalse);
      });
    });

    test('the route ending while the rider is in the app keeps the service', () {
      fakeAsync((async) {
        setUp_();
        open(async, NavScreen.search);
        bridge.emit('state', const {'state': 'TBT_STARTED'});
        bridge.emit('state', const {'state': 'TBT_ENDED'});
        async.flushMicrotasks();
        expect(c.read(stockNavigationProvider.notifier).bound, isTrue);
        expect(c.read(stockNavigationProvider.notifier).resumes, isTrue);
      });
    });

    test('brought back on the move, never opened anew on it', () {
      fakeAsync((async) {
        setUp_();
        open(async, NavScreen.search);
        bridge.emit('state', const {'state': 'TBT_STARTED'});
        c.read(vehicleProvider.notifier).setSpeed(30);
        async.elapse(const Duration(seconds: 3));
        platform.launched.clear();
        open(async, NavScreen.saved);
        expect(platform.launched, [_pkg]);
        expect(bridge.calls, isNot(contains('open:SAVED')));
      });
    });
  });

  group('turns on the dash', () {
    const progress = {
      'distance': '400 m',
      'icon': 'turn-right',
      'instruction': 'Turn right onto Somewhere Road',
      'time': '23 min',
      'total': '7.6 km',
    };

    test('the progress strings go to the bar as they are, the icon as a turn; the log has shapes only', () {
      fakeAsync((async) {
        setUp_();
        c.listen(dashNavProvider, (_, _) {});
        open(async, NavScreen.search);
        bridge.emit('state', const {'state': 'TBT_STARTED'});
        bridge.emit('progress', progress);
        bridge.emit('progress', {...progress, 'distance': '350 m'});
        final nav = c.read(dashNavProvider);
        expect(nav.source, NavSource.olaMaps);
        expect(nav.instruction, 'Turn right onto Somewhere Road');
        expect(nav.distance, '350 m');
        expect(nav.time, '23 min');
        expect(nav.total, '7.6 km');
        expect(nav.kind, TurnKind.right);
        final logs = AnalyticsLogger.instance.recent('navigation', 'progress');
        expect(logs, hasLength(1), reason: 'once per shape');
        final data = logs.single['data'] as Map;
        expect(data['present'], ['distance', 'icon', 'instruction', 'time', 'total']);
        expect((data['len'] as Map)['instruction'], 30);
        expect(data['icon'], 'right');
        final all = AnalyticsLogger.instance.recent('navigation').map((e) => e.toString()).join();
        for (final text in progress.values) {
          expect(all, isNot(contains(text)), reason: 'never the text');
        }
      });
    });

    test('an icon not known here leaves the bar to read the instruction', () {
      fakeAsync((async) {
        setUp_();
        c.listen(dashNavProvider, (_, _) {});
        open(async, NavScreen.search);
        bridge.emit('progress', {...progress, 'icon': 'enter-roundabout'});
        expect(c.read(dashNavProvider).kind, isNull);
        expect((AnalyticsLogger.instance.recent('navigation', 'progress').single['data'] as Map)['icon'], 'unknown');
      });
    });

    test('cleared when the route ends, the service goes or the scooter locks', () {
      fakeAsync((async) {
        setUp_();
        c.listen(dashNavProvider, (_, _) {});
        open(async, NavScreen.search);
        bridge.emit('state', const {'state': 'TBT_STARTED'});
        bridge.emit('progress', progress);
        expect(c.read(dashNavProvider).active, isTrue);
        bridge.emit('state', const {'state': 'TBT_ENDED'});
        expect(c.read(dashNavProvider).active, isFalse);
        expect((AnalyticsLogger.instance.recent('navigation', 'route_end').single['data'] as Map)['updates'], 1);

        bridge.emit('state', const {'state': 'TBT_STARTED'});
        bridge.emit('progress', progress);
        bridge.emit('died');
        expect(c.read(dashNavProvider).active, isFalse);

        open(async, NavScreen.search);
        bridge.emit('state', const {'state': 'TBT_STARTED'});
        bridge.emit('progress', progress);
        c.read(vehicleProvider.notifier).setLocked(true);
        async.flushMicrotasks();
        expect(c.read(dashNavProvider).active, isFalse);
      });
    });

    test('closed on the bar, it stays closed until the next route', () {
      fakeAsync((async) {
        setUp_();
        c.listen(dashNavProvider, (_, _) {});
        open(async, NavScreen.search);
        bridge.emit('state', const {'state': 'TBT_STARTED'});
        bridge.emit('progress', progress);
        c.read(olaMapsGuidanceProvider.notifier).dismiss();
        bridge.emit('progress', progress);
        expect(c.read(dashNavProvider).active, isFalse);
        bridge.emit('state', const {'state': 'TBT_ENDED'});
        bridge.emit('state', const {'state': 'TBT_STARTED'});
        bridge.emit('progress', progress);
        expect(c.read(dashNavProvider).active, isTrue);
      });
    });
  });
}
