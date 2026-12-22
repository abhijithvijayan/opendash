import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/sound_settings.dart';
import 'package:opendash/state/toast_state.dart';
import '../helpers/stock.dart';

/// What the dashboard shows against what the scooter did: the stored sound
/// mood, the hazard lights and the DIY mode a ride should start in.
class _Harness {
  _Harness() {
    container = ProviderContainer(overrides: [
      platformServiceProvider.overrideWithValue(MockPlatformService()),
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(
            identity: stockIdentity('gen1-moveos5-5.0.2'),
            events: events.stream,
            invoke: (m, a) async {
              calls.add('$m $a');
              return true;
            },
          )),
    ]);
  }

  final events = StreamController<dynamic>();
  final calls = <String>[];
  late final ProviderContainer container;

  AidlVehicleNotifier get notifier => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;

  void dispose() {
    container.dispose();
    events.close();
  }
}

List<Map<String, Object?>> _data(String cat, String evt) =>
    [for (final e in AnalyticsLogger.instance.recent(cat, evt)) (e['data']! as Map).cast<String, Object?>()];

const _parked = {'_connected': true, 'INT_VEHICLE_STATE': HhmisCmd.vehicleStatePark};

void main() {
  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    PrefsService.resetForTest();
  });

  group('the stored sound mood', () {
    test('the scooter\'s mood is selected and nothing is sent back', () async {
      final h = _Harness();
      h.notifier.onEvent({..._parked, 'INT_PROFILE_MODE_UPDATE': SoundPreset.vintage.moodId});
      await Future<void>.delayed(Duration.zero);
      final s = h.container.read(soundSettingsProvider);
      expect((s.preset, s.care), (SoundPreset.vintage, false));
      expect(h.calls.where((c) => c.contains('INT_MODE_UPDATE')), isEmpty);
      expect(_data('hhmis', 'sound_mood').single, {'mood': 1});
      h.dispose();
    });

    test('Care is its own state, not one of the three cards; a rider\'s pick ends it', () async {
      final h = _Harness();
      h.notifier.onEvent({..._parked, 'INT_PROFILE_MODE_UPDATE': SoundPreset.careMoodId});
      expect(h.container.read(soundSettingsProvider).care, isTrue);
      h.notifier.onEvent({'INT_PROFILE_MODE_UPDATE': 9});
      expect(h.container.read(soundSettingsProvider).care, isTrue, reason: 'an id stock does not have changes nothing');
      h.container.read(soundSettingsProvider.notifier).setPreset(SoundPreset.eclipse);
      await Future<void>.delayed(Duration.zero);
      expect(h.container.read(soundSettingsProvider).care, isFalse);
      expect(h.calls.last, 'sendIntCmd {cmd: INT_MODE_UPDATE, value: 0}');
      h.dispose();
    });
  });

  group('hazard read-back', () {
    test('flashing within the window confirms an on', () {
      fakeAsync((async) {
        final h = _Harness();
        h.notifier.onEvent(_parked);
        h.notifier.toggleHazard();
        async.elapse(const Duration(milliseconds: 800));
        h.notifier.onEvent({'BOOL_LEFT_INDICATOR_STATUS': true});
        async.elapse(AidlVehicleNotifier.hazardEcho);
        expect(h.container.read(vehicleProvider).hazard, isTrue);
        expect(_data('hazard', 'confirm').single['ok'], isTrue);
        expect(h.container.read(toastProvider)?.message, isNot('Scooter did not confirm hazard'));
        h.dispose();
      });
    });

    test('no flashing: the button goes back off with a toast, and nothing is sent again', () {
      fakeAsync((async) {
        final h = _Harness();
        h.notifier.onEvent(_parked);
        h.notifier.toggleHazard();
        async.flushMicrotasks();
        final sent = h.calls.where((c) => c.contains('HAZARD')).length;
        async.elapse(AidlVehicleNotifier.hazardEcho);
        expect(h.container.read(vehicleProvider).hazard, isFalse);
        expect(h.container.read(toastProvider)?.message, 'Scooter did not confirm hazard');
        expect(_data('hazard', 'confirm').single, {'asked': true, 'ok': false, 'ms': null});
        expect(h.calls.where((c) => c.contains('HAZARD')).length, sent);
        h.dispose();
      });
    });

    test('an off with the lamps still flashing at the end shows on again; one that stops stays off', () {
      fakeAsync((async) {
        final h = _Harness();
        h.notifier.onEvent(_parked);
        h.notifier.toggleHazard();
        h.notifier.onEvent({'BOOL_LEFT_INDICATOR_STATUS': true});
        async.elapse(AidlVehicleNotifier.hazardEcho);
        async.elapse(VehicleNotifier.indicatorThrottle);

        h.notifier.toggleHazard();
        expect(h.container.read(vehicleProvider).hazard, isFalse);
        async.elapse(const Duration(milliseconds: 1800));
        h.notifier.onEvent({'BOOL_RIGHT_INDICATOR_STATUS': true});
        async.elapse(const Duration(milliseconds: 800));
        expect(h.container.read(vehicleProvider).hazard, isTrue);
        expect(_data('hazard', 'confirm').last['ok'], isFalse);

        async.elapse(VehicleNotifier.indicatorThrottle);
        h.notifier.onEvent({'BOOL_LEFT_INDICATOR_STATUS': false, 'BOOL_RIGHT_INDICATOR_STATUS': false});
        h.notifier.toggleHazard();
        async.elapse(const Duration(milliseconds: 500));
        h.notifier.onEvent({'BOOL_LEFT_INDICATOR_STATUS': true});
        h.notifier.onEvent({'BOOL_LEFT_INDICATOR_STATUS': false});
        async.elapse(AidlVehicleNotifier.hazardEcho);
        expect(h.container.read(vehicleProvider).hazard, isFalse, reason: 'a last blink early on is not still flashing');
        expect(_data('hazard', 'confirm').last['ok'], isTrue);
        h.dispose();
      });
    });
  });

  test('"Start in this mode" on and the first READY after unlock not in it within 3 s: logged, nothing shown', () {
    fakeAsync((async) {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': HhmisCmd.vehicleStateLock, 'DEFAULT_RIDE_MODE': 1});
      h.notifier.onEvent({'INT_VEHICLE_STATE': HhmisCmd.vehicleStatePark});
      h.notifier.onEvent({'INT_VEHICLE_STATE': HhmisCmd.vehicleStateMotorOn, 'STR_VEHICLE_DRIVE_MODE': 'NORMAL'});
      async.elapse(AidlVehicleNotifier.diyStartWithin);
      expect(_data('diy', 'start_mode_missed').single, {'mode': 'NORMAL'});

      AnalyticsLogger.instance.resetForTest();
      h.notifier.onEvent({'INT_VEHICLE_STATE': HhmisCmd.vehicleStatePark});
      h.notifier.onEvent({'INT_VEHICLE_STATE': HhmisCmd.vehicleStateMotorOn});
      async.elapse(AidlVehicleNotifier.diyStartWithin);
      expect(_data('diy', 'start_mode_missed'), isEmpty, reason: 'only the first READY after an unlock');

      h.notifier.onEvent({'INT_VEHICLE_STATE': HhmisCmd.vehicleStateLock});
      h.notifier.onEvent({'INT_VEHICLE_STATE': HhmisCmd.vehicleStatePark});
      h.notifier.onEvent({'INT_VEHICLE_STATE': HhmisCmd.vehicleStateMotorOn});
      async.elapse(const Duration(seconds: 1));
      h.notifier.onEvent({'STR_VEHICLE_DRIVE_MODE': 'CUSTOM'});
      async.elapse(AidlVehicleNotifier.diyStartWithin);
      expect(_data('diy', 'start_mode_missed'), isEmpty);
      h.dispose();
    });
  });
}
