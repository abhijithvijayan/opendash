import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/providers/vehicle_commands.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/app_surface.dart';
import 'package:opendash/state/apps_sheet_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/dash_island.dart';
import 'package:opendash/state/low_memory.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/state/island_guide.dart';
import 'package:opendash/state/range_readout.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/projection_link.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/safety_screen.dart';
import 'package:opendash/state/safety_watchdog.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/speed_over_read_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/state/backup_controls.dart';

/// The mock is never "HHMIS-backed", so its speed is always trusted; this
/// one can be told the feed went away.
class _Vehicle extends VehicleNotifier {
  void debugUntrusted() =>
      state = state.copyWith(hhmisBacked: true, hhmisConnected: false);
  /// Live and connected, but the speed reads 0 under a turning motor.
  void debugSpeedUntrusted() => state = state.copyWith(
    hhmisBacked: true,
    hhmisConnected: true,
    speed: 0,
    rpm: 400,
  );
  void debugVolume(int level) => state = state.copyWith(volume: level);
  void debugCall() => state = state.copyWith(callIncoming: true);

  int present = 0;
  @override
  void notePresent() => present++;
}

class _Bridge implements IslandBridge {
  final sets = <Map<String, Object?>>[];
  final hides = <String>[];
  int pings = 0;
  void Function(String method, Map<Object?, Object?> args)? _handler;

  @override
  set onEvent(
    void Function(String method, Map<Object?, Object?> args)? handler,
  ) => _handler = handler;
  @override
  void set(Map<String, Object?> model) => sets.add(model);
  @override
  void hide(String reason) => hides.add(reason);
  @override
  void ping() => pings++;
  final helperStates = <Map<String, Object?>>[];
  @override
  void helper(Map<String, Object?> state) => helperStates.add(state);

  void emit(String method, [Map<Object?, Object?> args = const {}]) =>
      _handler?.call(method, args);

  /// Kotlin confirming it drew the newest model.
  void confirm() => emit('shown', {'seq': sets.last['seq']});
}

List<Map<Object?, Object?>> _logged(String cat, String evt) => [
  for (final e in AnalyticsLogger.instance.recent(cat, evt)) e['data']! as Map,
];

Map<Object?, Object?>? _lockLine(Map<String, Object?> model) {
  final sub = model['sub'] as Map<Object?, Object?>?;
  // Not the first-time "Tap for more", nor the idle tuck's words.
  return '${sub?['text']}'.startsWith('Locking') ? sub : null;
}

/// The first idle tucks also say how to bring the island back: the hint
/// comes on top of the quiet time (audit 2026-12-12 I6).
Duration get _hintedTuck => DashIsland.tuckAfter + DashIsland.tuckHintFor - DashIsland.tuckWarning;

void main() {
  // These tests are about the beam key, a backup control that is off by default.
  setUp(() => BackupControls.debugInitial = {BackupControl.highBeam});
  tearDown(() => BackupControls.debugInitial = null);
  setUp(AnalyticsLogger.instance.resetForTest);

  final auto = appCatalog.firstWhere((a) => a.id == 'android-auto');

  void island(
    void Function(
      FakeAsync async,
      ProviderContainer c,
      _Bridge b,
      MockPlatformService platform,
      _Vehicle v,
    )
    body, {
    double overRead = 0,
  }) {
    fakeAsync((async) {
      final bridge = _Bridge();
      final platform = MockPlatformService()..setInstalled(auto.package)..setInstalled('app.organicmaps.web');
      final c = ProviderContainer(
        overrides: [
          platformServiceProvider.overrideWithValue(platform),
          islandBridgeProvider.overrideWithValue(bridge),
          vehicleProvider.overrideWith(_Vehicle.new),
          if (overRead > 0) speedOverReadProvider.overrideWith(() => _Learned(overRead)),
        ],
      );
      for (final p in [
        sessionProvider,
        toastProvider,
        appManagerProvider,
        mockAppProvider,
        safetyScreenProvider,
        safetyWatchdogProvider,
        dashIslandProvider,
      ]) {
        c.listen(p, (_, _) {});
      }
      final v = (c.read(vehicleProvider.notifier) as _Vehicle)
        ..setConnected(true)
        ..setLocked(false);
      body(async, c, bridge, platform, v);
      c.dispose();
    });
  }

  /// Opens [app] and puts OpenDash behind it, as the activity lifecycle does.
  void open(FakeAsync async, ProviderContainer c, CatalogApp app) {
    c.read(appManagerProvider.notifier).launch(app);
    async.flushMicrotasks();
    c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
    async.flushMicrotasks();
  }

  void ride(VehicleNotifier v, [int speed = 30]) {
    v.setVehicleState(VehicleState.riding);
    v.setSpeed(speed);
  }

  group('with OpenDash Helper', () {
    void helper(_Bridge b, {bool connected = true, bool a11y = true, int version = 3}) =>
        b.emit('helper', {'connected': connected, 'a11y': a11y, 'drawsIsland': connected && a11y, 'version': version, 'installed': 9});

    test('a version 4 helper never gets the sheet: its More key opens the panel, no overlay', () {
      island((async, c, b, platform, v) {
        final weather = appCatalog.firstWhere((a) => a.id == 'weather');
        platform.setInstalled(weather.package);
        helper(b, version: 4);
        open(async, c, weather);
        b.emit('tap', {'id': 'more'});
        expect(b.sets.last['state'], 'panel');
        expect(b.sets.map((s) => s['state']), isNot(contains('sheet')));
        expect(platform.overlayCalls, isEmpty);
        expect(b.sets.last.containsKey('pulls'), isFalse);
      });
    });

    test('a version 5 helper, or OpenDash\'s own window, is sent pulls', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        expect(b.sets.last.containsKey('pulls'), isTrue);
        helper(b, version: 5);
        expect(b.sets.last.containsKey('pulls'), isTrue);
        helper(b, version: 4);
        expect(b.sets.last.containsKey('pulls'), isFalse);
      });
    });

    test('the helper hears locked, moving, in front and the projection apps, whether or not the island is up', () {
      island((async, c, b, platform, v) {
        helper(b);
        final first = b.helperStates.last;
        expect(first['locked'], isFalse);
        expect(first['moving'], isFalse);
        expect(first['projection'], containsAll([auto.package, 'com.shihab.diplay']));
        expect(first['projection'], isNot(contains('com.android.settings')));
        ride(v, 30);
        async.flushMicrotasks();
        expect(b.helperStates.last['moving'], isTrue);
        final sent = b.helperStates.length;
        v.setSpeed(31);
        async.flushMicrotasks();
        expect(b.helperStates.length, sent, reason: 'only a change the helper uses is sent');
      });
    });

    test('over another app the island and helper follow the selected palette while charging', () {
      island((async, c, b, platform, v) {
        final styles = c.read(themeProvider.notifier);
        styles.setTheme(DashTheme.light, toast: false);
        v.setCharging(true);
        expect(c.read(shownThemeProvider).isLight, isTrue, reason: 'the charging screen follows the rider\'s style');
        open(async, c, auto);
        expect(b.sets.last['light'], isTrue);
        expect(b.helperStates.last['light'], isTrue);

        styles.setTheme(DashTheme.carbonGt, toast: false);
        async.elapse(Duration.zero);
        expect(b.sets.last['light'], isFalse);
        expect(b.helperStates.last['light'], isFalse);
      });
    });

    test('with a version 2 helper OpenDash draws the panel and keeps its own controls', () {
      island((async, c, b, platform, v) {
        b.emit('helper', {'connected': true, 'a11y': true, 'version': 2, 'installed': 8, 'drawsIsland': false});
        open(async, c, auto);
        expect(b.sets.last['ghost'], isFalse);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'panel');
        expect(b.sets.last['wayBack'], isTrue);
      });
    });

    test('the expanded panel keeps Dashboard when the helper row disappears', () {
      island((async, c, b, platform, v) {
        helper(b);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'panel');
        expect(b.sets.last['wayBack'], isTrue);
        expect(b.sets.last['navBack'], isTrue);
      });
    });

    test('without the helper\'s service on, the island keeps its own way back', () {
      island((async, c, b, platform, v) {
        helper(b, a11y: false);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['wayBack'], isTrue);
        expect(b.sets.last['navBack'], isTrue);
      });
    });

    test('over a parked app the navigation row stays visible until More opens the panel', () {
      island((async, c, b, platform, v) {
        final weather = appCatalog.firstWhere((a) => a.id == 'weather');
        platform.setInstalled(weather.package);
        helper(b);
        open(async, c, weather);
        expect(b.sets.last['state'], 'controls');
        expect(b.sets.last['ghost'], isTrue);
        expect(b.sets.last['expandable'], isTrue);
        expect(_logged('island', 'reveal'), isEmpty);
        b.emit('tap', {'id': 'more'});
        expect(b.sets.last['state'], 'panel');
        expect(b.sets.last['ghost'], isFalse);
        expect(_logged('ui', 'tap').last, {'target': 'island-expand', 'from': 'helper_more'});
      });
    });

    test('a ride app keeps its island and needs no More', () {
      island((async, c, b, platform, v) {
        helper(b);
        open(async, c, auto);
        expect(b.sets.last['ghost'], isFalse);
        expect(b.sets.last['expandable'], isFalse);
      });
    });

    test('over Android\'s own screens More opens the panel; it is not the way back', () {
      island((async, c, b, platform, v) {
        platform.sdk = '33';
        platform.notificationAccess = false;
        helper(b);
        c.read(appManagerProvider.notifier).launch(auto);
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        async.flushMicrotasks();
        expect(c.read(outsideAppProvider)?.id, 'system-notification_access');
        expect(b.sets.last['state'], 'controls');
        expect(b.sets.last['pill'], isTrue);
        expect(b.sets.last['expandable'], isTrue);
        b.emit('tap', {'id': 'more'});
        expect(b.sets.last['state'], 'panel');
        expect(b.sets.last['pill'], isNot(isTrue));
        expect(c.read(outsideAppProvider)?.id, 'system-notification_access', reason: 'still on Android\'s page');
      });
    });

    test('over the stock dashboard there is nothing to expand', () {
      island((async, c, b, platform, v) {
        helper(b);
        c.read(appManagerProvider.notifier).trackOutsideStock();
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        expect(b.sets.last['expandable'], isFalse);
      });
    });

    test('More does nothing on the move', () {
      island((async, c, b, platform, v) {
        final weather = appCatalog.firstWhere((a) => a.id == 'weather');
        platform.setInstalled(weather.package);
        helper(b);
        open(async, c, weather);
        async.elapse(DashIsland.panelAutoClose);
        ride(v);
        async.flushMicrotasks();
        b.emit('tap', {'id': 'more'});
        expect(b.sets.last['state'], isNot('panel'));
      });
    });

    test('a ride app, or any app on the move, is not opened for the rider', () {
      island((async, c, b, platform, v) {
        helper(b);
        open(async, c, auto);
        expect(b.sets.last['state'], 'compact');
        final weather = appCatalog.firstWhere((a) => a.id == 'weather');
        platform.setInstalled(weather.package);
        ride(v);
        async.flushMicrotasks();
        open(async, c, weather);
        expect(b.sets.last['state'], isNot('panel'));
        expect(_logged('island', 'reveal'), isEmpty);
      });
    });

    test('over the stock dashboard the pill draws nothing but its window stays', () {
      island((async, c, b, platform, v) {
        helper(b);
        c.read(appManagerProvider.notifier).trackOutsideStock();
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        expect(b.sets.last['pill'], isTrue);
        expect(b.sets.last['ghost'], isTrue);
        expect(b.hides, isNot(contains('helper')));
      });
    });

    test('Dashboard stays available across helper disconnect', () {
      island((async, c, b, platform, v) {
        helper(b);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['wayBack'], isTrue);
        helper(b, connected: false);
        expect(b.sets.last['wayBack'], isTrue);
        expect(_logged('helper', 'state').last['connected'], isFalse);
      });
    });
  });

  group('when it shows', () {
    test(
      'it shows over an app once OpenDash is behind it, and not the pill',
      () {
        island((async, c, b, platform, v) {
          ride(v, 47);
          c.read(appManagerProvider.notifier).launch(auto);
          async.flushMicrotasks();
          expect(b.sets, isEmpty, reason: 'OpenDash is still in front');
          c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
          expect(b.sets.last['state'], 'compact');
          expect(b.sets.last['speed'], '47');
          expect(b.sets.last['app'], auto.id);
        });
      },
    );

    test('phones are told the island\'s speed until the over-read is learned, true speed after, the island unchanged', () {
      // Baseline (2026-12-24): the snapshot sent to OpenDash Auto / Play
      // carried the speedometer reading, the island's number.
      island((async, c, b, platform, v) {
        ride(v, 44);
        open(async, c, auto);
        expect(b.sets.last['speed'], '44');
        expect(c.read(projectionSnapshotProvider)[ProjectionKeys.speedKmh], 44.0);
      });
      island((async, c, b, platform, v) {
        ride(v, 44);
        open(async, c, auto);
        expect(b.sets.last['speed'], '44', reason: 'the dash keeps the speedometer reading');
        expect(c.read(projectionSnapshotProvider)[ProjectionKeys.speedKmh], 40.0);
      }, overRead: 1.10);
    });

    for (final helperConnected in [false, true]) {
      test('Diagnostics shows a parked tab and ride speed with helper connected=$helperConnected', () {
        island((async, c, b, platform, v) {
          b.emit('helper', {'drawsIsland': helperConnected, 'connected': helperConnected, 'a11y': helperConnected});
          final diagnostics = c.read(diagnosticsOpenProvider.notifier);
          void expectIsland({required bool tucked, required String speed}) {
            async.flushMicrotasks();
            final model = b.sets.last;
            expect(model['app'], 'diagnostics-ride');
            expect(model['over_self'], isTrue);
            expect(model['state'], tucked ? 'tucked' : 'compact');
            expect(model['ghost'], isFalse);
            expect(model['tucked'], tucked);
            expect(model['speed'], speed);
          }

          diagnostics.open();
          expectIsland(tucked: true, speed: 'P');
          ride(v, 42);
          expectIsland(tucked: false, speed: '42');
          v.setSpeed(0);
          v.setVehicleState(VehicleState.parked);
          expectIsland(tucked: true, speed: 'P');
          b.emit('tap', {'id': 'untuck'});
          expectIsland(tucked: false, speed: 'P');
          diagnostics.close();
          async.flushMicrotasks();
          expect(b.hides.last, 'no_app');
          diagnostics.open();
          expectIsland(tucked: true, speed: 'P');
          ride(v, 18);
          expectIsland(tucked: false, speed: '18');
        });
      });
    }

    for (final moving in [false, true]) {
      test('Dashboard leaves Diagnostics and its parent Settings, moving=$moving', () {
        island((async, c, b, platform, v) {
          c.read(settingsScreenOpenProvider.notifier).open();
          c.read(diagnosticsOpenProvider.notifier).open();
          if (moving) {
            ride(v);
          } else {
            b.emit('tap', {'id': 'untuck'});
          }
          b.emit('tap', {'id': 'row'});
          expect(b.sets.last['state'], 'panel');
          expect(b.sets.last['wayBack'], isTrue);
          expect(b.sets.last['navBack'], isFalse);
          b.emit('tap', {'id': 'back'});
          expect(c.read(diagnosticsOpenProvider), isFalse);
          expect(c.read(settingsScreenOpenProvider), isFalse);
          expect(c.read(dashIslandProvider), isNull);
        });
      });
    }

    for (final helperRow in [true, false]) {
      test('Dashboard clears Diagnostics left underneath an external app, helperRow=$helperRow', () {
        island((async, c, b, platform, v) {
          c.read(settingsScreenOpenProvider.notifier).open();
          c.read(diagnosticsOpenProvider.notifier).open();
          c.read(outsideAppProvider.notifier).set(auto);
          c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
          if (helperRow) {
            b.emit('dashboard');
          } else {
            b.emit('tap', {'id': 'row'});
            b.emit('tap', {'id': 'back'});
          }
          expect(c.read(diagnosticsOpenProvider), isFalse);
          expect(c.read(settingsScreenOpenProvider), isFalse);
        });
      });
    }

    test('Maps stays in front while riding, with the island over it', () {
      island((async, c, b, platform, v) {
        final maps = appCatalog.firstWhere((a) => a.id == 'maps');
        open(async, c, maps);
        expect(c.read(outsideAppProvider)?.id, 'maps');
        ride(v, 38);
        async.flushMicrotasks();
        expect(
          c.read(outsideAppProvider)?.id,
          'maps',
          reason: 'starting to ride must not force-close navigation',
        );
        expect(platform.broughtToFront, 0);
        expect(b.sets.last['app'], 'maps');
        expect(b.sets.last['speed'], '38');
      });
    });

    test('over the stock dashboard it is only the way back: there is no data to show', () {
      island((async, c, b, platform, v) {
        ride(v, 40);
        c.read(appManagerProvider.notifier).trackOutsideStock();
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        expect(b.sets.last['pill'], isTrue);
        expect(b.sets.last.containsKey('speed'), isFalse);
        b.confirm();
        expect(c.read(promptSurfaceVisibleProvider), isFalse);
        b.emit('tap', {'id': 'row'});
        async.flushMicrotasks();
        expect(platform.broughtToFront, 1);
      });
    });

    test('opening an app from Apps closes Apps, so coming back lands on the dashboard', () {
      island((async, c, b, platform, v) {
        c.listen(appLauncherOpenProvider, (_, _) {});
        c.read(appLauncherOpenProvider.notifier).open();
        expect(c.read(appLauncherOpenProvider), isTrue);
        open(async, c, auto);
        expect(c.read(appLauncherOpenProvider), isFalse);
      });
    });

    test('it goes when OpenDash comes back to the front', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
        expect(c.read(dashIslandProvider), isNull);
        expect(b.hides.last, 'foreground');
      });
    });

    test('the idle-lock clock hears the rider from Kotlin\'s background sender, and from the return', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('present');
        expect(v.present, 1);
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
        expect(b.hides.last, 'foreground');
        expect(v.present, 2, reason: 'back on the dashboard: the minute starts here');
      });
    });

    // 2026-11-30: Weather from the shortcut key, island 3.5-4 s late:
    // Android stops OpenDash only once the new app's main thread is idle.
    group('covered: OpenDash stopped being the top activity', () {
      test('right after OpenDash launched an app, the island shows at once', () {
        island((async, c, b, platform, v) {
          c.read(appManagerProvider.notifier).launch(auto);
          async.flushMicrotasks();
          expect(b.sets, isEmpty);
          b.emit('covered', {'on': true});
          expect(c.read(ownScreenVisibleProvider), isFalse);
          expect(b.sets.last['state'], 'compact');
          expect(b.sets.last['app'], auto.id);
          expect(_logged('app', 'covered').single, {'by': auto.id});
        });
      });

      test('reported before Dart has heard the launch answer, it still counts once the app is known', () {
        island((async, c, b, platform, v) {
          b.emit('covered', {'on': true});
          expect(c.read(ownScreenVisibleProvider), isTrue);
          c.read(appManagerProvider.notifier).launch(auto);
          async.flushMicrotasks();
          expect(c.read(ownScreenVisibleProvider), isFalse);
          expect(b.sets.last['app'], auto.id);
        });
      });

      test('not for a pause OpenDash did not cause: a system dialog, the shade', () {
        island((async, c, b, platform, v) {
          b.emit('covered', {'on': true});
          async.flushMicrotasks();
          expect(c.read(ownScreenVisibleProvider), isTrue);
          expect(b.sets, isEmpty);
          expect(_logged('app', 'covered'), isEmpty);
        });
      });

      test('top again: the dashboard is back and the island goes', () {
        island((async, c, b, platform, v) {
          c.read(appManagerProvider.notifier).launch(auto);
          async.flushMicrotasks();
          b.emit('covered', {'on': true});
          b.emit('covered', {'on': false});
          expect(c.read(ownScreenVisibleProvider), isTrue);
          expect(c.read(dashIslandProvider), isNull);
          expect(b.hides.last, 'foreground');
        });
      });
    });

    test('it goes for an emergency screen', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        v.setAccident(true);
        async.elapse(const Duration(seconds: 2));
        expect(c.read(dashIslandProvider), isNull);
        expect(b.hides.last, 'safety_screen');
        expect(platform.broughtToFront, 1);
      });
    });
  });

  group('lock', () {
    test('locking behind an app removes the island and brings the lock screen forward', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.confirm();
        v.setLocked(true);
        async.flushMicrotasks();
        expect(c.read(dashIslandProvider), isNull);
        expect(b.hides.last, 'locked');
        async.elapse(AppManagerNotifier.lockSettle);
        expect(_logged('apps', 'lock_return').single, {'id': auto.id});
        expect(platform.broughtToFront, 1);
        expect(c.read(promptSurfaceVisibleProvider), isFalse);
      });
    });

    // The vehicle state read LOCK for 20-200 ms, head unit powered, three
    // times in a minute over NewPipe (owner's log, 2026-12-22).
    test('a lock that comes straight back leaves the app in front', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.confirm();
        v.setLocked(true);
        async.elapse(const Duration(milliseconds: 200));
        v.setLocked(false);
        async.elapse(AppManagerNotifier.lockSettle * 3);
        expect(_logged('apps', 'lock_return'), isEmpty);
        expect(platform.broughtToFront, 0);
      });
    });

    test('no model is sent and no tap is taken while locked', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        v.setLocked(true);
        async.flushMicrotasks();
        final sent = b.sets.length;
        v.setSpeed(12);
        v.setHighBeam(true);
        b.emit('tap', {'id': 'hazard'});
        b.emit('tap', {'id': 'trunk'});
        async.flushMicrotasks();
        expect(b.sets.length, sent);
        expect(c.read(vehicleProvider).hazard, isFalse);
      });
    });
  });

  group('compact and controls content', () {
    test('parked shows P and the range', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        open(async, c, auto);
        expect(b.sets.last['speed'], 'P');
        expect(b.sets.last['note'], '${c.read(rangeReadoutProvider).shownKm} km');
      });
    });

    test('the range is the dashboard figure, in the unit the rider chose', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        c.read(useMilesProvider.notifier).set(true);
        open(async, c, auto);
        expect(b.sets.last['note'], '${toDisplayDistance(c.read(rangeReadoutProvider).shownKm!, true)} mi');
      });
    });

    // From a rider: "we don't know what mode the scooter is in".
    test('the drive mode is on the row in words while under way, and not when parked', () {
      island((async, c, b, platform, v) {
        ride(v, 40);
        open(async, c, auto);
        v.setDriveMode(DriveMode.sport);
        async.flushMicrotasks();
        expect(b.sets.last['mode'], 'SPORT');
        v.setDriveMode(DriveMode.eco);
        async.flushMicrotasks();
        expect(b.sets.last['mode'], 'ECO');
        v.setSpeed(0);
        v.setVehicleState(VehicleState.parked);
        async.flushMicrotasks();
        expect(b.sets.last['mode'], '');
      });
    });

    test('untrusted data is dashes and a notice, never a number', () {
      island((async, c, b, platform, v) {
        ride(v, 40);
        open(async, c, auto);
        v.setTurnLeft(true);
        v.setHighBeam(true);
        v.debugUntrusted();
        async.flushMicrotasks();
        expect(c.read(vehicleProvider).speedTrusted, isFalse);
        final m = b.sets.last;
        expect(m['speed'], '––');
        expect(m['soc'], isNull);
        expect(m['note'], 'Data not live');
        expect(m['left'], isFalse);
        expect(m['highBeam'], isFalse);
      });
    });

    // A rider's island (2026-11-30) said "Data not live" at 10 km/h and drew
    // no indicators: the speed failed one scooter's rpm check, not the data.
    test('a speed the rpm does not back is dashes, but the data is live: tell-tales show, no notice', () {
      island((async, c, b, platform, v) {
        ride(v, 40);
        open(async, c, auto);
        b.confirm();
        v.setTurnLeft(true);
        v.setHighBeam(true);
        v.setTrunkOpen(true);
        v.debugSpeedUntrusted();
        async.flushMicrotasks();
        final data = c.read(vehicleProvider);
        expect(data.speedUntrustedReason, 'speed_rpm_mismatch');
        expect(DashIsland.dataLive(data), isTrue);
        var m = b.sets.last;
        expect(m['speed'], '––');
        expect(m['unit'], '');
        expect(m['note'], isNot('Data not live'));
        expect(m['left'], isTrue);
        expect(m['right'], isFalse);
        expect(m['highBeam'], isTrue);
        expect(m['moving'], isTrue, reason: 'the lock-out still counts an unproven speed as moving');
        expect(m['trunk'], isFalse);
        v.toggleHazard();
        async.flushMicrotasks();
        m = b.sets.last;
        expect(m['left'], isTrue);
        expect(m['right'], isTrue);
        b.emit('tap', {'id': 'row'});
        async.flushMicrotasks();
        expect(platform.broughtToFront, 0, reason: 'the data is live: the row opens the panel');
        expect(b.sets.last['state'], 'panel');
      });
    });

    // "Data not live" on the island and nothing to do about it from
    // there. OpenDash mends its link only when in front.
    test('with the data not live, a tap on the island is the way back, not the panel', () {
      island((async, c, b, platform, v) {
        ride(v, 40);
        open(async, c, auto);
        b.confirm();
        v.debugUntrusted();
        async.flushMicrotasks();
        b.emit('tap', {'id': 'row'});
        async.flushMicrotasks();
        expect(platform.broughtToFront, 1);
        expect(b.sets.any((m) => m['state'] == 'panel'), isFalse);
      });
    });

    test('a field the island does not draw sends nothing', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        final sent = b.sets.length;
        for (var i = 0; i < 100; i++) {
          v.setMotorTemp(40 + i % 20);
        }
        async.flushMicrotasks();
        expect(b.sets.length, sent);
        v.setSpeed(31);
        expect(b.sets.length, sent + 1);
      });
    });

    for (final reason in DashIsland.removedByKotlin) {
      test('removed by Kotlin ($reason), the same model goes out again at the next keep-alive', () {
        island((async, c, b, platform, v) {
          ride(v);
          open(async, c, auto);
          async.elapse(const Duration(seconds: 2));
          final sent = b.sets.length;
          final last = b.sets.last;
          b.emit('hidden', {'reason': reason});
          expect(c.read(dashIslandProvider), isNull);
          async.elapse(DashIsland.keepAliveEvery);
          expect(b.sets.length, sent + 1);
          expect(b.sets.last['state'], last['state']);
          expect(c.read(dashIslandProvider), isNotNull);
          async.elapse(const Duration(seconds: 3));
          expect(b.sets.length, sent + 1, reason: 'once, not at every keep-alive');
        });
      });
    }

    test('a removal Kotlin reports for a reason of its own (no permission) is not retried', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        final sent = b.sets.length;
        b.emit('hidden', {'reason': 'no_permission'});
        async.elapse(const Duration(seconds: 3));
        // Only the idle tuck's own count, which carries its deadline.
        expect(b.sets.skip(sent).where((m) => m['ends_at'] == null), isEmpty);
      });
    });

    test('a keep-alive goes out every second while it is up', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        async.elapse(const Duration(seconds: 3));
        expect(b.pings, 3);
      });
    });
  });

  group('pulls', () {
    final weather = appCatalog.firstWhere((a) => a.id == 'weather');
    void helper5(_Bridge b) =>
        b.emit('helper', {'connected': true, 'a11y': true, 'drawsIsland': true, 'version': 5, 'installed': 15});

    test('pull down opens the panel, pull up closes it, a second pull up tucks', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        expect(b.sets.last['state'], 'compact');
        expect(b.sets.last['pulls'], isTrue);
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        expect(b.sets.last['state'], 'panel');
        b.emit('gesture', {'kind': 'pull_up', 'up': 2});
        expect(b.sets.last['state'], 'compact');
        b.emit('gesture', {'kind': 'pull_up', 'up': 3});
        expect(b.sets.last['state'], 'tucked');
        expect(_logged('island', 'gesture').last, {'kind': 'pull_up', 'from': 'compact', 'to': 'tucked', 'bottom': false});
      });
    });

    test('a tab tucked to the bottom comes back on a pull up, and only that way', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        async.elapse(_hintedTuck + const Duration(milliseconds: 10));
        expect(b.sets.last['state'], 'tucked');
        b.emit('gesture', {'kind': 'pull_down', 'up': 1, 'edge': 'bottom'});
        expect(b.sets.last['state'], 'tucked', reason: 'down runs into the bottom edge');
        b.emit('gesture', {'kind': 'pull_up', 'up': 2, 'edge': 'bottom'});
        expect(b.sets.last['state'], 'compact');
        expect(_logged('island', 'gesture').last, {'kind': 'pull_down', 'from': 'tucked', 'to': 'compact', 'bottom': true},
            reason: 'logged as the pull away from the edge');
      });
    });

    test('at the bottom every pull is mirrored: up opens the panel, down closes it, a second down tucks', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('edge', {'edge': 'bottom'});
        b.emit('gesture', {'kind': 'pull_down', 'up': 1, 'edge': 'bottom'});
        expect(b.sets.last['state'], 'tucked', reason: 'down is toward the bottom edge: it tucks');
        b.emit('gesture', {'kind': 'pull_up', 'up': 2, 'edge': 'bottom'});
        expect(b.sets.last['state'], 'compact');
        b.emit('gesture', {'kind': 'pull_up', 'up': 3, 'edge': 'bottom'});
        expect(b.sets.last['state'], 'panel');
        b.emit('gesture', {'kind': 'pull_down', 'up': 4, 'edge': 'bottom'});
        expect(b.sets.last['state'], 'compact');
        b.emit('gesture', {'kind': 'pull_down', 'up': 5, 'edge': 'bottom'});
        expect(b.sets.last['state'], 'tucked');
      });
    });

    test('moved back to the top, pulls are the top\'s again', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('gesture', {'kind': 'pull_up', 'up': 1, 'edge': 'bottom'});
        expect(b.sets.last['state'], 'panel');
        b.emit('gesture', {'kind': 'pull_up', 'up': 2, 'edge': 'top'});
        expect(b.sets.last['state'], 'compact');
      });
    });

    test('a pull from the helper reaches Dart as a gesture', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        expect(b.sets.last['state'], 'panel');
      });
    });

    test('the nav row tucks on a pull up', () {
      island((async, c, b, platform, v) {
        platform.setInstalled(weather.package);
        helper5(b);
        open(async, c, weather);
        expect(b.sets.last['state'], 'controls');
        expect(b.sets.last['pulls'], isTrue);
        b.emit('gesture', {'kind': 'pull_up', 'up': 1});
        expect(b.sets.last['state'], 'tucked');
      });
    });

    test('pulls are ignored on the move', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        ride(v);
        async.flushMicrotasks();
        expect(b.sets.last['pulls'], isFalse);
        final before = b.sets.length;
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        expect(b.sets.length, before);
        expect(_logged('island', 'gesture').last, {'kind': 'pull_down', 'from': 'compact', 'to': 'ignored', 'why': 'moving', 'bottom': false});
      });
    });

    test('pulls never act on an island holding an alert', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        v.setNotice(const VehicleNotice(189, 'Time to charge', 'Confirm to ride on', AlertPriority.warning,
            action: AlertAction.ackLowBattery));
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'attention');
        expect(b.sets.last['pulls'], isFalse);
        b.emit('gesture', {'kind': 'pull_up', 'up': 1});
        expect(b.sets.last['state'], 'attention');
        expect(_logged('island', 'gesture').last['why'], 'held');
      });
    });

    test('no pulls during an idle-lock countdown', () {
      island((async, c, b, platform, v) {
        AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
        addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
        v.setVehicleState(VehicleState.parked);
        v.setSideStand(true);
        platform.frontPackage = auto.package;
        open(async, c, auto);
        async.elapse(const Duration(seconds: 5));
        b.emit('outside', {});
        async.elapse(AidlVehicleNotifier.idleLockAfter - AidlVehicleNotifier.idleLockWarning + const Duration(seconds: 1));
        expect(_lockLine(b.sets.last)!['text'], startsWith('Locking in '));
        expect(b.sets.last['pulls'], isFalse);
      });
    });

    test('no pulls while data is not live', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        v.debugUntrusted();
        async.flushMicrotasks();
        expect(b.sets.last['pulls'], isFalse);
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        expect(_logged('island', 'gesture').last['why'], 'not_live');
      });
    });

    test('the open panel offers Apps and no recent-app chips (2026-12-06: the keys were cut off)', () {
      island((async, c, b, platform, v) {
        final brave = appCatalog.firstWhere((a) => a.id == 'brave');
        final newpipe = appCatalog.firstWhere((a) => a.id == 'newpipe');
        for (final a in [weather, brave, newpipe]) {
          platform.setInstalled(a.package);
        }
        platform.recent = RecentRead(apps: [
          RecentApp(weather.package, 30),
          RecentApp(brave.package, 20),
          const RecentApp('org.videolan.vlc', 15),
          RecentApp(newpipe.package, 10),
        ]);
        platform.frontPackage = auto.package;
        open(async, c, auto);
        async.elapse(const Duration(seconds: 3));
        b.emit('tap', {'id': 'row'});
        async.flushMicrotasks();
        expect(b.sets.last['allApps'], isTrue);
        final ids = [for (final a in b.sets.last['apps']! as List) (a as Map)['id']];
        expect(ids, isEmpty, reason: 'recent apps are on the Apps sheet\'s Recent row');
      });
    });

    test('a pull down on the open panel goes to All apps', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        b.emit('gesture', {'kind': 'pull_down', 'up': 2});
        async.flushMicrotasks();
        expect(platform.overlayCalls, ['open']);
        expect(_logged('ui', 'tap').last, {'target': 'island-all-apps', 'from': 'pull'});
      });
    });

    test('no All apps on the move', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        ride(v);
        async.flushMicrotasks();
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'panel');
        expect(b.sets.last['allApps'], isFalse);
        b.emit('tap', {'id': 'allApps'});
        expect(c.read(appLauncherOpenProvider), isFalse);
      });
    });

    test('hold is logged and changes nothing', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('gesture', {'kind': 'hold', 'up': 1});
        expect(b.sets.last['state'], 'compact');
        expect(_logged('island', 'gesture').last['kind'], 'hold');
      });
    });

    test('a pull down on the tab brings the island back', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        async.elapse(_hintedTuck + const Duration(milliseconds: 10));
        expect(b.sets.last['state'], 'tucked');
        expect(b.sets.last['pulls'], isTrue);
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        expect(b.sets.last['state'], 'compact');
        expect(_logged('island', 'gesture').last, {'kind': 'pull_down', 'from': 'tucked', 'to': 'compact', 'bottom': false});
      });
    });

    test('a pull up on the tab does nothing', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        async.elapse(_hintedTuck + const Duration(milliseconds: 10));
        b.emit('gesture', {'kind': 'pull_up', 'up': 1});
        expect(b.sets.last['state'], 'tucked');
      });
    });

    test('over Android\'s own screens the row never tucks idle, and a pull there acts on nothing', () {
      island((async, c, b, platform, v) {
        platform.sdk = '33';
        platform.notificationAccess = false;
        helper5(b);
        c.read(appManagerProvider.notifier).launch(auto);
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'controls');
        // The row is the only way back there (audit 2026-12-12 I6).
        async.elapse(_hintedTuck * 3);
        expect(b.sets.last['state'], 'controls');
        expect(b.sets.last['tucking'], isFalse);
        expect(b.sets.last['pulls'], isFalse);
        b.emit('gesture', {'kind': 'pull_up', 'up': 1});
        expect(b.sets.last['state'], 'controls');
      });
    });
  });

  group('the Apps sheet over apps', () {
    final weather = appCatalog.firstWhere((a) => a.id == 'weather');
    void helper5(_Bridge b) =>
        b.emit('helper', {'connected': true, 'a11y': true, 'drawsIsland': true, 'version': 5, 'installed': 15});

    test('a second pull down over a ride app opens the sheet; Close shrinks it back to the panel', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        b.emit('gesture', {'kind': 'pull_down', 'up': 2});
        async.flushMicrotasks();
        expect(platform.overlayCalls, ['open']);
        expect(c.read(overlaySheetProvider), SheetOrigin.island);
        expect(b.sets.last['state'], 'sheet');
        expect(b.sets.last['pulls'], isFalse);
        c.read(overlaySheetProvider.notifier).close('close');
        async.flushMicrotasks();
        expect(platform.overlayCalls, ['open', 'close']);
        expect(b.sets.last['state'], 'panel');
      });
    });

    test('Apps on the nav row opens the sheet and Close returns to the row', () {
      island((async, c, b, platform, v) {
        platform.setInstalled(weather.package);
        helper5(b);
        open(async, c, weather);
        expect(b.sets.last['state'], 'controls');
        b.emit('tap', {'id': 'more'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), SheetOrigin.nav);
        expect(b.sets.last['state'], 'sheet');
        c.read(overlaySheetProvider.notifier).close('close');
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'controls');
      });
    });

    test('the row\'s Apps key, sent as more or as apps, opens the sheet', () {
      island((async, c, b, platform, v) {
        platform.setInstalled(weather.package);
        helper5(b);
        open(async, c, weather);
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), SheetOrigin.nav);
        expect(_logged('ui', 'tap').last, {'target': 'island-all-apps', 'from': 'helper_apps'});
      });
    });

    test('over Android\'s own page the Apps key brings the dash forward with the sheet on it', () {
      island((async, c, b, platform, v) {
        platform.sdk = '33';
        platform.notificationAccess = false;
        helper5(b);
        c.listen(appLauncherOpenProvider, (_, _) {});
        c.read(appManagerProvider.notifier).launch(auto);
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        async.flushMicrotasks();
        expect(c.read(outsideAppProvider)?.id, 'system-notification_access');
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull, reason: 'Settings hides app overlays: never drawn over it');
        expect(c.read(appLauncherOpenProvider), isTrue);
        expect(_logged('ui', 'tap').last, {'target': 'island-all-apps', 'from': 'helper_apps', 'over': 'android_page'});
      });
    });

    // Android 10 hides app overlays over some Settings pages only: there the
    // sheet opens, and goes to the dash if nobody touches it (owner, 2026-12-12).
    test('on Android 10 Apps over a Settings page opens the sheet there, handed to the dash after 4 s untouched', () {
      island((async, c, b, platform, v) {
        platform.sdk = '29';
        platform.notificationAccess = false;
        helper5(b);
        c.listen(appLauncherOpenProvider, (_, _) {});
        c.read(appManagerProvider.notifier).launch(auto);
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        async.flushMicrotasks();
        expect(c.read(outsideAppProvider)?.id, 'system-notification_access');
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), SheetOrigin.nav);
        expect(_logged('ui', 'tap').last, {'target': 'island-all-apps', 'from': 'helper_apps', 'over': 'settings'});
        async.elapse(OverlaySheet.unseenOverAndroidAfter);
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull);
        expect(c.read(appLauncherOpenProvider), isFalse, reason: 'closed where the rider was, no jump to the dashboard');
        // Asked again over the same page: it may be hidden there, Apps opens on the dash.
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull);
        expect(c.read(appLauncherOpenProvider), isTrue);
      });
    });

    test('on Android 10 a touched sheet over Settings stays', () {
      island((async, c, b, platform, v) {
        platform.sdk = '29';
        platform.setInstalled(weather.package);
        helper5(b);
        c.listen(appLauncherOpenProvider, (_, _) {});
        open(async, c, weather);
        async.elapse(const Duration(seconds: 6));
        platform.frontPackage = DashIsland.androidSettingsPackage;
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        c.read(overlaySheetProvider.notifier).touched();
        async.elapse(OverlaySheet.unseenAfter);
        expect(c.read(overlaySheetProvider), SheetOrigin.nav);
        expect(c.read(appLauncherOpenProvider), isFalse);
      });
    });

    for (final page in DashIsland.androidDialogPackages) {
      test('over $page Apps brings the dash forward with the sheet, on Android 10 too', () {
        island((async, c, b, platform, v) {
          platform.sdk = '29';
          platform.setInstalled(weather.package);
          helper5(b);
          c.listen(appLauncherOpenProvider, (_, _) {});
          open(async, c, weather);
          async.elapse(const Duration(seconds: 2));
          platform.frontPackage = page;
          b.emit('tap', {'id': 'apps'});
          async.flushMicrotasks();
          expect(c.read(overlaySheetProvider), isNull);
          expect(platform.overlayCalls, isEmpty);
          expect(c.read(appLauncherOpenProvider), isTrue);
          expect(_logged('ui', 'tap').last, {'target': 'island-all-apps', 'from': 'helper_apps', 'over': 'android_page'});
        });
      });
    }

    test('without usage access, the installer OpenDash opened stands for Android: the dash brings the sheet', () {
      island((async, c, b, platform, v) {
        platform.sdk = '29';
        helper5(b);
        c.listen(appLauncherOpenProvider, (_, _) {});
        open(async, c, weather);
        c.read(outsideAppProvider.notifier).set(const CatalogApp(id: 'system-installer', name: 'Installer', package: '', description: '', releaseUrl: '', license: ''));
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull);
        expect(c.read(appLauncherOpenProvider), isTrue);
      });
    });

    // NewPipe opened just after its install was still "the installer" to
    // Android two seconds later (owner's Gen 1, 2026-12-12).
    test('the page Android still names just after a launch is the one before it: the sheet opens over the app', () {
      island((async, c, b, platform, v) {
        AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
        addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
        platform.sdk = '29';
        platform.setInstalled(weather.package);
        platform.frontPackage = 'com.android.packageinstaller';
        helper5(b);
        c.listen(appLauncherOpenProvider, (_, _) {});
        open(async, c, weather);
        async.elapse(const Duration(seconds: 2));
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), SheetOrigin.nav);
        expect(c.read(appLauncherOpenProvider), isFalse);
        expect(_logged('island', 'front_unsettled').last, containsPair('package', 'com.android.packageinstaller'));
        async.elapse(OverlaySheet.unseenOverAndroidAfter);
        expect(c.read(overlaySheetProvider), SheetOrigin.nav, reason: 'over the app it waits the app\'s 15 s');
        c.read(overlaySheetProvider.notifier).close('close');
        async.flushMicrotasks();
        // Past the settling time Android's word stands.
        async.elapse(DashIsland.frontSettles);
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull);
        expect(c.read(appLauncherOpenProvider), isTrue);
      });
    });

    test('what is in front is read at the tap: a Settings page reached since the last read counts', () {
      island((async, c, b, platform, v) {
        platform.sdk = '33';
        platform.setInstalled(weather.package);
        platform.frontPackage = weather.package;
        helper5(b);
        c.listen(appLauncherOpenProvider, (_, _) {});
        open(async, c, weather);
        async.elapse(const Duration(seconds: 2));
        platform.frontPackage = DashIsland.androidSettingsPackage;
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull);
        expect(c.read(appLauncherOpenProvider), isTrue);
        expect(_logged('ui', 'tap').last, {'target': 'island-all-apps', 'from': 'helper_apps', 'over': 'android_page'});
      });
    });

    test('over an app Android names as itself the sheet waits 15 s unseen; over an unknown page, 6 s', () {
      island((async, c, b, platform, v) {
        platform.setInstalled(weather.package);
        platform.frontPackage = weather.package;
        helper5(b);
        c.listen(appLauncherOpenProvider, (_, _) {});
        open(async, c, weather);
        async.elapse(const Duration(seconds: 2));
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), SheetOrigin.nav);
        async.elapse(OverlaySheet.unseenOverAndroidAfter);
        expect(c.read(overlaySheetProvider), SheetOrigin.nav);
        c.read(overlaySheetProvider.notifier).close('close');
        async.flushMicrotasks();
        platform.frontPackage = 'com.android.systemui.something';
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), SheetOrigin.nav);
        async.elapse(OverlaySheet.unseenOverAndroidAfter);
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull);
        expect(c.read(appLauncherOpenProvider), isFalse);
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(appLauncherOpenProvider), isTrue, reason: 'the second ask over the same page');
      });
    });

    test('an app\'s own settings page counts too, once Android says Settings is in front', () {
      island((async, c, b, platform, v) {
        platform.sdk = '33';
        v.setVehicleState(VehicleState.parked);
        platform.setInstalled(weather.package);
        helper5(b);
        c.listen(appLauncherOpenProvider, (_, _) {});
        open(async, c, weather);
        async.elapse(const Duration(seconds: 2));
        platform.frontPackage = 'com.android.settings';
        b.emit('tap', {'id': 'more'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull);
        expect(c.read(appLauncherOpenProvider), isTrue);
      });
    });

    test('a system page left behind does not hold the sheet back: what Android says is in front decides', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        platform.setInstalled(weather.package);
        helper5(b);
        c.listen(appLauncherOpenProvider, (_, _) {});
        open(async, c, weather);
        // The app opened last was a system page; the rider is in Weather now.
        c.read(outsideAppProvider.notifier).set(const CatalogApp(id: 'system-wifi', name: 'Wi-Fi', package: '', description: '', releaseUrl: '', license: ''));
        platform.frontPackage = weather.package;
        async.elapse(const Duration(seconds: 2));
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), SheetOrigin.nav, reason: 'over Weather the sheet opens over it');
        expect(c.read(appLauncherOpenProvider), isFalse);
      });
    });

    test('over a ride app the Apps key opens the sheet, never the panel', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        expect(b.sets.last['state'], 'compact');
        b.emit('tap', {'id': 'more'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), SheetOrigin.nav);
        expect(b.sets.last['state'], 'sheet');
        expect(b.sets.map((s) => s['state']), isNot(contains('panel')));
        c.read(overlaySheetProvider.notifier).close('close');
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'compact');
      });
    });

    test('with the panel open the Apps key still opens the sheet', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'panel');
        b.emit('tap', {'id': 'more'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), SheetOrigin.nav);
        expect(b.sets.last['state'], 'sheet');
      });
    });

    test('beside OpenDash\'s own island window (an older helper\'s row) the Apps key opens the sheet', () {
      island((async, c, b, platform, v) {
        b.emit('helper', {'connected': true, 'a11y': true, 'version': 2, 'installed': 8, 'drawsIsland': false});
        open(async, c, auto);
        b.emit('tap', {'id': 'more'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), SheetOrigin.nav);
      });
    });

    test('refused over OpenDash\'s own installer or permission page, the Apps key opens the panel', () {
      island((async, c, b, platform, v) {
        platform.overlayOpens = false;
        platform.overlayRefusal = 'own_page';
        helper5(b);
        open(async, c, auto);
        b.emit('tap', {'id': 'more'});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull);
        expect(c.read(appLauncherOpenProvider), isFalse);
        expect(b.sets.last['state'], 'panel');
      });
    });

    test('the Apps key opens nothing on the move', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        ride(v);
        async.flushMicrotasks();
        b.emit('tap', {'id': 'more'});
        b.emit('tap', {'id': 'apps'});
        async.flushMicrotasks();
        expect(platform.overlayCalls, isEmpty);
        expect(c.read(overlaySheetProvider), isNull);
        expect(b.sets.last['state'], isNot('panel'));
      });
    });

    test('All apps on the panel opens the sheet over the app', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        b.emit('tap', {'id': 'allApps'});
        async.flushMicrotasks();
        expect(platform.overlayCalls, ['open']);
        expect(c.read(appLauncherOpenProvider), isFalse, reason: 'the dash stays behind');
        expect(_logged('ui', 'tap').last, {'target': 'island-all-apps', 'from': 'panel'});
      });
    });

    test('with the sheet up the island model stays (state sheet), never a hide', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        b.emit('tap', {'id': 'allApps'});
        async.flushMicrotasks();
        expect(b.hides, isEmpty);
        expect(b.sets.last['state'], 'sheet');
        c.read(overlaySheetProvider.notifier).touched();
        async.elapse(const Duration(seconds: 30));
        expect(b.hides, isEmpty);
        expect(b.sets.last['state'], 'sheet', reason: 'no tuck, no panel timeout under a sheet the rider is using');
      });
    });

    test('opening an app from the sheet hands back first', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        platform.setInstalled(weather.package);
        c.read(appManagerProvider.notifier).refresh();
        async.flushMicrotasks();
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        b.emit('tap', {'id': 'allApps'});
        async.flushMicrotasks();
        c.read(overlaySheetProvider.notifier).launch(weather);
        async.elapse(const Duration(seconds: 1));
        expect(platform.callOrder.where((m) => m == 'closeAppsOverlay' || m == 'launchApp' || m == 'openAppsOverlay').toList(),
            ['openAppsOverlay', 'closeAppsOverlay']);
        expect(c.read(outsideAppProvider)?.id, weather.id);
      });
    });

    test('All apps on the panel: the island steps aside before the sheet\'s window is asked for', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'panel');
        b.emit('tap', {'id': 'allApps'});
        // The window has been asked for and has not answered yet.
        expect(platform.callOrder.last, 'openAppsOverlay');
        expect(c.read(overlaySheetProvider), isNull);
        expect(b.sets.last['state'], 'sheet', reason: 'the panel is never drawn over the sheet');
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), SheetOrigin.island);
        expect(b.sets.last['state'], 'sheet');
        c.read(overlaySheetProvider.notifier).close('close');
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'panel', reason: 'Close still shrinks it back to the panel');
      });
    });

    test('the row\'s Apps key with the panel open: the panel goes before the window is asked for', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        final before = b.sets.length;
        b.emit('tap', {'id': 'apps'});
        expect(platform.callOrder.last, 'openAppsOverlay');
        expect(b.sets.skip(before).map((s) => s['state']), ['sheet']);
        async.flushMicrotasks();
        expect(b.sets.skip(before).map((s) => s['state']), everyElement('sheet'));
      });
    });

    test('refused over OpenDash\'s own page, the panel the rider had open comes back', () {
      island((async, c, b, platform, v) {
        platform.overlayOpens = false;
        platform.overlayRefusal = 'own_page';
        helper5(b);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        b.emit('tap', {'id': 'allApps'});
        expect(b.sets.last['state'], 'sheet');
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull);
        expect(b.sets.last['state'], 'panel');
      });
    });

    test('OpenDash\'s own installer page: the sheet does not open and the dash is not forced over it', () {
      island((async, c, b, platform, v) {
        platform.overlayOpens = false;
        platform.overlayRefusal = 'own_page';
        open(async, c, auto);
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        b.emit('gesture', {'kind': 'pull_down', 'up': 2});
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull);
        expect(c.read(appLauncherOpenProvider), isFalse);
        expect(platform.broughtToFront, 0, reason: 'CLEAR_TOP would end the installer unanswered');
        expect(_logged('apps', 'sheet_refused').single, {'reason': 'overlay_refused', 'why': 'own_page'});
        expect(b.sets.last['state'], 'panel');
      });
    });

    // A refusal used to reopen the panel, and the rider's Apps did nothing
    // visible (audit 2026-12-12 I8).
    for (final why in ['no_overlay_permission', 'add_failed', 'activity_visible']) {
      test('refused ($why), the dash comes forward with the sheet on it', () {
        island((async, c, b, platform, v) {
          platform.overlayOpens = false;
          platform.overlayRefusal = why;
          helper5(b);
          c.listen(appLauncherOpenProvider, (_, _) {});
          open(async, c, auto);
          b.emit('tap', {'id': 'apps'});
          async.flushMicrotasks();
          expect(c.read(overlaySheetProvider), isNull);
          expect(c.read(appLauncherOpenProvider), isTrue);
          expect(_logged('apps', 'sheet_fallback').last, {'from': 'nav', 'reason': 'overlay_refused', 'why': why});
        });
      });
    }

    test('Kotlin closing the window (a touch outside, overlays hidden, the dash gone) gives the island back', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        b.emit('tap', {'id': 'allApps'});
        async.flushMicrotasks();
        surfaceChanged(c, AppSurface.dash, reason: 'hidden');
        async.flushMicrotasks();
        expect(c.read(overlaySheetProvider), isNull);
        expect(platform.overlayCalls, ['open'], reason: 'not closed a second time');
        expect(b.sets.last['state'], 'panel');
        expect(_logged('apps', 'sheet_closed').last, {'reason': 'hidden'});
      });
    });

    /// The sheet up and touched once, as a rider who can see it does.
    void sheetUp(FakeAsync async, ProviderContainer c, _Bridge b) {
      open(async, c, auto);
      b.emit('tap', {'id': 'row'});
      b.emit('tap', {'id': 'allApps'});
      async.flushMicrotasks();
      expect(c.read(overlaySheetProvider), isNotNull);
      c.read(overlaySheetProvider.notifier).touched();
      async.flushMicrotasks();
    }

    test('the island model never asks for the helper\'s row over the sheet, touched or not', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        b.emit('tap', {'id': 'allApps'});
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'sheet');
        expect(b.sets.last['sheet_seen'], isTrue, reason: 'a contract 5-6 helper keeps its row until this is true');
      });
    });

    test('riding starts with the overlay sheet up: hand-back first, then the moving island', () {
      island((async, c, b, platform, v) {
        sheetUp(async, c, b);
        ride(v);
        async.flushMicrotasks();
        expect(platform.overlayCalls.last, 'close');
        expect(c.read(overlaySheetProvider), isNull);
        expect(b.sets.last['state'], 'compact');
        expect(b.sets.last['moving'], isTrue);
        expect(_logged('apps', 'sheet_closed').single, {'reason': 'riding'});
      });
    });

    for (final (name, raise, reason) in <(String, void Function(_Vehicle v), String)>[
      ('a critical alert', (v) {
        v.setVehicleState(VehicleState.ready);
        v.setSideStand(true);
      }, 'critical'),
      ('the MoveOS 5 Got it', (v) => v.setNotice(const VehicleNotice(189, 'Time to charge', 'Confirm to ride on', AlertPriority.warning,
          action: AlertAction.ackLowBattery)), 'answer'),
      ('the scooter locking', (v) => v.setLocked(true), 'locked'),
      ('Data not live', (v) => v.debugUntrusted(), 'not_live'),
    ]) {
      test('$name closes the sheet and the island holds it', () {
        island((async, c, b, platform, v) {
          sheetUp(async, c, b);
          raise(v);
          async.elapse(const Duration(milliseconds: 50));
          expect(c.read(overlaySheetProvider), isNull);
          expect(platform.overlayCalls.last, 'close');
          expect(_logged('apps', 'sheet_closed').last, {'reason': reason});
          if (reason == 'critical' || reason == 'answer') expect(b.sets.last['state'], 'attention');
        });
      });
    }

    test('an idle-lock countdown closes the sheet', () {
      island((async, c, b, platform, v) {
        AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
        addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
        v.setVehicleState(VehicleState.parked);
        v.setSideStand(true);
        platform.frontPackage = auto.package;
        sheetUp(async, c, b);
        async.elapse(AidlVehicleNotifier.idleLockAfter);
        expect(c.read(overlaySheetProvider), isNull);
        expect(_logged('apps', 'sheet_closed').last, {'reason': 'lock_countdown'});
        expect(_lockLine(b.sets.last)!['text'], startsWith('Locking'));
      });
    });

    test('a pull on an island holding the lock countdown wakes it, and does nothing else', () {
      island((async, c, b, platform, v) {
        AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
        addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
        v.setVehicleState(VehicleState.parked);
        v.setSideStand(true);
        platform.frontPackage = auto.package;
        open(async, c, auto);
        async.elapse(const Duration(seconds: 5));
        b.emit('outside', {});
        async.elapse(AidlVehicleNotifier.idleLockAfter - AidlVehicleNotifier.idleLockWarning + const Duration(seconds: 1));
        expect(_lockLine(b.sets.last)!['text'], startsWith('Locking in '));
        b.emit('touch', {});
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        async.flushMicrotasks();
        expect(_lockLine(b.sets.last), isNull, reason: 'the touch is a sign of the rider');
        expect(platform.overlayCalls, isEmpty);
        expect(b.sets.last['state'], isNot('panel'));
        expect(_logged('island', 'gesture').last, containsPair('why', 'held'));
      });
    });

    test('touches on the sheet are signs of the rider: no countdown while browsing', () {
      island((async, c, b, platform, v) {
        AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
        addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
        v.setVehicleState(VehicleState.parked);
        v.setSideStand(true);
        platform.frontPackage = auto.package;
        sheetUp(async, c, b);
        for (var i = 0; i < 6; i++) {
          async.elapse(const Duration(seconds: 20));
          b.emit('outside', {});
        }
        expect(c.read(overlaySheetProvider), isNotNull);
      });
    });

    test('a toast with the sheet up waits and shows on the island after Close', () {
      island((async, c, b, platform, v) {
        sheetUp(async, c, b);
        c.read(toastProvider.notifier).show('Saved');
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'sheet');
        c.read(overlaySheetProvider.notifier).close('close');
        async.flushMicrotasks();
        expect(b.sets.last['note'], 'Saved', reason: 'back on the open panel, as its note');
      });
    });

    test('the sheet cannot open while an alert holds the island', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        v.setNotice(const VehicleNotice(189, 'Time to charge', 'Confirm to ride on', AlertPriority.warning,
            action: AlertAction.ackLowBattery));
        async.flushMicrotasks();
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        b.emit('tap', {'id': 'allApps'});
        async.flushMicrotasks();
        expect(platform.overlayCalls, isEmpty);
      });
    });

    test('a version 4 helper never gets the sheet: All apps brings the dash forward', () {
      island((async, c, b, platform, v) {
        b.emit('helper', {'connected': true, 'a11y': true, 'drawsIsland': true, 'version': 4, 'installed': 14});
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        b.emit('tap', {'id': 'allApps'});
        async.flushMicrotasks();
        expect(platform.overlayCalls, isEmpty);
        expect(c.read(appLauncherOpenProvider), isTrue);
      });
    });
  });

  group('the island guide', () {
    void helper5(_Bridge b) =>
        b.emit('helper', {'connected': true, 'a11y': true, 'drawsIsland': true, 'version': 5, 'installed': 15});
    Map<Object?, Object?>? guide(_Bridge b) => b.sets.last['guide'] as Map<Object?, Object?>?;

    test('shown the first time the island is over an app while stopped and unlocked', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        expect(guide(b)!['step'], 'tap');
        expect(guide(b)!['index'], 1);
        expect(guide(b)!['of'], 5);
        expect(guide(b)!['text'], GuideStep.tap.text);
      });
    });

    test('each step waits for its gesture or Next', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect(guide(b)!['step'], 'pullDown');
        b.emit('guide', {'choice': 'next'});
        expect(guide(b)!['step'], 'pullUp');
        b.emit('gesture', {'kind': 'pull_up', 'up': 1});
        expect(c.read(islandGuideProvider), GuideStep.hold);
      });
    });

    test('at the bottom the guide says up for apps and down to tuck, and hears the mirrored pulls', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect(guide(b)!['text'], GuideStep.pullDown.text);
        b.emit('edge', {'edge': 'bottom'});
        expect(guide(b)!['text'], 'Pull it up for all your apps');
        b.emit('gesture', {'kind': 'pull_up', 'up': 1, 'edge': 'bottom'});
        expect(c.read(islandGuideProvider), GuideStep.pullUp);
      });
    });

    test('at the bottom the tuck step is done by a pull down', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        b.emit('guide', {'choice': 'next'});
        b.emit('edge', {'edge': 'bottom'});
        expect(guide(b)!['text'], 'Pull it down to tuck it away');
        b.emit('gesture', {'kind': 'pull_down', 'up': 1, 'edge': 'bottom'});
        expect(c.read(islandGuideProvider), GuideStep.hold);
      });
    });

    test('the last step closes with Done, the others go on with Next', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        for (var i = 1; i < GuideStep.values.length; i++) {
          expect(guide(b)!['index'], i);
          expect(guide(b)!['next'], 'Next');
          b.emit('guide', {'choice': 'next'});
        }
        expect(guide(b)!['index'], GuideStep.values.length);
        expect(guide(b)!['next'], 'Done');
      });
    });

    test('Skip ends it for good', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        b.emit('guide', {'choice': 'skip'});
        expect(b.sets.last['guide'], isNull);
        expect(c.read(islandGuideProvider), isNull);
        expect(_logged('island', 'guide').last, {'step': 'tap', 'how': 'skip'});
      });
    });

    test('never while moving, and not without a helper that draws it', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        ride(v);
        async.flushMicrotasks();
        expect(b.sets.last['guide'], isNull);
      });
      island((async, c, b, platform, v) {
        b.emit('helper', {'connected': true, 'a11y': true, 'drawsIsland': true, 'version': 4, 'installed': 14});
        open(async, c, auto);
        expect(b.sets.last['guide'], isNull);
      });
      island((async, c, b, platform, v) {
        open(async, c, auto);
        expect(b.sets.last['guide'], isNull, reason: 'OpenDash\'s own island draws no guide');
      });
    });

    test('a step waits for the rider: no idle tuck while it shows, and the tuck comes back after', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        async.elapse(DashIsland.tuckAfter * 3);
        expect(b.sets.last['state'], isNot('tucked'));
        expect(guide(b)!['step'], 'tap');
        b.emit('guide', {'choice': 'skip'});
        async.elapse(_hintedTuck + const Duration(milliseconds: 10));
        expect(b.sets.last['state'], 'tucked');
      });
    });

    test('a pull up during the guide still tucks', () {
      island((async, c, b, platform, v) {
        helper5(b);
        c.read(islandGuideProvider.notifier).next();
        c.read(islandGuideProvider.notifier).next();
        open(async, c, auto);
        expect(guide(b)!['step'], 'pullUp');
        b.emit('gesture', {'kind': 'pull_up', 'up': 1});
        expect(b.sets.last['state'], 'tucked');
      });
    });

    test('over a non-ride app, where only the row is drawn, the steps speak of the row', () {
      final weather = appCatalog.firstWhere((a) => a.id == 'weather');
      island((async, c, b, platform, v) {
        helper5(b);
        platform.setInstalled(weather.package);
        open(async, c, weather);
        expect(b.sets.last['state'], 'controls');
        expect(guide(b)!['text'], GuideStep.tap.navText);
        expect(guide(b)!['text'], isNot(contains('island')));
        b.emit('tap', {'id': 'more'});
        async.flushMicrotasks();
        expect(c.read(islandGuideProvider), GuideStep.pullDown);
      });
    });

    test('not over an alert that holds the island', () {
      island((async, c, b, platform, v) {
        helper5(b);
        open(async, c, auto);
        v.setNotice(const VehicleNotice(189, 'Time to charge', 'Confirm to ride on', AlertPriority.warning,
            action: AlertAction.ackLowBattery));
        async.flushMicrotasks();
        expect(b.sets.last['guide'], isNull);
      });
    });
  });

  group('panel', () {
    test('stopped, the boot button is on the compact island; a tap on the row opens the panel', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        open(async, c, auto);
        expect(b.sets.last['trunk'], isTrue);
        b.emit('tap', {'id': 'row'});
        final m = b.sets.last;
        expect(m['state'], 'panel');
        expect(
          [for (final x in m['controls']! as List) (x as Map)['id']],
          ['hazard', 'highBeam', 'trunk'],
        );
        async.elapse(DashIsland.panelAutoClose);
        expect(b.sets.last['state'], 'compact');
      });
    });

    test('the high beam key is there only with its backup control on, and a stray tap does nothing', () {
      BackupControls.debugInitial = null;
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect((b.sets.last['controls'] as List).cast<Map>().map((c) => c['id']), ['hazard', 'trunk']);
        b.emit('tap', {'id': 'highBeam'});
        expect(c.read(vehicleProvider).highBeam, isFalse);
        expect(_logged('ui', 'tap').where((e) => e['target'] == 'island-high-beam'), isEmpty);
        c.read(backupControlsProvider.notifier).set(BackupControl.highBeam, true);
        expect((b.sets.last['controls'] as List).cast<Map>().map((c) => c['id']), ['hazard', 'highBeam', 'trunk']);
        b.emit('tap', {'id': 'highBeam'});
        expect(c.read(vehicleProvider).highBeam, isTrue);
      });
    });

    test('a boot whose state is not known is still offered at a stop, as on the dashboard', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        v.state = v.state.copyWith(trunkOpen: true, trunkStateKnown: false);
        open(async, c, auto);
        expect(b.sets.last['trunk'], isTrue);
        expect(b.sets.last['trunkOpen'], isFalse);
        b.emit('tap', {'id': 'row'});
        expect((b.sets.last['controls'] as List).cast<Map>().map((c) => c['id']), ['hazard', 'highBeam', 'trunk']);
        b.emit('tap', {'id': 'trunk'});
        expect(_logged('ui', 'tap').where((e) => e['target'] == 'island-trunk'), hasLength(1));
      });
    });

    test('Open trunk disappears once open and a delayed second tap does nothing', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        b.emit('tap', {'id': 'trunk'});
        expect(c.read(vehicleProvider).trunkOpen, isTrue);
        expect(b.sets.last['trunk'], isFalse);
        expect((b.sets.last['controls'] as List).cast<Map>().map((c) => c['id']), ['hazard', 'highBeam']);
        b.emit('tap', {'id': 'trunk'});
        expect(_logged('ui', 'tap').where((e) => e['target'] == 'island-trunk'), hasLength(1));
      });
    });

    test('stopped, the projection app in use is the first shortcut: the way back from a page it opened', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        final shortcuts = [
          for (final x in b.sets.last['apps']! as List) (x as Map)['id'],
        ];
        expect(
          shortcuts.first,
          auto.id,
          reason: 'from a settings page CarPlay had opened, the island offered no way back to CarPlay',
        );
        AnalyticsLogger.instance.resetForTest();
        b.emit('tap', {'id': 'app:${auto.id}'});
        async.flushMicrotasks();
        expect(
          AnalyticsLogger.instance
              .recent('ui', 'tap')
              .map((e) => (e['data']! as Map)['target']),
          contains('island-app'),
        );
        expect(c.read(outsideAppProvider)?.id, auto.id);
      });
    });

    test('with usage access the way back to the app is offered only while another screen is over it', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        List<Object?> shortcuts() => [
          for (final x in b.sets.last['apps']! as List) (x as Map)['id'],
        ];
        platform.frontPackage = auto.package;
        open(async, c, auto);
        async.elapse(const Duration(seconds: 2));
        b.emit('tap', {'id': 'row'});
        expect(
          shortcuts(),
          isNot(contains(auto.id)),
          reason: 'Android Auto itself is in front',
        );
        platform.frontPackage = 'com.android.settings';
        async.elapse(const Duration(seconds: 2));
        expect(
          shortcuts().first,
          auto.id,
          reason: 'a settings page it opened is in front',
        );
        expect(
          AnalyticsLogger.instance.recent('island', 'front').last['data'],
          containsPair('same', false),
        );
        platform.frontPackage = auto.package;
        async.elapse(const Duration(seconds: 2));
        expect(shortcuts(), isNot(contains(auto.id)));
      });
    });

    test('on a page whose touches Android keeps, the scooter is told it is in use for three minutes after each sign of the rider', () {
      island((async, c, b, platform, v) {
        AnalyticsLogger.instance.monoOverride = () =>
            async.elapsed.inMicroseconds;
        addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
        v.setVehicleState(VehicleState.parked);
        platform.frontPackage = auto.package;
        open(async, c, auto);
        async.elapse(const Duration(seconds: 2));
        expect(
          b.sets.last['awake'],
          isFalse,
          reason: 'the app itself is in front: its touches are heard',
        );
        // A settings page it opened: Android passes on no touches there.
        platform.frontPackage = 'com.android.settings';
        async.elapse(const Duration(seconds: 2));
        expect(
          b.sets.last['awake'],
          isTrue,
          reason: 'locked a minute into Android Settings, whose touches the island never hears',
        );
        async.elapse(DashIsland.presenceFor);
        expect(
          b.sets.last['awake'],
          isFalse,
          reason: 'left alone: the vehicle locks 61 s from here',
        );
        b.emit('outside', {});
        expect(b.sets.last['awake'], isTrue, reason: 'a sign of the rider');
      });
    });

    // Parked with CarPlay in front after a ride, two
    // minutes without a touch, nothing locked and nothing said when it would.
    test('a projection app is not kept awake; the island counts down to the lock and a touch clears it', () {
      island((async, c, b, platform, v) {
        AnalyticsLogger.instance.monoOverride = () =>
            async.elapsed.inMicroseconds;
        addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
        v.setVehicleState(VehicleState.parked);
        v.setSideStand(true);
        platform.frontPackage = auto.package;
        open(async, c, auto);
        const after = AidlVehicleNotifier.idleLockAfter;
        const warn = AidlVehicleNotifier.idleLockWarning;
        // The first-time "Tap for more" line is not the countdown.
        Map<Object?, Object?>? sub() => _lockLine(b.sets.last);
        // Let the "which app is in front" reading settle, then one touch
        // to count from.
        async.elapse(const Duration(seconds: 5));
        b.emit('outside', {});

        async.elapse(after - warn - const Duration(seconds: 2));
        expect(b.sets.last['awake'], isFalse);
        expect(sub(), isNull);
        async.elapse(const Duration(seconds: 3));
        expect(sub()!['text'], startsWith('Locking in '));
        expect(sub()!['bar'], inInclusiveRange(0.8, 1.0));
        final first = sub()!['text'];
        async.elapse(const Duration(seconds: 5));
        expect(sub()!['text'], isNot(first), reason: 'it counts down');
        expect(
          AnalyticsLogger.instance
              .recent('safety', 'idle_lock_warning')
              .single['data'],
          containsPair('where', 'island'),
        );

        b.emit('outside', {});
        expect(sub(), isNull, reason: 'a touch under the island');
        async.elapse(after - warn - const Duration(seconds: 2));
        expect(sub(), isNull, reason: 'the minute starts again');
        async.elapse(warn + const Duration(seconds: 3));
        expect(sub()!['text'], 'Locking now');
        b.emit('touch', {});
        expect(sub(), isNull, reason: 'a finger on the island itself');
      });
    });

    // Seen on a scooter: "Locking in 10 s" the moment the scooter stopped
    // with CarPlay in front, 51 s after the last touch; it was still
    // unlocked 43 s later.
    test('coming to a stop starts the minute: no warning for a touch made while riding', () {
      island((async, c, b, platform, v) {
        AnalyticsLogger.instance.monoOverride = () =>
            async.elapsed.inMicroseconds;
        addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
        const after = AidlVehicleNotifier.idleLockAfter;
        const warn = AidlVehicleNotifier.idleLockWarning;
        ride(v);
        platform.frontPackage = auto.package;
        open(async, c, auto);
        b.emit('outside', {});
        async.elapse(const Duration(seconds: 51));
        v.setSpeed(0);
        v.setVehicleState(VehicleState.parked);
        v.setSideStand(true);
        async.elapse(const Duration(seconds: 20));
        bool warned() => b.sets.any(
          (m) =>
              m['sub'] is Map &&
              '${(m['sub'] as Map)['text']}'.startsWith('Locking'),
        );
        expect(warned(), isFalse, reason: 'twenty seconds after the stop');
        async.elapse(after - warn - const Duration(seconds: 15));
        expect(
          warned(),
          isTrue,
          reason: 'a minute after the stop, less the warning',
        );
      });
    });

    // "Locking" stood on the island for 40 s over a scooter that
    // stayed unlocked, with "0%" beside it.
    test('a lock that does not come takes the row down, and the row carries no percent', () {
      island((async, c, b, platform, v) {
        AnalyticsLogger.instance.monoOverride = () =>
            async.elapsed.inMicroseconds;
        addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
        v.setVehicleState(VehicleState.parked);
        v.setSideStand(true);
        platform.frontPackage = auto.package;
        open(async, c, auto);
        async.elapse(const Duration(seconds: 5));
        b.emit('outside', {});
        // The first-time "Tap for more" line is not the countdown.
        Map<Object?, Object?>? sub() => _lockLine(b.sets.last);
        async.elapse(
          AidlVehicleNotifier.idleLockAfter + const Duration(seconds: 2),
        );
        expect(sub()!['text'], 'Locking now');
        expect(sub()!['percent'], isFalse);
        async.elapse(
          AidlVehicleNotifier.idleLockOverdue + const Duration(seconds: 2),
        );
        expect(sub(), isNull, reason: 'the guess was wrong');
        expect(
          AnalyticsLogger.instance
              .recent('safety', 'idle_lock_warning')
              .last['data'],
          containsPair('outcome', 'overdue'),
        );
        async.elapse(const Duration(minutes: 2));
        expect(sub(), isNull, reason: 'and it does not come back by itself');
        b.emit('outside', {});
        async.elapse(
          AidlVehicleNotifier.idleLockAfter - const Duration(seconds: 5),
        );
        expect(
          sub()!['text'],
          startsWith('Locking in '),
          reason: 'a new touch starts a new minute',
        );
      });
    });

    // The island's boot button over Android Settings,
    // pressed 24 times, refused each time ("background") with nothing said.
    test('a tap on the island is carried out over a page where the island is not a prompt surface', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        platform.frontPackage = auto.package;
        open(async, c, auto);
        // Not confirmed as showing: the state the island is in over a
        // system page, where it is never counted as a prompt surface.
        expect(c.read(promptSurfaceVisibleProvider), isFalse);
        expect(b.sets, isNotEmpty);
        AnalyticsLogger.instance.resetForTest();
        b.emit('tap', {'id': 'trunk'});
        async.flushMicrotasks();
        expect(
          AnalyticsLogger.instance.recent('safety', 'untrusted_refused'),
          isEmpty,
        );
        expect(
          islandTapInHand,
          isFalse,
          reason: 'only for the length of the tap',
        );
      });
    });

    test('no charge figure before the scooter has sent one', () {
      island((async, c, b, platform, v) {
        ride(v);
        platform.frontPackage = auto.package;
        open(async, c, auto);
        expect(b.sets.last['soc'], v.state.socKnown ? isNotNull : isNull);
      });
    });

    test(
      'no countdown while moving, while charging, or over the stock dashboard',
      () {
        island((async, c, b, platform, v) {
          AnalyticsLogger.instance.monoOverride = () =>
              async.elapsed.inMicroseconds;
          addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
          ride(v);
          platform.frontPackage = auto.package;
          open(async, c, auto);
          async.elapse(
            AidlVehicleNotifier.idleLockAfter + const Duration(seconds: 5),
          );
          expect(
            b.sets.any(
              (m) =>
                  m['sub'] is Map &&
                  '${(m['sub'] as Map)['text']}'.startsWith('Locking'),
            ),
            isFalse,
          );
        });
      },
    );

    for (final app in [auto, appCatalog.firstWhere((a) => a.id == 'weather')]) {
      test('${app.id} tucks after five quiet seconds, restores on tap, and stays visible on attention', () {
        island((async, c, b, platform, v) {
          b.emit('helper', {'drawsIsland': true, 'connected': true, 'a11y': true});
          platform.setInstalled(app.package);
          open(async, c, app);
          final resting = b.sets.last['state'];
          async.elapse(const Duration(seconds: 4));
          b.emit('touch');
          async.elapse(const Duration(seconds: 4));
          // Over the helper's row alone the island comes up to say it is
          // tucking away.
          expect(b.sets.last['state'], resting == 'controls' ? 'compact' : resting);
          async.elapse(DashIsland.tuckHintFor);
          expect(b.sets.last['state'], 'tucked');
          expect(b.sets.last['ghost'], isFalse);
          b.emit('tap', {'id': 'untuck'});
          expect(b.sets.last['state'], resting);
          async.elapse(DashIsland.tuckAfter);
          v.debugCall();
          async.elapse(Duration.zero);
          expect(b.sets.last['state'], 'attention');
          async.elapse(DashIsland.tuckAfter);
          expect(b.sets.last['tucked'], isFalse);
        });
      });
    }

    test('the menu and idle clocks start again after a drag lands', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        b.emit('carried', {'on': true});
        async.elapse(const Duration(seconds: 15));
        expect(b.sets.last['state'], 'panel');
        b.emit('carried', {'on': false});
        async.elapse(DashIsland.panelAutoClose);
        expect(b.sets.last['state'], 'compact');
        b.emit('carried', {'on': true});
        async.elapse(DashIsland.tuckAfter);
        expect(b.sets.last['state'], 'compact');
        b.emit('carried', {'on': false});
        async.elapse(_hintedTuck);
        expect(b.sets.last['state'], 'tucked');
      });
    });

    test('moving off closes the parked panel and a deliberate ride expansion still works', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'panel');
        async.elapse(DashIsland.panelKeptAfterOpen);
        ride(v);
        expect(b.sets.last['state'], 'compact');
        expect(_logged('island', 'state').last, containsPair('cause', 'ride_started'));
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'panel');
        async.elapse(DashIsland.panelAutoCloseMoving);
        expect(b.sets.last['state'], 'compact');
        expect(b.sets.last['speed'], '30');
      });
    });

    test('moving: no boot, no apps, and it closes after five seconds', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        final m = b.sets.last;
        expect(m['trunk'], isFalse);
        expect(
          [for (final x in m['controls']! as List) (x as Map)['id']],
          ['hazard', 'highBeam'],
        );
        expect(m['apps'], isEmpty);
        async.elapse(
          DashIsland.panelAutoCloseMoving - const Duration(milliseconds: 1),
        );
        expect(b.sets.last['state'], 'panel');
        async.elapse(const Duration(milliseconds: 1));
        expect(b.sets.last['state'], 'compact');
      });
    });

    test('a touch on the app underneath closes it', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        async.elapse(DashIsland.outsideGrace);
        b.emit('outside');
        expect(b.sets.last['state'], 'compact');
      });
    });

    test('a touch beside the island just after it opened is the opening press, not a close (OpenPlay, 2026-12-24)', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        expect(b.sets.last['state'], 'panel');
        async.elapse(const Duration(milliseconds: 105));
        b.emit('outside');
        // The helper's window and OpenDash's own hidden one both hear it.
        b.emit('outside');
        expect(b.sets.last['state'], 'panel');
        expect(_logged('island', 'outside_ignored'), hasLength(2));
        async.elapse(DashIsland.toggleGrace);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'compact');
        async.elapse(DashIsland.toggleGrace);
        b.emit('tap', {'id': 'row'});
        async.elapse(DashIsland.outsideGrace - const Duration(milliseconds: 100));
        b.emit('outside');
        expect(b.sets.last['state'], 'panel');
        async.elapse(const Duration(milliseconds: 100));
        b.emit('outside');
        expect(b.sets.last['state'], 'compact');
      });
    });

    test('taps on the island just after the panel opened or closed are the same split press (OpenPlay, 2026-12-24 18:21)', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'panel');
        async.elapse(const Duration(milliseconds: 311));
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'panel', reason: 'the panel stays open under the rest of the press');
        expect(_logged('island', 'tap_ignored').last, containsPair('why', 'just_toggled'));
        async.elapse(DashIsland.toggleGrace);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'compact', reason: 'a later tap closes it');
        async.elapse(const Duration(milliseconds: 98));
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'compact', reason: 'and a split press does not open it again');
        async.elapse(DashIsland.toggleGrace);
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        expect(b.sets.last['state'], 'panel');
        b.emit('tap', {'id': 'hazard'});
        expect(_logged('island', 'tap_ignored').where((e) => e['id'] == 'hazard'), isEmpty, reason: 'buttons are never held back');
      });
    });

    test('a panel opened as the scooter rolls off stays, and closes on the riding timer (2026-12-24, 13:35:38)', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        async.elapse(const Duration(milliseconds: 400));
        ride(v);
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'panel');
        expect(b.sets.last['moving'], isTrue);
        expect(b.sets.last['allApps'], isFalse, reason: 'the riding panel');
        expect(b.sets.last['trunk'], isNot(true));
        expect(_logged('island', 'panel_kept').last, containsPair('why', 'just_opened'));
        async.elapse(DashIsland.panelAutoCloseMoving - const Duration(milliseconds: 1));
        expect(b.sets.last['state'], 'panel');
        async.elapse(const Duration(milliseconds: 1));
        expect(b.sets.last['state'], 'compact');
      });
    });

    test('stop and go in traffic: moving off after a short stop keeps a panel opened at the stop', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        ride(v);
        async.flushMicrotasks();
        v.setSpeed(0);
        async.elapse(const Duration(seconds: 2));
        b.emit('tap', {'id': 'row'});
        async.elapse(const Duration(seconds: 4));
        expect(b.sets.last['state'], 'panel');
        v.setSpeed(12);
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'panel');
        expect(_logged('island', 'panel_kept').last, containsPair('why', 'short_stop'));
        expect(_logged('island', 'state').map((e) => e['cause']), isNot(contains('ride_started')));
        async.elapse(DashIsland.panelAutoCloseMoving);
        expect(b.sets.last['state'], 'compact');

        // A stop longer than [DashIsland.shortStop] ends the ride: the next
        // start closes a panel left open.
        v.setSpeed(0);
        async.elapse(DashIsland.shortStop);
        b.emit('tap', {'id': 'untuck'});
        b.emit('tap', {'id': 'row'});
        async.elapse(DashIsland.panelKeptAfterOpen);
        expect(b.sets.last['state'], 'panel');
        v.setSpeed(12);
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'compact');
      });
    });

    test('hazard goes through the dashboard\'s own control', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        b.emit('tap', {'id': 'hazard'});
        expect(c.read(vehicleProvider).hazard, isTrue);
        expect(b.sets.last['left'], isTrue);
      });
    });

    test(
      'back brings the dashboard forward and keeps the way back to the app',
      () {
        island((async, c, b, platform, v) {
          ride(v);
          open(async, c, auto);
          b.emit('tap', {'id': 'back'});
          async.flushMicrotasks();
          expect(platform.broughtToFront, 1);
          expect(c.read(projectionResumeProvider), auto);
        });
      },
    );

    test('a control\'s own toast does not take the panel away', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        c.read(toastProvider.notifier).show('High beam on');
        expect(b.sets.last['state'], 'panel');
        expect(b.sets.last['note'], 'High beam on');
      });
    });
  });

  group('switching apps and Back', () {
    final maps = appCatalog.firstWhere((a) => a.id == 'maps');
    List<Object?> ids(Map<String, Object?> m) => [for (final x in m['apps']! as List) (x as Map)['id']];

    test('the apps last opened from Apps are not chips on the panel; an older helper\'s app tap still opens one', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        platform.frontPackage = auto.package;
        open(async, c, maps);
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
        async.flushMicrotasks();
        open(async, c, auto);
        async.elapse(const Duration(seconds: 2));
        b.emit('tap', {'id': 'row'});
        final m = b.sets.last;
        expect(ids(m), isEmpty, reason: 'Android Auto itself is in front: no way back needed');
      });
    });

    test('nothing behind the passcode or of Android\'s own is switchable, and recent apps are not chips', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        final settings = appCatalog.firstWhere((a) => a.id == CatalogApp.androidSettingsId);
        expect(islandSwitchable(settings), isFalse);
        expect(islandSwitchable(appCatalog.firstWhere((a) => a.id == 'terminal')), isFalse);
        expect(islandSwitchable(maps), isTrue);
        for (final id in ['newpipe', 'weather', 'brave']) {
          platform.setInstalled(appCatalog.firstWhere((a) => a.id == id).package);
        }
        c.read(appManagerProvider.notifier).refresh();
        async.flushMicrotasks();
        for (final id in ['newpipe', 'weather', 'brave', 'maps']) {
          open(async, c, appCatalog.firstWhere((a) => a.id == id));
          c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
          async.flushMicrotasks();
        }
        platform.frontPackage = 'app.organicmaps.web';
        open(async, c, maps);
        async.elapse(const Duration(seconds: 2));
        b.emit('tap', {'id': 'row'});
        expect(ids(b.sets.last), isEmpty);
      });
    });

    test('a withdrawn app is not offered, even installed and opened lately', () {
      final bundled = parseCatalog(CatalogStore.bundledJson)!;
      addTearDown(() => CatalogStore.set(mergeCatalog(bundled, bundled)));
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        for (final id in ['newpipe', 'weather']) {
          platform.setInstalled(appCatalog.firstWhere((a) => a.id == id).package);
        }
        c.read(appManagerProvider.notifier).refresh();
        async.flushMicrotasks();
        for (final id in ['newpipe', 'weather', 'maps']) {
          open(async, c, appCatalog.firstWhere((a) => a.id == id));
          c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
          async.flushMicrotasks();
        }
        CatalogStore.set([
          for (final a in appCatalog.where((a) => a.downloadable))
            a.id == 'weather' ? CatalogApp.fromJson({...a.toJson(), 'revoked': true}) : a,
        ]);
        platform.frontPackage = 'app.organicmaps.web';
        open(async, c, maps);
        async.elapse(const Duration(seconds: 2));
        b.emit('tap', {'id': 'row'});
        expect(ids(b.sets.last), isNot(contains('weather')));
      });
    });

    test('riding: no apps, no Back, and a tap on either is refused', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        open(async, c, maps);
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
        async.flushMicrotasks();
        open(async, c, auto);
        ride(v);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['apps'], isEmpty);
        expect(b.sets.last['navBack'], isFalse);
        b.emit('tap', {'id': 'app:${maps.id}'});
        b.emit('tap', {'id': 'navBack'});
        async.flushMicrotasks();
        expect(c.read(outsideAppProvider)?.id, auto.id);
        expect(platform.backs, 0);
      });
    });

    test('Back presses Android\'s Back and keeps the panel open', () {
      island((async, c, b, platform, v) {
        v.setVehicleState(VehicleState.parked);
        open(async, c, maps);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['navBack'], isTrue);
        b.emit('tap', {'id': 'navBack'});
        b.emit('tap', {'id': 'navBack'});
        async.flushMicrotasks();
        expect(platform.backs, 2);
        expect(b.sets.last['state'], 'panel');
        expect(
          AnalyticsLogger.instance.recent('ui', 'tap').map((e) => (e['data']! as Map)['target']),
          contains('island-android-back'),
        );
      });
    });

    test('without the service Back is still offered: a tap asks for it, every time, and goes back to the app once on', () {
      island((async, c, b, platform, v) {
        c.listen(accessProvider, (_, _) {});
        v.setVehicleState(VehicleState.parked);
        platform.islandBackOn = false;
        open(async, c, maps);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['navBack'], isTrue, reason: 'a feature with a way to its access stays on the island');
        b.emit('tap', {'id': 'navBack'});
        async.flushMicrotasks();
        expect(platform.backs, 0);
        expect(c.read(accessProvider).request?.accesses, [Access.back]);
        // "Not now": nothing goes ahead, and the next tap asks again.
        c.read(accessProvider.notifier).done();
        async.flushMicrotasks();
        expect(c.read(accessProvider).request, isNull);
        expect(platform.islandBackOn, isFalse);
        open(async, c, maps);
        b.emit('tap', {'id': 'row'});
        b.emit('tap', {'id': 'navBack'});
        async.flushMicrotasks();
        expect(c.read(accessProvider).request?.accesses, [Access.back]);
        c.read(accessProvider.notifier).allow();
        async.flushMicrotasks();
        expect(platform.islandBackOn, isTrue);
        expect(c.read(accessProvider).request, isNull);
        expect(c.read(outsideAppProvider)?.id, maps.id, reason: 'back to the app it was over');
      });
    });

    test('the Back service connecting after start is picked up: the panel offers Back', () {
      island((async, c, b, platform, v) {
        c.listen(accessProvider, (_, _) {});
        v.setVehicleState(VehicleState.parked);
        platform.islandBackOn = false;
        open(async, c, appCatalog.firstWhere((a) => a.id == 'maps'));
        b.emit('tap', {'id': 'row'});
        platform.islandBackOn = true;
        b.emit('back_service', {'connected': true});
        async.flushMicrotasks();
        expect(b.sets.last['navBack'], isTrue);
        expect(c.read(accessProvider).has(Access.back), isTrue);
      });
    });

    test('until the rider has opened it once, a parked island says it opens; never on the move', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        expect(b.sets.last['sub'], isNull);
        expect(b.sets.last['opens'], isFalse, reason: 'no grabber on the move (spec 5.7)');
        v.setSpeed(0);
        v.setVehicleState(VehicleState.parked);
        expect(b.sets.last['sub'], {'text': 'Tap for more'});
        expect(b.sets.last['opens'], isTrue, reason: 'the handle shows that it opens');
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['opens'], isFalse);
        async.elapse(DashIsland.toggleGrace);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['state'], 'compact');
        expect(b.sets.last['sub'], isNull, reason: 'opened once: not told again');
      });
    });
  });

  group('the motor on over an app not for the ride', () {
    test('READY: "Shift to Park" with the app named, for as long as it holds; gone in Park', () {
      island((async, c, b, platform, v) {
        final weather = appCatalog.firstWhere((a) => a.id == 'weather');
        platform.setInstalled(weather.package);
        open(async, c, weather);
        expect(b.sets.last['att'], isNull);
        v.setVehicleState(VehicleState.ready);
        async.elapse(const Duration(milliseconds: 50));
        final att = b.sets.last['att']! as Map;
        expect(b.sets.last['state'], 'attention');
        expect(att['kind'], DashIsland.notForRidingKind);
        expect(att['priority'], 'warning', reason: 'not critical: the Helper keeps its row under it');
        expect(att['title'], 'Shift to Park');
        expect(att['body'], "${weather.name} isn't for riding");
        expect(c.read(outsideAppProvider)?.id, weather.id, reason: 'still usable while standing');
        async.elapse(const Duration(seconds: 30));
        expect((b.sets.last['att'] as Map?)?['kind'], DashIsland.notForRidingKind, reason: 'stays while READY holds');
        expect(_logged('island', 'attention').where((e) => e['kind'] == DashIsland.notForRidingKind), hasLength(1));
        v.setVehicleState(VehicleState.parked);
        async.elapse(const Duration(milliseconds: 50));
        expect(b.sets.last['att'], isNull);
      });
    });

    test('an app for the ride: nothing to say in READY', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        v.setVehicleState(VehicleState.ready);
        async.elapse(const Duration(milliseconds: 50));
        expect(b.sets.last['att'], isNull);
      });
    });

    test('riding off brings the dashboard back and says why', () {
      island((async, c, b, platform, v) {
        final weather = appCatalog.firstWhere((a) => a.id == 'weather');
        platform.setInstalled(weather.package);
        open(async, c, weather);
        v.setVehicleState(VehicleState.ready);
        async.elapse(const Duration(milliseconds: 50));
        ride(v, 12);
        async.elapse(const Duration(milliseconds: 50));
        expect(_logged('apps', 'auto_return'), hasLength(1));
        expect(c.read(toastProvider)?.message, "${weather.name} closed: it isn't for riding");
        async.elapse(const Duration(seconds: 10));
      });
    });
  });

  group('critical alerts over a projection app', () {
    void standDown(VehicleNotifier v) {
      v.setVehicleState(VehicleState.ready);
      v.setSideStand(true);
    }

    test('confirmed by Kotlin within a second: it stays in the island', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        standDown(v);
        async.elapse(const Duration(milliseconds: 50));
        final m = b.sets.last;
        expect(m['state'], 'attention');
        expect((m['att']! as Map)['kind'], 'sideStand');
        expect((m['att']! as Map)['priority'], 'critical');
        b.confirm();
        async.elapse(const Duration(seconds: 2));
        expect(platform.broughtToFront, 0);
        expect(_logged('apps', 'emergency_return'), isEmpty);
        expect(_logged('island', 'confirmed'), hasLength(1));
      });
    });

    test(
      'not confirmed: the dashboard comes forward, with the way back offered',
      () {
        island((async, c, b, platform, v) {
          open(async, c, auto);
          standDown(v);
          async.elapse(DashIsland.confirmWithin);
          expect(_logged('island', 'fallback_return'), hasLength(1));
          expect(_logged('apps', 'emergency_return'), hasLength(1));
          expect(platform.broughtToFront, 1);
          expect(c.read(projectionResumeProvider), auto);
        });
      },
    );

    test('a confirmation for an older model does not count', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        final before = b.sets.last['seq'];
        standDown(v);
        b.emit('shown', {'seq': before});
        async.elapse(DashIsland.confirmWithin);
        expect(platform.broughtToFront, 1);
      });
    });

    test('an alert that clears inside the second does not return', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        standDown(v);
        v.setSideStand(false);
        async.elapse(DashIsland.confirmWithin);
        expect(platform.broughtToFront, 0);
      });
    });

    test('thermal runaway always brings the dashboard forward', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        b.confirm();
        v.setThermalRunaway(true);
        async.flushMicrotasks();
        expect(platform.broughtToFront, 1);
        expect(_logged('island', 'fallback_return'), isEmpty);
      });
    });
  });

  group('Maps in front is treated as phone projection is', () {
    final maps = appCatalog.firstWhere((a) => a.id == 'maps');
    void standDown(VehicleNotifier v) {
      v.setVehicleState(VehicleState.ready);
      v.setSideStand(true);
    }

    test('a confirmed island over Maps is a prompt surface, and stops being one when it goes', () {
      island((async, c, b, platform, v) {
        open(async, c, maps);
        expect(c.read(promptSurfaceVisibleProvider), isFalse, reason: 'not confirmed yet');
        b.confirm();
        expect(c.read(promptSurfaceVisibleProvider), isTrue);
        expect(c.read(ownScreenVisibleProvider), isFalse);
        b.emit('hidden', {'reason': 'system'});
        expect(c.read(promptSurfaceVisibleProvider), isFalse);
        b.confirm();
        b.emit('stale', {'on': true});
        expect(c.read(promptSurfaceVisibleProvider), isFalse);
      });
    });

    test('auto-park counts down in the island over Maps and Keep riding answers it', () {
      island((async, c, b, platform, v) {
        c.read(ridingSettingsProvider.notifier).setAutoLockEnabled(true);
        open(async, c, maps);
        b.confirm();
        v.setVehicleState(VehicleState.ready);
        v.setSpeed(20);
        v.setSideStand(true);
        v.setSpeed(0);
        async.flushMicrotasks();
        expect(c.read(safetyWatchdogProvider).armed, isTrue);
        expect(_logged('apps', 'prompt_return'), isEmpty);
        expect((b.sets.last['att']! as Map)['kind'], 'auto_park');
        b.emit('tap', {'id': 'action'});
        expect(c.read(safetyWatchdogProvider).armed, isFalse);
        async.elapse(const Duration(seconds: 10));
        expect(c.read(vehicleProvider).locked, isFalse);
      });
    });

    test('auto-park without a confirmed island over Maps asks for the dashboard', () {
      island((async, c, b, platform, v) {
        c.read(ridingSettingsProvider.notifier).setAutoLockEnabled(true);
        open(async, c, maps);
        v.setVehicleState(VehicleState.ready);
        v.setSpeed(20);
        v.setSideStand(true);
        v.setSpeed(0);
        async.flushMicrotasks();
        expect(c.read(safetyWatchdogProvider).armed, isFalse);
        expect(_logged('apps', 'prompt_return').single['id'], 'maps');
      });
    });

    test('a critical alert the island confirms stays in the island', () {
      island((async, c, b, platform, v) {
        open(async, c, maps);
        standDown(v);
        async.elapse(const Duration(milliseconds: 50));
        expect((b.sets.last['att']! as Map)['kind'], 'sideStand');
        b.confirm();
        async.elapse(const Duration(seconds: 2));
        expect(platform.broughtToFront, 0);
        expect(_logged('apps', 'emergency_return'), isEmpty);
      });
    });

    test('a critical alert the island does not confirm brings the dashboard forward, with the way back to Maps', () {
      island((async, c, b, platform, v) {
        open(async, c, maps);
        standDown(v);
        async.elapse(DashIsland.confirmWithin);
        expect(_logged('island', 'fallback_return'), hasLength(1));
        expect(_logged('apps', 'emergency_return').single['id'], 'maps');
        expect(platform.broughtToFront, 1);
        expect(c.read(projectionResumeProvider), maps);
      });
    });

    test('thermal runaway always brings the dashboard forward', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, maps);
        b.confirm();
        v.setThermalRunaway(true);
        async.flushMicrotasks();
        expect(platform.broughtToFront, 1);
        expect(_logged('island', 'fallback_return'), isEmpty);
      });
    });

    test('a lock removes the island and brings the lock screen forward', () {
      island((async, c, b, platform, v) {
        open(async, c, maps);
        b.confirm();
        v.setLocked(true);
        async.flushMicrotasks();
        expect(c.read(dashIslandProvider), isNull);
        expect(b.hides.last, 'locked');
        async.elapse(AppManagerNotifier.lockSettle);
        expect(_logged('apps', 'lock_return').single, {'id': 'maps'});
        expect(platform.broughtToFront, 1);
        expect(c.read(promptSurfaceVisibleProvider), isFalse);
      });
    });

    test('an emergency screen takes the display', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, maps);
        v.setAccident(true);
        async.elapse(const Duration(seconds: 2));
        expect(c.read(dashIslandProvider), isNull);
        expect(b.hides.last, 'safety_screen');
        expect(platform.broughtToFront, 1);
      });
    });
  });

  group('prompt surface', () {
    test('a confirmed island over projection is a surface; the own-screen provider is not fooled', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        expect(
          c.read(promptSurfaceVisibleProvider),
          isFalse,
          reason: 'not confirmed yet',
        );
        b.confirm();
        expect(c.read(promptSurfaceVisibleProvider), isTrue);
        expect(c.read(ownScreenVisibleProvider), isFalse);
        b.emit('hidden', {'reason': 'system'});
        expect(c.read(promptSurfaceVisibleProvider), isFalse);
        b.confirm();
        b.emit('stale', {'on': true});
        expect(c.read(promptSurfaceVisibleProvider), isFalse);
      });
    });

    test(
      'a prompt that needs the whole screen still cancels with the island up',
      () {
        island((async, c, b, platform, v) {
          c.listen(passcodeGateProvider, (_, _) {});
          c
              .read(passcodeGateProvider.notifier)
              .request(purpose: 'test', onSuccess: () {});
          expect(c.read(passcodeGateProvider).open, isTrue);
          final surface = c.read(promptSurfaceVisibleProvider.notifier);
          surface.islandShown(true);
          surface.screenShown(false);
          expect(c.read(promptSurfaceVisibleProvider), isTrue);
          expect(c.read(passcodeGateProvider).open, isFalse);
          expect(
            _logged('safety', 'untrusted_cancel').last['reason'],
            'background',
          );
        });
      },
    );

    test('over an app that is not projection it is never a surface', () {
      island((async, c, b, platform, v) {
        c
            .read(appManagerProvider.notifier)
            .trackOutsidePackage('files', 'Files', 'com.example.files');
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        expect(b.sets, isNotEmpty);
        b.confirm();
        expect(c.read(promptSurfaceVisibleProvider), isFalse);
      });
    });

    test('auto-park counts down in the island and Keep riding answers it', () {
      island((async, c, b, platform, v) {
        c.read(ridingSettingsProvider.notifier).setAutoLockEnabled(true);
        open(async, c, auto);
        b.confirm();
        v.setVehicleState(VehicleState.ready);
        v.setSpeed(20);
        v.setSideStand(true);
        v.setSpeed(0);
        async.flushMicrotasks();
        expect(c.read(safetyWatchdogProvider).armed, isTrue);
        expect(_logged('apps', 'prompt_return'), isEmpty);
        final att = b.sets.last['att']! as Map;
        expect(att['kind'], 'auto_park');
        expect(att['action'], 'Keep riding');
        async.elapse(const Duration(seconds: 1));
        expect((b.sets.last['att']! as Map)['badge'], '4');
        b.emit('tap', {'id': 'action'});
        expect(c.read(safetyWatchdogProvider).armed, isFalse);
        expect(_logged('safety', 'watchdog_cancel').last['reason'], 'user');
        async.elapse(const Duration(seconds: 10));
        expect(c.read(vehicleProvider).locked, isFalse);
      });
    });

    test('auto-park cancels when the island is lost mid-countdown', () {
      island((async, c, b, platform, v) {
        c.read(ridingSettingsProvider.notifier).setAutoLockEnabled(true);
        open(async, c, auto);
        b.confirm();
        v.setVehicleState(VehicleState.ready);
        v.setSpeed(20);
        v.setSideStand(true);
        v.setSpeed(0);
        async.elapse(const Duration(seconds: 2));
        b.emit('hidden', {'reason': 'system'});
        expect(c.read(safetyWatchdogProvider).armed, isFalse);
        expect(
          _logged('safety', 'watchdog_cancel').last['reason'],
          'background',
        );
      });
    });

    test(
      'auto-park without a confirmed island asks for the dashboard, as before',
      () {
        island((async, c, b, platform, v) {
          c.read(ridingSettingsProvider.notifier).setAutoLockEnabled(true);
          open(async, c, auto);
          v.setVehicleState(VehicleState.ready);
          v.setSpeed(20);
          v.setSideStand(true);
          v.setSpeed(0);
          async.flushMicrotasks();
          expect(c.read(safetyWatchdogProvider).armed, isFalse);
          expect(_logged('apps', 'prompt_return'), hasLength(1));
        });
      },
    );
  });

  group('messages', () {
    test('an ordinary toast is a line on the island and does not grow it', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        c.read(toastProvider.notifier).show('Bluetooth connected');
        expect(b.sets.last['state'], 'compact');
        expect(
          (b.sets.last['sub']! as Map)['text'],
          'Bluetooth connected',
          reason: 'a line under the row, not the space beside the battery',
        );
        async.elapse(ToastNotifier.defaultDuration);
        expect(b.sets.last['sub'], isNull);
      });
    });

    test('a refusal grows it, and a tap opens the panel with it as the note, without leaving the app', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        c
            .read(toastProvider.notifier)
            .show('Stop to open the trunk', type: ToastType.warning);
        expect(b.sets.last['state'], 'attention');
        expect((b.sets.last['att']! as Map)['badge'], '!');
        b.emit('tap', {'id': 'att'});
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'panel');
        expect(b.sets.last['att'], isNull);
        expect(platform.broughtToFront, 0);
      });
    });

    test('a tap on a critical alert does nothing', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        v.setVehicleState(VehicleState.ready);
        v.setSideStand(true);
        async.elapse(const Duration(milliseconds: 50));
        b.confirm();
        b.emit('tap', {'id': 'att'});
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'attention');
        expect(platform.broughtToFront, 0);
      });
    });

    test('parked Diagnostics reveals Hill Hold and keeps counting if its panel is opened', () {
      island((async, c, b, platform, v) {
        c.read(diagnosticsOpenProvider.notifier).open();
        v.setNotice(hillHoldReleasing.notice(hillHoldNoticeId, secondsLeft: 3));
        async.elapse(Duration.zero);
        expect(b.sets.last['state'], 'attention');
        b.emit('tap', {'id': 'att'});
        v.setNotice(hillHoldReleasing.notice(hillHoldNoticeId, secondsLeft: 2));
        expect(b.sets.last['state'], 'panel');
        expect(b.sets.last['note'], 'Hill hold · Releasing in 2 s');
        v.setNotice(null);
        expect(b.sets.last['note'], isNot(contains('Releasing')));
      });
    });

    test('hill hold uses each countdown update and clears with the vehicle notice', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        for (final seconds in [3, 2, 1]) {
          v.setNotice(hillHoldReleasing.notice(hillHoldNoticeId, secondsLeft: seconds));
          async.elapse(Duration.zero);
          expect((b.sets.last['att'] as Map)['body'], 'Releasing in $seconds s');
        }
        v.setNotice(null);
        async.elapse(Duration.zero);
        expect(b.sets.last['att'], isNull);
      });
    });

    test('the handlebar volume buttons show the level for two seconds', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        v.debugVolume(70);
        expect(b.sets.last['sub'], {'text': 'Volume', 'bar': 0.7});
        expect(b.sets.last['state'], 'compact');
        async.elapse(DashIsland.volumeFor);
        expect(b.sets.last['sub'], isNull);
      });
    });

    // The scooter will not start again until a MoveOS 5 low-battery
    // deration is answered, so it is answered from the island too.
    test('a low-battery deration waits on the island and Got it answers it', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.confirm();
        v.setNotice(const VehicleNotice(189, 'Time to charge', 'Confirm to ride on', AlertPriority.warning,
            action: AlertAction.ackLowBattery));
        async.flushMicrotasks();
        final att = b.sets.last['att']! as Map;
        expect(att['kind'], DashIsland.derationKind);
        expect(att['action'], 'Got it');
        expect(b.sets.last['state'], 'attention', reason: 'not set aside for the panel');
        b.emit('tap', {'id': 'action'});
        async.flushMicrotasks();
        expect(c.read(vehicleProvider).notice, isNull);
        expect(_logged('ui', 'tap').last['target'], 'island-deration-ack');
      });
    });

    // 2026-12-13/14, a Gen 3: an app in front took the head unit to 188 MB
    // free and Android killed the dashboard. Said on the island, with Close.
    test('low memory names the app on the island; Close at a stop closes it', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.confirm();
        c.read(lowMemoryProvider.notifier).simulate(
            const LowMemory(availableMb: 190, critical: false, apps: [MemoryHog('app.intra', 'Intra', 1200)]));
        async.flushMicrotasks();
        final att = b.sets.last['att']! as Map;
        expect(att['kind'], DashIsland.memoryLowKind);
        expect(att['title'], 'Memory low');
        expect(att['body'], 'Intra is using 1.2 GB');
        expect(att['action'], 'Close Intra');
        b.emit('tap', {'id': 'action'});
        async.flushMicrotasks();
        expect(platform.closed, ['app.intra']);
        expect(_logged('ui', 'tap').last['target'], 'island-memory-close');
      });
    });

    test('low memory on the move: said, but no Close until a stop', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        c.read(lowMemoryProvider.notifier).simulate(
            const LowMemory(availableMb: 190, critical: false, apps: [MemoryHog('app.intra', 'Intra', 1200)]));
        async.flushMicrotasks();
        final att = b.sets.last['att']! as Map;
        expect(att['kind'], DashIsland.memoryLowKind);
        expect(att.containsKey('action'), isFalse);
      });
    });

    test('low memory with nothing to close and not critical: the island says nothing', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        b.confirm();
        c.read(lowMemoryProvider.notifier).simulate(const LowMemory(availableMb: 220, critical: false));
        async.flushMicrotasks();
        expect((b.sets.last['att'] as Map?)?['kind'], isNot(DashIsland.memoryLowKind));
      });
    });

    test('a low-battery deration with no island on screen brings the dashboard back, once', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        v.setNotice(const VehicleNotice(188, 'Battery low', 'Confirm to ride on', AlertPriority.warning,
            action: AlertAction.ackLowBattery));
        async.flushMicrotasks();
        expect(_logged('apps', 'prompt_return').single['prompt'], 'deration_ack');
        open(async, c, auto);
        async.flushMicrotasks();
        expect(_logged('apps', 'prompt_return'), hasLength(1), reason: 'the rider went back to the app');
      });
    });

    test('an incoming call shows over a projection app too', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        v.debugCall();
        final att = b.sets.last['att']! as Map;
        expect(att['kind'], 'call');
        expect(att['action'], 'Accept');
        expect(att['action2'], 'Reject');
      });
    });
  });

  group('Android pages opened from Settings', () {
    test('the hotspot page asks for the passcode first, and is refused on the move', () {
      island((async, c, b, platform, v) {
        c.listen(passcodeGateProvider, (_, _) {});
        final apps = c.read(appManagerProvider.notifier);
        ride(v);
        apps.openSystemPage('hotspot', 'Hotspot');
        expect(c.read(passcodeGateProvider).open, isFalse);
        v.setSpeed(0);
        v.setVehicleState(VehicleState.parked);
        apps.openSystemPage('hotspot', 'Hotspot');
        expect(c.read(passcodeGateProvider).open, isTrue);
        expect(
          platform.systemPages,
          isEmpty,
          reason: 'nothing opens before the passcode',
        );
      });
    });
  });

  group('music access', () {
    test('asked once, the first time a projection app is opened; the app opens on the way back', () {
      island((async, c, b, platform, v) {
        platform.notificationAccess = false;
        final apps = c.read(appManagerProvider.notifier);
        apps.launch(auto);
        async.flushMicrotasks();
        expect(platform.systemPages, ['notification_access']);
        expect(platform.launched, isEmpty);
        expect(c.read(outsideAppProvider)?.id, 'system-notification_access');
        apps.onResume();
        async.flushMicrotasks();
        expect(
          c.read(outsideAppProvider),
          auto,
          reason: 'opened whether or not access was given',
        );
        apps.onResume();
        async.flushMicrotasks();
        apps.launch(auto);
        async.flushMicrotasks();
        expect(platform.systemPages, hasLength(1), reason: 'not asked again');
      });
    });

    test('not asked on the move', () {
      island((async, c, b, platform, v) {
        platform.notificationAccess = false;
        ride(v);
        c.read(appManagerProvider.notifier).launch(auto);
        async.flushMicrotasks();
        expect(platform.systemPages, isEmpty);
        expect(c.read(outsideAppProvider), auto);
      });
    });
  });

  group('Chrome preview', () {
    test('with the preview on, the island is built as if CarPlay were in front; off, it is gone', () {
      island((async, c, b, platform, v) {
        ride(v, 37);
        expect(c.read(dashIslandProvider), isNull);
        c.read(islandPreviewProvider.notifier).set('light map');
        final m = c.read(dashIslandProvider)!;
        expect(m.content['app'], 'carplay');
        expect(m.content['speed'], '37');
        c.read(dashIslandProvider.notifier).previewEvent('tap', {'id': 'row'});
        expect(c.read(dashIslandProvider)!.state, 'panel');
        c.read(islandPreviewProvider.notifier).set(null);
        expect(c.read(dashIslandProvider), isNull);
      });
    });

    test('the preview never counts as a prompt surface', () {
      island((async, c, b, platform, v) {
        c.read(islandPreviewProvider.notifier).set('dark map');
        c.read(dashIslandProvider.notifier).previewEvent('shown', {
          'seq': c.read(dashIslandProvider)!.seq,
        });
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        expect(c.read(promptSurfaceVisibleProvider), isFalse);
      });
    });
  });

  group('warnings', () {
    // The speed-limit warning closed the panel under
    // the rider's finger, then stood six seconds in the way of opening it.
    test(
      'a warning does not take an open panel: it is the note in the row',
      () {
        island((async, c, b, platform, v) {
          ride(v);
          open(async, c, auto);
          b.emit('tap', {'id': 'row'});
          async.flushMicrotasks();
          expect(b.sets.last['state'], 'panel');
          v.setTrunkOpen(true);
          async.elapse(const Duration(milliseconds: 50));
          final m = b.sets.last;
          expect(m['state'], 'panel');
          expect(m['att'], isNull);
          expect(m['note'], isNot(''));
          expect(m['noteStrong'], isTrue);
        });
      },
    );

    test('a tap on a warning opens the panel instead of waiting it out', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        v.setTrunkOpen(true);
        async.elapse(const Duration(milliseconds: 50));
        expect(b.sets.last['state'], 'attention');
        b.emit('tap', {'id': 'att'});
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'panel');
        expect(platform.broughtToFront, 0);
      });
    });

    test('the row above a warning opens the panel too', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        v.setTrunkOpen(true);
        async.elapse(const Duration(milliseconds: 50));
        expect(b.sets.last['state'], 'attention');
        b.emit('tap', {'id': 'row'});
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'panel');
      });
    });

    test('a critical alert still takes the island from an open panel', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        v.setVehicleState(VehicleState.ready);
        b.emit('tap', {'id': 'row'});
        async.flushMicrotasks();
        v.setSideStand(true);
        async.elapse(const Duration(milliseconds: 50));
        expect(b.sets.last['state'], 'attention');
        expect((b.sets.last['att']! as Map)['priority'], 'critical');
      });
    });

    // From a rider: it shrank to a coloured dot after six seconds.
    test(
      'a warning stays, in words, for as long as it is true; never a dot',
      () {
        island((async, c, b, platform, v) {
          ride(v);
          open(async, c, auto);
          v.setTrunkOpen(true);
          async.elapse(const Duration(milliseconds: 50));
          expect((b.sets.last['att']! as Map)['kind'], 'trunkOpen');
          async.elapse(const Duration(seconds: 30));
          expect(b.sets.last['state'], 'attention');
          expect((b.sets.last['att']! as Map)['kind'], 'trunkOpen');
          expect(b.sets.every((m) => m['dot'] != true), isTrue);
          v.setTrunkOpen(false);
          async.elapse(const Duration(milliseconds: 50));
          expect(b.sets.last['state'], 'compact');
          expect(b.sets.last['att'], isNull);
        });
      },
    );

    test('the panel over a standing warning closes back to the warning', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        v.setTrunkOpen(true);
        async.elapse(const Duration(milliseconds: 50));
        b.emit('tap', {'id': 'att'});
        async.flushMicrotasks();
        expect(b.sets.last['state'], 'panel');
        expect(b.sets.last['noteStrong'], isTrue);
        async.elapse(const Duration(seconds: 10));
        expect(
          b.sets.last['state'],
          'attention',
          reason: 'the panel closes by itself on the move; the warning is still true',
        );
      });
    });
  });

  group('touch feedback', () {
    const ms = Duration(milliseconds: 1);
    String? subText(Map<String, Object?> m) => (m['sub'] as Map?)?['text'] as String?;
    void clock(FakeAsync async) {
      AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
      addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
    }

    test('the open panel carries when it closes, and a touch on it pushes that back', () {
      island((async, c, b, platform, v) {
        clock(async);
        open(async, c, auto);
        expect(b.sets.last.containsKey('ends_at'), isFalse);
        expect(b.sets.last.containsKey('now'), isFalse);
        b.emit('tap', {'id': 'row'});
        final first = b.sets.last;
        expect(first['state'], 'panel');
        expect(first['ends_ms'], DashIsland.panelAutoClose.inMilliseconds);
        expect((first['ends_at']! as int) - (first['now']! as int), DashIsland.panelAutoClose.inMilliseconds);
        async.elapse(const Duration(seconds: 3));
        b.emit('touch');
        final refilled = b.sets.last;
        expect(refilled['ends_at'], (first['ends_at']! as int) + 3000);
        async.elapse(DashIsland.panelAutoClose);
        expect(b.sets.last['state'], 'compact');
        expect(b.sets.last.containsKey('ends_at'), isFalse);
      });
    });

    test('on the move the panel counts down its five seconds', () {
      island((async, c, b, platform, v) {
        clock(async);
        ride(v);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last['ends_ms'], DashIsland.panelAutoCloseMoving.inMilliseconds);
      });
    });

    test('the idle tuck says "Tucking away", then how to bring it back, the first three times', () {
      island((async, c, b, platform, v) {
        clock(async);
        open(async, c, auto);
        // The hint comes on top of the whole quiet time: taken from it, a new
        // rider saw the row ~2 s, too short to reach Apps (2026-12-07,
        // 2026-12-12).
        final quiet = DashIsland.tuckAfter - DashIsland.tuckWarning;
        for (var i = 0; i < DashIsland.tuckHintsShown; i++) {
          async.elapse(quiet - ms);
          expect(subText(b.sets.last), isNot(DashIsland.tuckingText));
          expect(b.sets.last.containsKey('ends_at'), isFalse);
          async.elapse(ms);
          expect(subText(b.sets.last), DashIsland.tuckingText);
          expect(b.sets.last['ends_ms'], DashIsland.tuckHintFor.inMilliseconds);
          expect((b.sets.last['ends_at']! as int) - (b.sets.last['now']! as int), DashIsland.tuckHintFor.inMilliseconds);
          async.elapse(DashIsland.tuckWarning);
          expect(subText(b.sets.last), 'Pull down to bring it back');
          async.elapse(DashIsland.tuckHintFor - DashIsland.tuckWarning);
          expect(b.sets.last['state'], 'tucked');
          expect(b.sets.last.containsKey('ends_at'), isFalse);
          b.emit('tap', {'id': 'untuck'});
          expect(b.sets.last['state'], 'compact');
        }
        // From the fourth on, only the last second says anything.
        async.elapse(DashIsland.tuckAfter - DashIsland.tuckWarning - ms);
        expect(subText(b.sets.last), isNot(DashIsland.tuckingText));
        async.elapse(ms);
        expect(subText(b.sets.last), DashIsland.tuckingText);
        expect(b.sets.last['ends_ms'], DashIsland.tuckWarning.inMilliseconds);
        async.elapse(DashIsland.tuckWarning);
        expect(b.sets.last['state'], 'tucked');
      });
    });

    test('over the stock dashboard with the helper\'s row, "Tucking away" shows on the island, then the row tucks', () {
      island((async, c, b, platform, v) {
        clock(async);
        b.emit('helper', {'connected': true, 'a11y': true, 'drawsIsland': true, 'version': 5, 'installed': 15});
        c.read(appManagerProvider.notifier).trackOutsideStock();
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        async.flushMicrotasks();
        expect(b.sets.last['pill'], isTrue);
        expect(b.sets.last['ghost'], isTrue, reason: 'only the row, until the tuck is coming');
        expect(b.sets.last['tucking'], isFalse);
        async.elapse(DashIsland.tuckAfter - DashIsland.tuckWarning - ms);
        expect(b.sets.last['ghost'], isTrue, reason: 'the row stays its whole quiet time first');
        async.elapse(ms);
        // Drawn, with its words and the bar running down to the tuck; the
        // helper's row steps aside under it.
        expect(b.sets.last['ghost'], isFalse);
        expect(b.sets.last['tucking'], isTrue);
        expect(subText(b.sets.last), DashIsland.tuckingText);
        expect(b.sets.last['ends_ms'], DashIsland.tuckHintFor.inMilliseconds);
        async.elapse(DashIsland.tuckWarning);
        expect(b.sets.last['ghost'], isFalse);
        expect(subText(b.sets.last), 'Pull down to bring it back');
        async.elapse(DashIsland.tuckHintFor - DashIsland.tuckWarning);
        expect(b.sets.last['state'], 'tucked');
        expect(b.sets.last['tucked'], isTrue);
        expect(b.sets.last['tucking'], isFalse);
        b.emit('tap', {'id': 'untuck'});
        expect(b.sets.last['ghost'], isTrue, reason: 'back to the row alone');
        async.elapse(DashIsland.tuckAfter - DashIsland.tuckWarning - ms);
        expect(b.sets.last['ghost'], isTrue);
        expect(b.sets.last['tucking'], isFalse);
        async.elapse(ms);
        expect(b.sets.last['tucking'], isTrue);
      });
    });

    test('over Android\'s own screens the helper\'s row never tucks idle: it is the only way back', () {
      island((async, c, b, platform, v) {
        clock(async);
        b.emit('helper', {'connected': true, 'a11y': true, 'drawsIsland': true, 'version': 5, 'installed': 15});
        platform.notificationAccess = false;
        c.read(appManagerProvider.notifier).launch(auto);
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        async.flushMicrotasks();
        expect(c.read(outsideAppProvider)?.id, startsWith('system-'));
        expect(b.sets.last['ghost'], isTrue);
        async.elapse(_hintedTuck * 3);
        expect(b.sets.last['ghost'], isTrue);
        expect(b.sets.last['tucking'], isFalse);
        expect(b.sets.last['tucked'], isFalse);
      });
    });

    test('over a parked app with the helper\'s row, the island says it is tucking away too', () {
      island((async, c, b, platform, v) {
        clock(async);
        final weather = appCatalog.firstWhere((a) => a.id == 'weather');
        platform.setInstalled(weather.package);
        b.emit('helper', {'drawsIsland': true, 'connected': true, 'a11y': true});
        open(async, c, weather);
        expect(b.sets.last['ghost'], isTrue);
        async.elapse(DashIsland.tuckAfter - DashIsland.tuckWarning);
        expect(b.sets.last['ghost'], isFalse);
        expect(b.sets.last['tucking'], isTrue);
        expect(subText(b.sets.last), DashIsland.tuckingText);
        async.elapse(DashIsland.tuckHintFor);
        expect(b.sets.last['state'], 'tucked');
      });
    });

    test('tucked to the bottom, the hint says up; a touch while it counts starts again', () {
      island((async, c, b, platform, v) {
        clock(async);
        open(async, c, auto);
        b.emit('edge', {'edge': 'bottom'});
        async.elapse(DashIsland.tuckAfter);
        expect(subText(b.sets.last), 'Pull up to bring it back');
        b.emit('touch');
        expect(subText(b.sets.last), 'Tap for more');
        expect(b.sets.last.containsKey('ends_at'), isFalse);
        async.elapse(_hintedTuck - ms);
        expect(b.sets.last['state'], 'compact');
        async.elapse(ms);
        expect(b.sets.last['state'], 'tucked');
      });
    });

    for (final id in ['trunk', 'row']) {
      test('a touch on "Tucking away" only brings it back: the tap it ends in on $id does nothing else', () {
        island((async, c, b, platform, v) {
          clock(async);
          v.setVehicleState(VehicleState.parked);
          final weather = appCatalog.firstWhere((a) => a.id == 'weather');
          platform.setInstalled(weather.package);
          b.emit('helper', {'drawsIsland': true, 'connected': true, 'a11y': true});
          open(async, c, weather);
          async.elapse(DashIsland.tuckAfter - DashIsland.tuckWarning);
          expect(b.sets.last['tucking'], isTrue);
          expect(b.sets.last['trunk'], isTrue);
          b.emit('touch');
          expect(b.sets.last['state'], 'controls');
          b.emit('tap', {'id': id});
          expect(c.read(vehicleProvider).trunkOpen, isFalse);
          expect(b.sets.last['state'], 'controls', reason: 'no panel either');
          expect(_logged('ui', 'tap'), isEmpty);
          // The next tap acts.
          b.emit('touch');
          b.emit('tap', {'id': id});
          expect(_logged('ui', 'tap'), hasLength(1));
        });
      });
    }

    test('a pull down that begins on "Tucking away" only brings it back too; a pull up still tucks', () {
      island((async, c, b, platform, v) {
        clock(async);
        open(async, c, auto);
        async.elapse(DashIsland.tuckAfter - DashIsland.tuckWarning);
        expect(b.sets.last['tucking'], isTrue);
        b.emit('touch');
        expect(b.sets.last['pulls'], isTrue);
        b.emit('gesture', {'kind': 'pull_down', 'up': 1});
        expect(b.sets.last['state'], 'compact');
        expect(b.sets.last['tucking'], isFalse);
        b.emit('gesture', {'kind': 'pull_down', 'up': 2});
        expect(b.sets.last['state'], 'panel', reason: 'the next pull acts');
        async.elapse(DashIsland.panelAutoClose);
        async.elapse(DashIsland.tuckAfter - DashIsland.tuckWarning);
        expect(b.sets.last['tucking'], isTrue);
        b.emit('touch');
        b.emit('gesture', {'kind': 'pull_up', 'up': 3});
        expect(b.sets.last['state'], 'tucked');
      });
    });

    test('a hold on the move opens nothing and says to move it when stopped, for two seconds', () {
      island((async, c, b, platform, v) {
        ride(v);
        open(async, c, auto);
        b.emit('touch');
        b.emit('gesture', {'kind': 'held_moving', 'up': 1});
        expect(b.sets.last['state'], 'compact');
        expect(subText(b.sets.last), DashIsland.heldMovingText);
        expect(_logged('island', 'gesture').last, {'kind': 'hold_refused_moving', 'from': 'compact', 'shown': true});
        async.elapse(DashIsland.heldMovingFor);
        expect(b.sets.last['sub'], isNull);
        expect(b.sets.last['state'], 'compact');
      });
    });

    test('stopped, a late hold refusal says nothing; a short hold is only logged', () {
      island((async, c, b, platform, v) {
        open(async, c, auto);
        final sent = b.sets.length;
        b.emit('gesture', {'kind': 'held_moving', 'up': 1});
        expect(b.sets.map(subText), isNot(contains(DashIsland.heldMovingText)));
        expect(_logged('island', 'gesture').last['shown'], isFalse);
        b.emit('gesture', {'kind': 'hold_short', 'up': 2});
        expect(b.sets.last['state'], 'compact');
        expect(b.sets.length, sent);
        expect(_logged('island', 'hold').single, {'outcome': 'short', 'from': 'compact', 'moving': false});
        // From an island module that says how long and how far the press was.
        b.emit('gesture', {'kind': 'hold_short', 'up': 3, 'ms': 420, 'travel': 17});
        expect(_logged('island', 'hold').last, {'outcome': 'short', 'from': 'compact', 'ms': 420, 'travel': 17, 'moving': false});
      });
    });

    test('over the stock dashboard the pill says it too', () {
      island((async, c, b, platform, v) {
        ride(v);
        c.read(appManagerProvider.notifier).trackOutsideStock();
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        expect(b.sets.last['pill'], isTrue);
        b.emit('gesture', {'kind': 'held_moving', 'up': 1});
        expect(subText(b.sets.last), DashIsland.heldMovingText);
      });
    });

    test('nothing while locked: no countdown, no hint, no word', () {
      island((async, c, b, platform, v) {
        clock(async);
        open(async, c, auto);
        b.emit('tap', {'id': 'row'});
        expect(b.sets.last.containsKey('ends_at'), isTrue);
        v.setLocked(true);
        async.flushMicrotasks();
        final sent = b.sets.length;
        b.emit('gesture', {'kind': 'held_moving', 'up': 1});
        async.elapse(DashIsland.tuckAfter * 2);
        expect(b.sets.length, sent);
        expect(c.read(dashIslandProvider), isNull);
      });
    });
  });
  group('an app OpenDash did not open, in front of it (FAIL-6, FAIL-4, 2026-12-07)', () {
    const newPipe = InstalledApp(package: 'org.example.clips', label: 'Clips');

    /// Another app (a notification, Android's app info, another app) puts
    /// [front] in front of the dashboard.
    void coveredBy(FakeAsync async, ProviderContainer c, MockPlatformService platform, String? front) {
      platform.frontPackage = front;
      c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
      async.elapse(AppManagerNotifier.frontEvery * 3);
    }

    test('an unknown app is adopted as Apps would open it: the island over it, then riding off brings the dashboard back', () {
      island((async, c, b, platform, v) {
        platform.addLaunchable(newPipe);
        async.flushMicrotasks();
        coveredBy(async, c, platform, newPipe.package);
        final app = c.read(outsideAppProvider);
        expect(app?.id, 'other');
        expect(app?.package, newPipe.package);
        expect(app?.usableWhileRiding, isFalse);
        expect(_logged('apps', 'adopted').single, {'id': 'other', 'auto_return': true});
        expect(c.read(dashIslandProvider), isNotNull, reason: 'the island, with its Apps key, over every app');
        v.setVehicleState(VehicleState.ready);
        async.elapse(const Duration(milliseconds: 50));
        expect((b.sets.last['att'] as Map?)?['title'], 'Shift to Park');
        ride(v, 12);
        async.elapse(const Duration(milliseconds: 50));
        expect(_logged('apps', 'auto_return').single['id'], 'other');
        expect(c.read(toastProvider)?.message, "Clips closed: it isn't for riding");
        expect(platform.broughtToFront, 1);
        async.elapse(AppManagerNotifier.frontEvery * 4);
        expect(_logged('apps', 'adopted'), hasLength(1), reason: 'once, not again every read');
        expect(platform.broughtToFront, 1);
      });
    });

    test('started on the move: the dashboard comes back at once', () {
      island((async, c, b, platform, v) {
        platform.addLaunchable(newPipe);
        ride(v, 30);
        async.flushMicrotasks();
        coveredBy(async, c, platform, newPipe.package);
        expect(_logged('apps', 'auto_return').single, {'id': 'other', 'reason': 'moving'});
        expect(platform.broughtToFront, 1);
      });
    });

    test('a catalogue app is adopted as itself: NewPipe, as in the report, closed on the move', () {
      island((async, c, b, platform, v) {
        final pipe = appCatalog.firstWhere((a) => a.package == 'org.schabi.newpipe');
        platform.setInstalled(pipe.package);
        ride(v, 30);
        async.flushMicrotasks();
        coveredBy(async, c, platform, pipe.package);
        expect(c.read(outsideAppProvider)?.id, pipe.id);
        expect(_logged('apps', 'auto_return').single, {'id': pipe.id, 'reason': 'moving'});
        expect(c.read(toastProvider)?.message, "${pipe.name} closed: it isn't for riding");
      });
    });

    test('an app for the ride is adopted as itself and stays on the move', () {
      island((async, c, b, platform, v) {
        ride(v, 30);
        async.flushMicrotasks();
        coveredBy(async, c, platform, auto.package);
        expect(c.read(outsideAppProvider)?.id, auto.id);
        expect(_logged('apps', 'adopted').single, {'id': auto.id, 'auto_return': false});
        expect(_logged('apps', 'auto_return'), isEmpty);
        expect(platform.broughtToFront, 0);
      });
    });

    test('Android Auto starting after lock returns to the lock screen once per appearance', () {
      island((async, c, b, platform, v) {
        v.setLocked(true);
        coveredBy(async, c, platform, '');
        expect(platform.broughtToFront, 0, reason: 'display off or no foreground package yet');
        platform.frontPackage = auto.package;
        async.elapse(AppManagerNotifier.frontEvery);
        expect(platform.broughtToFront, 0, reason: 'wait for a stable foreground package');
        async.elapse(AppManagerNotifier.frontEvery * 4);
        expect(platform.broughtToFront, 1);
        expect(c.read(outsideAppProvider), isNull);
        expect(c.read(projectionResumeProvider), isNull);

        c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
        coveredBy(async, c, platform, auto.package);
        expect(platform.broughtToFront, 2);
        v.setLocked(false);
        async.elapse(AppManagerNotifier.frontEvery * 2);
        expect(c.read(outsideAppProvider)?.id, auto.id);
        expect(platform.broughtToFront, 2);
      });
    });

    test('one outside app giving way to another, while covered, adopts the new one', () {
      island((async, c, b, platform, v) {
        platform.addLaunchable(newPipe);
        open(async, c, auto);
        ride(v, 30);
        async.flushMicrotasks();
        platform.frontPackage = auto.package;
        async.elapse(AppManagerNotifier.frontEvery * 3);
        expect(c.read(outsideAppProvider)?.id, auto.id);
        expect(_logged('apps', 'adopted'), isEmpty);
        platform.frontPackage = newPipe.package;
        async.elapse(AppManagerNotifier.frontEvery * 3);
        expect(c.read(outsideAppProvider)?.id, 'other');
        expect(_logged('apps', 'adopted').single, {'id': 'other', 'auto_return': true, 'replaced': auto.id});
        expect(_logged('apps', 'auto_return').single['id'], 'other');
      });
    });

    test('never adopted: OpenDash, its helper, Android\'s own screens, the stock dashboard, the scooter\'s software, an app nobody can launch', () {
      for (final front in [
        DashIsland.ownPackage,
        '${DashIsland.ownPackage}.helper',
        'com.android.systemui',
        'android',
        'com.android.settings',
        'com.android.permissioncontroller',
        'com.google.android.permissioncontroller',
        'com.android.packageinstaller',
        'com.google.android.packageinstaller',
        'com.android.intentresolver',
        stockDashboardPackage,
        'com.olaelectric.service',
        'com.example.notlaunchable',
      ]) {
        island((async, c, b, platform, v) {
          if (front != 'com.example.notlaunchable') platform.addLaunchable(InstalledApp(package: front, label: front, system: true));
          async.flushMicrotasks();
          coveredBy(async, c, platform, front);
          expect(c.read(outsideAppProvider), isNull, reason: front);
          expect(_logged('apps', 'adopted'), isEmpty, reason: front);
        });
      }
    });

    test('what the stock dashboard opens stays its own: the way back still stops it', () {
      island((async, c, b, platform, v) {
        platform.addLaunchable(newPipe);
        async.flushMicrotasks();
        c.read(appManagerProvider.notifier).trackOutsideStock();
        coveredBy(async, c, platform, newPipe.package);
        expect(c.read(outsideAppProvider)?.id, CatalogApp.stockDashboardId);
        expect(_logged('apps', 'adopted'), isEmpty);
      });
    });

    test('nothing while locked, without usage access, or with the dashboard in front', () {
      island((async, c, b, platform, v) {
        platform.addLaunchable(newPipe);
        async.flushMicrotasks();
        coveredBy(async, c, platform, null);
        expect(c.read(outsideAppProvider), isNull, reason: 'front unknown: as before');
        v.setLocked(true);
        coveredBy(async, c, platform, newPipe.package);
        expect(c.read(outsideAppProvider), isNull, reason: 'locked');
        v.setLocked(false);
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
        async.elapse(AppManagerNotifier.frontEvery * 3);
        expect(c.read(outsideAppProvider), isNull, reason: 'the dashboard is in front');
        expect(_logged('apps', 'adopted'), isEmpty);
      });
    });
  });
}

class _Learned extends SpeedOverReadNotifier {
  _Learned(this.ratio);
  final double ratio;

  @override
  double build() => ratio;
}
