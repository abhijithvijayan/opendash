import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/bt_bridge.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/stock.dart';

class _Hpms extends BtBridge {
  final writes = <Object?>[];

  @override
  Stream<dynamic> events() => const Stream.empty();

  @override
  Future<Object?> invoke(String method, [Object? args]) async {
    if (method == 'riderIdentity') return {'key': 'aa01', 'type': 'OWNER'};
    if (method == 'profileUpdateInt') writes.add(args);
    return true;
  }
}

/// A scooter unlocked and standing, on [software].
class _Scooter {
  _Scooter(this.async, {String software = 'gen1-moveos4-4.6.14'}) {
    AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
    container = ProviderContainer(overrides: [
      btBridgeProvider.overrideWithValue(hpms),
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(
            identity: stockIdentity(software),
            events: const Stream.empty(),
            invoke: (method, args) async {
              if (method == 'sendIntCmd' && args is Map) ints.add('${args['cmd']}=${args['value']}');
              return true;
            },
          )),
    ]);
    container.listen(ridingSettingsProvider, (_, _) {});
    container.listen(autoThemeProvider, (_, _) {});
    vehicle.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1, 'INT_VEHICLE_SPEED': 0});
    vehicle.allowUnchecked();
    for (var i = 0; i < 6; i++) {
      vehicle.onEvent({'INT_VEHICLE_SPEED': 0});
      async.elapse(const Duration(milliseconds: 500));
    }
    ints.clear();
  }

  final FakeAsync async;
  final hpms = _Hpms();
  final ints = <String>[];
  late final ProviderContainer container;

  AidlVehicleNotifier get vehicle => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;

  List<String> get themeSends => ints.where((s) => s.startsWith('INT_THEME_UPDATE')).toList();

  void event(Map<String, Object?> e) {
    vehicle.onEvent(e);
    async.flushMicrotasks();
  }
}

void main() {
  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetForTest();
    await PrefsService.init();
    debugUseAidlVehicle = true;
  });

  tearDown(() {
    debugUseAidlVehicle = null;
    AnalyticsLogger.instance.monoOverride = null;
    PrefsService.resetForTest();
  });

  group('the theme goes to the rider\'s profile as the stock dashboard sends it', () {
    for (final software in ['gen1-moveos4-4.6.14', 'gen1-moveos5-5.0.2', 'gen2-moveos5-5.0.4', 'gen3-moveos5-7.1.30']) {
      test('$software: Light 0, Dark 1, Auto 2, on the rider\'s pick only', () {
        fakeAsync((async) {
          final s = _Scooter(async, software: software);
          final styles = s.container.read(dayNightStylesProvider.notifier);
          styles.setAppearance(Appearance.dark, source: 'test');
          styles.setAppearance(Appearance.light, source: 'test');
          styles.setAppearance(Appearance.auto, source: 'test');
          async.flushMicrotasks();
          expect(s.themeSends, ['INT_THEME_UPDATE=1', 'INT_THEME_UPDATE=0', 'INT_THEME_UPDATE=2']);
        });
      });
    }

    test('nothing goes when auto switches the look, nor when the profile replays its theme', () {
      fakeAsync((async) {
        final s = _Scooter(async);
        s.container.read(dayNightStylesProvider.notifier).setAppearance(Appearance.auto, source: 'test');
        s.ints.clear();
        s.container.read(autoDarkModeProvider.notifier).setMode(AutoThemeMode.off, toast: false);
        s.container.read(autoDarkModeProvider.notifier).setMode(AutoThemeMode.timeBased, toast: false);
        s.event({'INT_PROFILE_THEME_UPDATE': 1});
        async.elapse(const Duration(minutes: 2));
        expect(s.themeSends, isEmpty);
      });
    });
  });

  group('indicator auto-off is saved to the rider\'s profile, as the stock dashboard does on the answer', () {
    test('the rider\'s switch, once the vehicle service has taken it', () {
      fakeAsync((async) {
        final s = _Scooter(async);
        s.container.read(ridingSettingsProvider.notifier).setFeature(RidingFeature.autoTurnOff, false);
        async.flushMicrotasks();
        expect(s.ints, contains('AUTO_INDICATOR_TURNOFF_TOGGLE=0'));
        expect(s.hpms.writes, isEmpty, reason: 'not before the answer');
        s.event({'BOOL_AUTO_INDICATOR_TURNOFF_TOGGLE_STAT': true});
        expect(s.hpms.writes, [
          {'cmd': 'INT_AUTO_INDICATOR', 'value': 0},
        ]);
      });
    });

    test('not when the vehicle refused, not on an answer nobody asked for, never on the replay', () {
      fakeAsync((async) {
        final s = _Scooter(async);
        s.event({'BOOL_AUTO_INDICATOR_TURNOFF_TOGGLE_STAT': true});
        s.event({'BOOL_AUTO_INDICATOR_PERSIST_TURNOFF_TOGGLE_STAT': false});
        s.event({'BOOL_AUTO_INDICATOR_PERSIST_TURNOFF_TOGGLE_STAT': true});
        s.container.read(ridingSettingsProvider.notifier).setFeature(RidingFeature.autoTurnOff, false);
        s.event({'BOOL_AUTO_INDICATOR_TURNOFF_TOGGLE_STAT': false});
        expect(s.hpms.writes, isEmpty);
      });
    });
  });

  test('brightness: a drag and auto brightness are not saved to the profile, the rider\'s release is', () {
    fakeAsync((async) {
      final calls = <Object?>[];
      final s = _Scooter(async);
      s.container.read(brightnessProvider.notifier).set(40, persist: false);
      s.container.read(brightnessProvider.notifier).set(45);
      async.flushMicrotasks();
      for (final e in AnalyticsLogger.instance.recent('hhmis', 'cmd_send')) {
        final d = e['data']! as Map;
        if (d['type'] == 'setBrightness') calls.add(d['persist']);
      }
      expect(calls, [false, true]);
    });
  });
}
