import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/bt_bridge.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/rider_prefs.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/state/greeting_state.dart';
import 'package:opendash/state/rider_state.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_offer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/stock.dart';

/// HPMS as the bridge reaches it: each `riderIdentity` waits for [answer].
class _Hpms extends BtBridge {
  Completer<Object?>? pending;
  final calls = <String>[];

  void answer(String? key, String? type, [String? name]) => pending!.complete({'key': key, 'type': type, 'name': name});

  @override
  Stream<dynamic> events() => const Stream.empty();

  @override
  Future<Object?> invoke(String method, [Object? args]) {
    calls.add('$method${args == null ? '' : ' $args'}');
    if (method == 'riderIdentity') return (pending = Completer<Object?>()).future;
    return Future.value(true);
  }
}

class _Scooter {
  _Scooter(this.async) {
    AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
    container = ProviderContainer(overrides: [
      btBridgeProvider.overrideWithValue(hpms),
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(
            identity: stockIdentity('gen1-moveos5-5.0.2'),
            events: const Stream.empty(),
            invoke: (method, args) async {
              sent.add(method);
              return true;
            },
          )),
    ]);
    container.listen(screenStateProvider, (_, _) {});
    container.listen(greetingProvider, (_, _) {});
    vehicle.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_SPEED': 0});
    async.elapse(const Duration(seconds: 3));
  }

  final FakeAsync async;
  final hpms = _Hpms();
  final sent = <String>[];
  late final ProviderContainer container;

  AidlVehicleNotifier get vehicle => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;
  ScreenState get screen => container.read(screenStateProvider);

  void unlock() {
    vehicle.onEvent({'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1, 'INT_VEHICLE_SPEED': 0});
    async.flushMicrotasks();
  }

  void lock() {
    vehicle.onEvent({'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_ESCL_STATUS': 3});
    async.flushMicrotasks();
  }

  void answer(String? key, String? type, [String? name]) {
    hpms.answer(key, type, name);
    async.flushMicrotasks();
  }

  String? get greeting => container.read(greetingProvider);

  /// Time passing with HHMIS still talking, so the data never goes stale.
  void wait(Duration d) {
    final end = async.elapsed + d;
    while (async.elapsed < end) {
      async.elapse(const Duration(milliseconds: 250));
      vehicle.onEvent({'INT_VEHICLE_SPEED': 0});
    }
    async.flushMicrotasks();
  }

  void fail() {
    hpms.pending!.completeError(Exception('no HPMS'));
    async.flushMicrotasks();
  }
}

/// Past the greeting, and past the window in which a PARK after
/// PROJECT_LOADED is taken for its echo, so the next unlock is one.
final _quiet = AidlVehicleNotifier.projectLoadedEchoUntil + const Duration(seconds: 1);

void main() {
  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({PrefsKeys.use24h: true, PrefsKeys.brightness: 60});
    PrefsService.resetForTest();
    await PrefsService.init();
    debugUseAidlVehicle = true;
  });

  tearDown(() {
    debugUseAidlVehicle = null;
    AnalyticsLogger.instance.monoOverride = null;
    PrefsService.resetForTest();
  });

  test('the owner unlocking keeps the settings as they are, and is remembered as the owner', () {
    fakeAsync((async) {
      final s = _Scooter(async);
      expect(s.container.read(use24HourProvider), isTrue);
      s.unlock();
      expect(s.hpms.calls, ['riderIdentity', 'riderIdentity']);
      expect(s.screen, ScreenState.locked, reason: 'held until the rider is known');
      s.answer('aa01', 'OWNER');
      expect(s.screen, ScreenState.parked);
      expect(PrefsService.rider, 'aa01');
      expect(PrefsService.getString(PrefsKeys.riderOwner, ''), 'aa01');
      expect(s.container.read(use24HourProvider), isTrue);
    });
  });

  test('another rider gets their own settings before the dash shows, starting from the owner\'s', () {
    fakeAsync((async) {
      final s = _Scooter(async);
      s.unlock();
      s.answer('aa01', 'OWNER');
      s.lock();
      s.unlock();
      s.answer('bb02', 'SECONDARY');
      expect(PrefsService.rider, 'bb02');
      expect(s.container.read(use24HourProvider), isTrue, reason: 'a copy of the owner\'s');
      expect(s.screen, ScreenState.locked, reason: 'held while the new look eases in');
      async.elapse(RiderNotifier.settle);
      expect(s.screen, ScreenState.parked);

      s.container.read(use24HourProvider.notifier).set(false);
      s.lock();
      s.unlock();
      s.answer('aa01', 'OWNER');
      expect(s.container.read(use24HourProvider), isTrue, reason: 'the owner\'s own');
      s.lock();
      s.unlock();
      s.answer('bb02', 'SECONDARY');
      expect(s.container.read(use24HourProvider), isFalse, reason: 'the rider\'s own');
    });
  });

  test('at each bind HPMS is asked once, locked or not, without holding anything', () {
    fakeAsync((async) {
      final s = _Scooter(async);
      expect(s.hpms.calls, ['riderIdentity']);
      expect(s.container.read(riderProvider), isFalse);
      s.answer('bb02', 'SECONDARY');
      expect(PrefsService.rider, 'bb02', reason: 'HPMS\'s current rider is the last one to unlock');
      expect(s.screen, ScreenState.locked);
    });
  });

  test('a rider that cannot be read leaves the settings and lets the dash show after the hold', () {
    fakeAsync((async) {
      final s = _Scooter(async);
      s.unlock();
      expect(s.screen, ScreenState.locked);
      async.elapse(RiderNotifier.holdMax);
      expect(s.screen, ScreenState.parked);
      s.answer(null, null);
      expect(PrefsService.rider, RiderPrefs.pending);
    });
  });

  test('the brightness the scooter already replayed for the new rider is kept', () {
    fakeAsync((async) {
      final s = _Scooter(async);
      s.unlock();
      s.answer('aa01', 'OWNER');
      s.lock();
      s.unlock();
      s.vehicle.onEvent({'INT_VEHICLE_BRIGHTNESS': 25});
      async.flushMicrotasks();
      s.answer('bb02', 'SECONDARY');
      expect(s.container.read(brightnessProvider), 25);
      expect(PrefsService.getInt(PrefsKeys.brightness, 0), 25);
    });
  });

  test('riding switches the scooter replayed before the switch win over the stored ones', () {
    fakeAsync((async) {
      final s = _Scooter(async);
      s.container.listen(ridingSettingsProvider, (_, _) {});
      s.unlock();
      s.answer('aa01', 'OWNER');
      s.lock();
      s.unlock();
      final before = s.container.read(ridingSettingsProvider).isOn(RidingFeature.smartDrl);
      s.vehicle.onEvent({'BOOL_SMART_DRL_PERSIST_TOGGLE_STAT': !before});
      async.flushMicrotasks();
      s.answer('bb02', 'SECONDARY');
      expect(s.container.read(ridingSettingsProvider).isOn(RidingFeature.smartDrl), !before);
    });
  });

  test('nothing about the rider reaches the log but whether it was the owner', () {
    fakeAsync((async) {
      final s = _Scooter(async);
      s.unlock();
      s.answer('bb02', 'SECONDARY');
      final lines = AnalyticsLogger.instance.recent('rider', 'check');
      expect(lines, isNotEmpty);
      expect(lines.toString(), isNot(contains('bb02')));
      expect(lines.toString(), isNot(contains('SECONDARY')));
    });
  });

  test('a new rider gets the welcome tour; the owner who has seen it does not', () {
    fakeAsync((async) {
      final s = _Scooter(async);
      s.unlock();
      s.answer('aa01', 'OWNER');
      expect(s.container.read(welcomeTourProvider), isFalse);
      s.lock();
      s.unlock();
      s.answer('bb02', 'SECONDARY');
      expect(s.container.read(welcomeTourProvider), isTrue);
    });
  });

  group('reset my dashboard settings', () {
    _Scooter asRider(FakeAsync async) {
      final s = _Scooter(async);
      s.unlock();
      s.answer('aa01', 'OWNER');
      s.lock();
      s.unlock();
      s.answer('bb02', 'SECONDARY');
      s.wait(RiderNotifier.settle);
      s.container.listen(riderResetPromptProvider, (_, _) {});
      return s;
    }

    test('the rider in use goes back to the app\'s defaults, the owner keeps theirs, and nothing is sent', () {
      fakeAsync((async) {
        final s = asRider(async);
        s.container.read(ridingSettingsProvider.notifier);
        expect(s.container.read(use24HourProvider), isTrue, reason: 'the owner\'s, copied');
        s.sent.clear();
        s.container.read(riderResetPromptProvider.notifier).ask();
        expect(s.container.read(riderResetPromptProvider), isTrue);
        s.container.read(riderResetPromptProvider.notifier).confirm();
        async.flushMicrotasks();
        expect(s.container.read(riderResetPromptProvider), isFalse);
        expect(s.container.read(use24HourProvider), isFalse, reason: 'the app\'s default');
        expect(s.container.read(ridingSettingsProvider).speedLimitEnabled, isTrue);
        expect(s.container.read(welcomeTourProvider), isTrue);
        expect(s.sent, isEmpty, reason: 'no vehicle command');
        expect(AnalyticsLogger.instance.recent('rider', 'reset').single['data'], {'owner': false});

        s.lock();
        s.unlock();
        s.answer('aa01', 'OWNER');
        expect(s.container.read(use24HourProvider), isTrue, reason: 'the owner\'s own');
      });
    });

    test('not while riding, and a ride closes the confirm', () {
      fakeAsync((async) {
        final s = asRider(async);
        s.container.read(riderResetPromptProvider.notifier).ask();
        s.vehicle.onEvent({'INT_VEHICLE_SPEED': 20});
        async.flushMicrotasks();
        expect(s.container.read(riderResetPromptProvider), isFalse);
        s.container.read(riderResetPromptProvider.notifier).ask();
        expect(s.container.read(riderResetPromptProvider), isFalse);
        s.container.read(riderProvider.notifier).resetToDefaults();
        async.flushMicrotasks();
        expect(AnalyticsLogger.instance.recent('rider', 'reset'), isEmpty);
        expect(s.container.read(use24HourProvider), isTrue);
      });
    });

    test('Cancel changes nothing', () {
      fakeAsync((async) {
        final s = asRider(async);
        s.container.read(riderResetPromptProvider.notifier).ask();
        s.container.read(riderResetPromptProvider.notifier).cancel();
        async.flushMicrotasks();
        expect(s.container.read(riderResetPromptProvider), isFalse);
        expect(s.container.read(use24HourProvider), isTrue);
        expect(AnalyticsLogger.instance.recent('rider', 'reset'), isEmpty);
      });
    });
  });

  group('greeting', () {
    test('each rider is greeted at their own first unlock of the boot, once', () {
      fakeAsync((async) {
        final s = _Scooter(async);
        s.answer(null, null);
        s.vehicle.onEvent({'STR_PROFILE_USER_NAME': 'Asha'});
        async.flushMicrotasks();
        s.unlock();
        expect(s.greeting, isNull, reason: 'not before the rider is known');
        s.answer('aa01', 'OWNER', 'Someone Else');
        expect(s.greeting, endsWith(', Asha'), reason: 'the owner\'s name as before');
        s.wait(_quiet);
        expect(s.greeting, isNull);

        s.lock();
        s.unlock();
        s.answer('bb02', 'SECONDARY', '  Ravi Kumar ');
        expect(s.greeting, endsWith(', Ravi Kumar'), reason: 'the name HPMS holds for them');
        s.wait(_quiet);
        expect(s.greeting, isNull);

        s.lock();
        s.unlock();
        s.answer('aa01', 'OWNER');
        expect(s.greeting, isNull, reason: 'the owner was greeted this boot');
        s.wait(RiderNotifier.settle);
        s.lock();
        s.unlock();
        s.answer('bb02', 'SECONDARY', 'Ravi Kumar');
        expect(s.greeting, isNull, reason: 'so was this rider');
      });
    });

    test('a long name is cut, and no name greets without one', () {
      fakeAsync((async) {
        final s = _Scooter(async);
        s.answer('aa01', 'OWNER');
        s.unlock();
        s.answer('aa01', 'OWNER');
        expect(s.greeting, isNot(contains(',')), reason: 'no owner name sent');
        s.lock();
        s.unlock();
        s.answer('bb02', 'SECONDARY', 'A' * 40);
        expect(s.greeting, endsWith(', ${'A' * 24}'));
        s.wait(_quiet);
        s.lock();
        s.unlock();
        s.answer('cc03', 'SECONDARY', '   ');
        expect(s.greeting, isNotNull);
        expect(s.greeting, isNot(contains(',')));
      });
    });

    test('a rider that cannot be read is still greeted, with the profile name, once', () {
      fakeAsync((async) {
        final s = _Scooter(async);
        s.answer(null, null);
        s.vehicle.onEvent({'STR_PROFILE_USER_NAME': 'Asha'});
        async.flushMicrotasks();
        s.unlock();
        s.fail();
        expect(s.greeting, endsWith(', Asha'));
        s.wait(_quiet);
        s.lock();
        s.unlock();
        s.fail();
        expect(s.greeting, isNull);
      });
    });

    test('a rider\'s name is neither logged nor stored', () {
      fakeAsync((async) {
        final s = _Scooter(async);
        s.unlock();
        s.answer('bb02', 'SECONDARY', 'Ravi Kumar');
        expect(s.greeting, contains('Ravi Kumar'));
        expect(AnalyticsLogger.instance.recent('rider').toString(), isNot(contains('Ravi')));
        expect(AnalyticsLogger.instance.recent('greeting').toString(), isNot(contains('Ravi')));
        Map<String, Object?>? disk;
        SharedPreferences.getInstance().then((p) => disk = {for (final k in p.getKeys()) k: p.get(k)});
        async.flushMicrotasks();
        expect(disk.toString(), isNot(contains('Ravi')));
      });
    });
  });
}
