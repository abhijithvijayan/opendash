import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/dtc_state.dart';
import 'package:opendash/state/error_state.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/sound_settings.dart';
import 'package:opendash/state/toast_state.dart';

/// The mock with HHMIS as the declared source, so its data can go stale.
class _Live extends VehicleNotifier {
  @override
  VehicleData build() => super.build().copyWith(hhmisBacked: true, hhmisConnected: true);

  void stale(bool on) => state = state.copyWith(hhmisStale: on);

  final sent = <String>[];

  @override
  void resetTrip() => sent.add('resetTrip');
  @override
  void setFeature(RidingFeature feature, bool on) => sent.add('feature ${feature.name} $on');
  @override
  void sendRegenMode(RegenMode mode) {
    sent.add('regen ${mode.name}');
    super.sendRegenMode(mode);
  }

  @override
  void sendAlarmSound(int index) => sent.add('alarmSound $index');
  @override
  void sendSafetySensitivity(int level) => sent.add('sensitivity $level');
  @override
  void enterVacationMode() => sent.add('vacation');
  @override
  void acceptHillHoldTerms() => sent.add('hillHoldTerms');
  @override
  void setSoundMood(int mood) => sent.add('mood $mood');
  @override
  void setMotorVolume(int level) => sent.add('motorVolume $level');
  @override
  void setChimeVolume(int level) => sent.add('chimeVolume $level');
  void seen({required bool speed, required bool rpm}) => state = state.copyWith(speedSeen: speed, rpmSeen: rpm);
}

List<Map<String, Object?>> _refusals() =>
    [for (final e in AnalyticsLogger.instance.recent('safety', 'untrusted_refused')) Map<String, Object?>.from(e['data'] as Map)];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(AnalyticsLogger.instance.resetForTest);

  void live(void Function(FakeAsync async, ProviderContainer c, _Live v, MockPlatformService platform) body) {
    fakeAsync((async) {
      final v = _Live();
      final platform = MockPlatformService();
      final c = ProviderContainer(overrides: [
        vehicleProvider.overrideWith(() => v),
        platformServiceProvider.overrideWithValue(platform),
      ]);
      c.listen(toastProvider, (_, _) {});
      c.listen(sessionProvider, (_, _) {});
      c.listen(ridingLockoutProvider, (_, _) {});
      v.setLocked(false);
      v.setVehicleState(VehicleState.parked);
      body(async, c, v, platform);
      c.dispose();
    });
  }

  String? toast(ProviderContainer c) => c.read(toastProvider)?.message;

  group('a speed never reported', () {
    const unseen = VehicleData(
      hhmisBacked: true,
      hhmisConnected: true,
      speedSeen: false,
      rpmSeen: false,
      vehicleState: VehicleState.ready,
    );

    test('is untrusted on an HHMIS feed with the motor on, and says why', () {
      expect(unseen.speedUntrustedReason, 'speed_never_reported');
      expect(unseen.provenStopped, isFalse);
      expect(unseen.copyWith(vehicleState: VehicleState.parked).provenStopped, isTrue, reason: 'Gen 3 sends none while parked');
      expect(unseen.copyWith(speedSeen: true).provenStopped, isTrue);
      expect(unseen.copyWith(rpmSeen: true).provenStopped, isTrue);
      expect(unseen.copyWith(rpmSeen: true, rpm: 1).provenStopped, isFalse);
      expect(unseen.copyWith(hhmisConnected: false).speedUntrustedReason, 'disconnected');
      expect(unseen.copyWith(speedSeen: true), isNot(unseen), reason: 'the flags are part of equality');
    });

    test('the mock is trusted from the start', () {
      expect(const VehicleData().provenStopped, isTrue);
      expect(const VehicleData(hhmisBacked: true, hhmisConnected: true).provenStopped, isTrue);
    });

    test('locks out and refuses commands until it arrives, with the reason in the log', () {
      live((async, c, v, _) {
        c.listen(dtcReadProvider, (_, _) {});
        v.seen(speed: false, rpm: false);
        expect(c.read(vehicleProvider).provenStopped, isTrue, reason: 'parked');
        v.setVehicleState(VehicleState.ready);
        async.elapse(RidingLockout.grace);
        expect(c.read(ridingLockoutProvider), isTrue);
        c.read(dtcReadProvider.notifier).read();
        expect(_refusals().single, {'flow': 'dtc_read', 'reason': 'speed_never_reported'});
        v.seen(speed: true, rpm: false);
        expect(c.read(ridingLockoutProvider), isFalse);
      });
    });
  });

  group('the error card', () {
    void withError(void Function(FakeAsync async, ProviderContainer c, _Live v, MockPlatformService platform) body) {
      live((async, c, v, platform) {
        c.listen(appErrorProvider, (_, _) {});
        c.listen(errorMinimizedProvider, (_, _) {});
        c.listen(crashRecoveryProvider, (_, _) {});
        c.read(appErrorProvider.notifier).report(StateError('boom'));
        body(async, c, v, platform);
      });
    }

    test('stays a chip while riding: a tap says to stop', () {
      withError((async, c, v, _) {
        v.setSpeed(20);
        expect(c.read(errorMinimizedProvider), isTrue);
        c.read(errorMinimizedProvider.notifier).expand();
        expect(c.read(errorMinimizedProvider), isTrue);
        expect(toast(c), 'Stop to see the error');
        v.setSpeed(0);
        c.read(errorMinimizedProvider.notifier).expand();
        expect(c.read(errorMinimizedProvider), isFalse);
      });
    });

    test('a dead vehicle link does not shut the way out: the chip opens and its actions work', () {
      withError((async, c, v, platform) {
        v.stale(true);
        async.elapse(RidingLockout.grace);
        expect(c.read(errorMinimizedProvider), isTrue);
        c.read(errorMinimizedProvider.notifier).expand();
        expect(c.read(errorMinimizedProvider), isFalse);
        c.read(appErrorProvider.notifier).launchStock();
        async.flushMicrotasks();
        expect(platform.launched, [stockDashboardPackage]);
      });
    });

    test('an expanded card minimises when the ride starts', () {
      withError((async, c, v, _) {
        expect(c.read(errorMinimizedProvider), isFalse);
        v.setSpeed(8);
        expect(c.read(errorMinimizedProvider), isTrue);
      });
    });

    test('Launch Stock Dashboard and Safe Mode are refused unless stopped', () {
      withError((async, c, v, platform) {
        final n = c.read(appErrorProvider.notifier);
        v.setSpeed(20);
        n.launchStock();
        async.flushMicrotasks();
        expect(platform.launched, isEmpty);
        expect(toast(c), 'Stop to open the stock dashboard');
        n.safeMode();
        expect(c.read(crashRecoveryProvider).safeMode, isFalse);
        expect(c.read(appErrorProvider), isNotNull, reason: 'the error is not dismissed by a refused action');
        expect(toast(c), 'Stop to use Safe Mode');

        v.setSpeed(0);
        n.launchStock();
        async.flushMicrotasks();
        expect(platform.launched, [stockDashboardPackage]);
        n.safeMode();
        expect(c.read(crashRecoveryProvider).safeMode, isTrue);
        expect(c.read(appErrorProvider), isNull);
      });
    });
  });

  group('settings commands refuse by themselves, whatever the screen does', () {
    void settings(void Function(FakeAsync async, ProviderContainer c, _Live v) body) {
      live((async, c, v, _) {
        c.listen(ridingSettingsProvider, (_, _) {});
        c.listen(soundSettingsProvider, (_, _) {});
        c.listen(tripResetProvider, (_, _) {});
        body(async, c, v);
      });
    }

    final actions = <String, void Function(ProviderContainer)>{
      'trip reset': (c) => c.read(tripResetProvider.notifier).confirm(),
      'feature toggle': (c) {
        c.read(ridingSettingsProvider.notifier).setFeature(RidingFeature.motorCutOff, false);
        c.read(ridingSettingsProvider.notifier).confirmOff();
      },
      'hill hold terms': (c) => c.read(ridingSettingsProvider.notifier).acknowledgeHillHold(),
      'vacation mode': (c) => c.read(ridingSettingsProvider.notifier).confirmVacation(),
      'stand bypass': (c) => c.read(ridingSettingsProvider.notifier).confirmStandBypass(),
      'regen': (c) => c.read(ridingSettingsProvider.notifier).setRegenMode(RegenMode.city),
      'alarm sound': (c) => c.read(ridingSettingsProvider.notifier).setAlarmSound(AlarmSound.values.last),
      'sensitivity': (c) => c.read(ridingSettingsProvider.notifier).setDetectionSensitivity(DetectionSensitivity.values.last),
      'sound preset': (c) => c.read(soundSettingsProvider.notifier).setPreset(SoundPreset.values.last),
      'motor volume': (c) => c.read(soundSettingsProvider.notifier).setMotorVolume(7),
      'chime volume': (c) => c.read(soundSettingsProvider.notifier).setChimeVolume(93),
    };

    const ridingSettings = {'feature toggle', 'hill hold terms', 'vacation mode', 'stand bypass', 'regen', 'alarm sound', 'sensitivity'};
    for (final MapEntry(key: name, value: act) in actions.entries) {
      test('$name: nothing is sent or changed while moving, it goes out when stopped', () {
        settings((async, c, v) {
          final riding = c.read(ridingSettingsProvider);
          final sound = c.read(soundSettingsProvider);
          v.setSpeed(30);
          act(c);
          async.flushMicrotasks();
          expect(v.sent, isEmpty);
          expect(toast(c), startsWith('Stop to '));
          expect(c.read(ridingSettingsProvider).toJson(), riding.toJson());
          expect(c.read(ridingSettingsProvider).features, riding.features);
          expect(c.read(soundSettingsProvider).toJson(), sound.toJson());

          v.setSpeed(0);
          // Riding settings change the motor and brakes: stopped with the
          // motor on is not enough, they wait for Park.
          if (ridingSettings.contains(name)) {
            act(c);
            async.flushMicrotasks();
            expect(v.sent, isEmpty, reason: '$name with the motor on');
            expect(toast(c), parkForRidingSettings);
            v.setVehicleState(VehicleState.parked);
            async.flushMicrotasks();
          }
          act(c);
          async.flushMicrotasks();
          expect(v.sent, isNotEmpty);
        });
      });
    }

    test('refused on data that cannot prove a standstill, with the reason in the log', () {
      settings((async, c, v) {
        v.stale(true);
        c.read(tripResetProvider.notifier).confirm();
        expect(v.sent, isEmpty);
        expect(toast(c), untrustedDataMessage);
        expect(_refusals().single, {'flow': 'trip_reset', 'reason': 'stale'});
      });
    });

    test("the phone app's regen request still goes out on the move, as on stock", () {
      settings((async, c, v) {
        v.setSpeed(30);
        v.companionRequestHandler!(2);
        expect(v.sent, ['regen city']);
      });
    });
  });

  group('reading the fault codes from the ECUs', () {
    test('is refused while moving: nothing goes on the bus', () {
      live((async, c, v, _) {
        c.listen(dtcReadProvider, (_, _) {});
        v.setSpeed(30);
        c.read(dtcReadProvider.notifier).read();
        expect(c.read(dtcReadProvider).loading, isFalse);
        expect(toast(c), 'Stop to read the fault codes');
      });
    });

    test('is refused on data that cannot prove a standstill', () {
      live((async, c, v, _) {
        c.listen(dtcReadProvider, (_, _) {});
        v.stale(true);
        c.read(dtcReadProvider.notifier).read();
        expect(c.read(dtcReadProvider).loading, isFalse);
        expect(toast(c), untrustedDataMessage);
        expect(_refusals().single, {'flow': 'dtc_read', 'reason': 'stale'});
      });
    });

    test('starts when stopped', () {
      live((async, c, v, _) {
        c.listen(dtcReadProvider, (_, _) {});
        c.read(dtcReadProvider.notifier).read();
        expect(c.read(dtcReadProvider).loading, isTrue);
        expect(toast(c), isNull);
      });
    });
  });
}
