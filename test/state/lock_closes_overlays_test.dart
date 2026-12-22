import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/bt_settings.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/media_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/qr_card.dart';
import 'package:opendash/state/recovery_panel.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/scooter_restart.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/toast_state.dart';

/// Nothing of OpenDash's own stays over the lock screen, and nothing can be
/// opened there: every screen, dialog and prompt closes when the scooter
/// locks, and what it was waiting to do is dropped.
void main() {
  setUp(AnalyticsLogger.instance.resetForTest);

  void unlocked(void Function(FakeAsync async, ProviderContainer c, VehicleNotifier v) body) {
    fakeAsync((async) {
      final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(MockPlatformService())]);
      final v = c.read(vehicleProvider.notifier);
      c.listen(toastProvider, (_, _) {});
      c.listen(sessionProvider, (_, _) {});
      c.listen(ridingLockoutProvider, (_, _) {});
      // The mock's simulated boot.
      async.elapse(const Duration(seconds: 3));
      v.setLocked(false);
      v.setVehicleState(VehicleState.parked);
      for (final p in [
        settingsScreenOpenProvider, appLauncherOpenProvider, diagnosticsOpenProvider, btScreenOpenProvider,
        otaScreenOpenProvider, licensesScreenOpenProvider, touchTestOpenProvider, serviceModeOpenProvider,
        sohPopupOpenProvider, changePasscodeOpenProvider, tripResetProvider,
        volumeOverlayProvider, passcodeGateProvider, ridingSettingsProvider, scooterRestartProvider,
        recoveryPanelProvider, qrCardProvider, chargeLimitPopupProvider, mockAppProvider, btSettingsProvider,
      ]) {
        c.listen(p, (_, _) {});
      }
      async.flushMicrotasks();
      body(async, c, v);
      c.dispose();
    });
  }

  void pin(ProviderContainer c) {
    for (final d in VehicleNotifier.defaultPasscode.split('')) {
      c.read(passcodeGateProvider.notifier).enterDigit(int.parse(d));
    }
  }

  final overlays = <String, (bool Function(ProviderContainer), void Function(ProviderContainer))>{
    'Settings': ((c) => c.read(settingsScreenOpenProvider), (c) => c.read(settingsScreenOpenProvider.notifier).open()),
    'Apps': ((c) => c.read(appLauncherOpenProvider), (c) => c.read(appLauncherOpenProvider.notifier).open()),
    'Diagnostics': ((c) => c.read(diagnosticsOpenProvider), (c) => c.read(diagnosticsOpenProvider.notifier).open()),
    'Bluetooth devices': ((c) => c.read(btScreenOpenProvider), (c) => c.read(btScreenOpenProvider.notifier).open()),
    'Updates': ((c) => c.read(otaScreenOpenProvider), (c) => c.read(otaScreenOpenProvider.notifier).open()),
    'Licenses': ((c) => c.read(licensesScreenOpenProvider), (c) => c.read(licensesScreenOpenProvider.notifier).open()),
    'Touch test': ((c) => c.read(touchTestOpenProvider), (c) => c.read(touchTestOpenProvider.notifier).open()),
    'Service mode': ((c) => c.read(serviceModeOpenProvider), (c) => c.read(serviceModeOpenProvider.notifier).open()),
    'Battery health popup': ((c) => c.read(sohPopupOpenProvider), (c) => c.read(sohPopupOpenProvider.notifier).open()),
    'Change passcode': ((c) => c.read(changePasscodeOpenProvider), (c) => c.read(changePasscodeOpenProvider.notifier).open()),
    'Trip reset': ((c) => c.read(tripResetProvider), (c) => c.read(tripResetProvider.notifier).open()),
    'Volume': ((c) => c.read(volumeOverlayProvider), (c) => c.read(volumeOverlayProvider.notifier).open()),
    'Charge limit popup': ((c) => c.read(chargeLimitPopupProvider), (c) => c.read(chargeLimitPopupProvider.notifier).open()),
    'QR card': ((c) => c.read(qrCardProvider) != null, (c) => c.read(qrCardProvider.notifier).companionApp(from: 'test')),
    'Passcode gate': (
      (c) => c.read(passcodeGateProvider).open,
      (c) => c.read(passcodeGateProvider.notifier).request(purpose: 'test', onSuccess: () {}),
    ),
    'Passcode gate for a restart (no live data needed)': (
      (c) => c.read(passcodeGateProvider).open,
      (c) => c.read(passcodeGateProvider.notifier).request(purpose: 'test', onSuccess: () {}, allowUnknown: true),
    ),
    'Restart confirm': (
      (c) => c.read(scooterRestartProvider) != null,
      (c) {
        c.read(scooterRestartProvider.notifier).request('test');
        pin(c);
      },
    ),
    'Side stand bypass prompt': (
      (c) => c.read(ridingSettingsProvider).standBypassPrompt,
      (c) {
        c.read(ridingSettingsProvider.notifier).setFeature(RidingFeature.sideStandCutOff, false);
        pin(c);
      },
    ),
    'Hill hold prompt': (
      (c) => c.read(ridingSettingsProvider).hillHoldPrompt,
      (c) => c.read(ridingSettingsProvider.notifier).setFeature(RidingFeature.hillHold, true),
    ),
    'Vacation prompt': (
      (c) => c.read(ridingSettingsProvider).vacationPrompt,
      (c) => c.read(ridingSettingsProvider.notifier).setFeature(RidingFeature.vacationMode, true),
    ),
    'Restart stock dashboard prompt': (
      (c) => c.read(recoveryPanelProvider) != null,
      (c) => c.read(recoveryPanelProvider.notifier).askRestartStock(),
    ),
    'Phone pairing request': (
      (c) => c.read(btSettingsProvider).pairingOpen,
      (c) => c.read(btSettingsProvider.notifier).simulatePairingRequest(),
    ),
    'App stand-in (mock)': (
      (c) => c.read(mockAppProvider) != null,
      (c) => c.read(mockAppProvider.notifier).show(appCatalog.first),
    ),
  };

  // The QR card is shown from the error and start-up screens, which stand
  // over the lock screen themselves. The two prompts are state that only
  // Settings draws and only its toggles set, and Settings is shut.
  const opensLocked = {'QR card', 'App stand-in (mock)', 'Hill hold prompt', 'Vacation prompt'};

  for (final MapEntry(key: name, value: (isOpen, open)) in overlays.entries) {
    test('$name closes when the scooter locks', () {
      unlocked((async, c, v) {
        if (name == 'Charge limit popup') v.setCharging(true);
        if (name.startsWith('Hill hold')) c.read(ridingSettingsProvider.notifier).forceFeature(RidingFeature.hillHold, false);
        open(c);
        async.flushMicrotasks();
        expect(isOpen(c), isTrue, reason: 'opens unlocked');
        v.setLocked(true);
        async.flushMicrotasks();
        expect(isOpen(c), isFalse, reason: 'closed by the lock');
        v.setLocked(false);
        async.flushMicrotasks();
        expect(isOpen(c), isFalse, reason: 'and does not come back at the unlock');
      });
    });

    if (opensLocked.contains(name)) continue;
    test('$name does not open while locked', () {
      unlocked((async, c, v) {
        v.setLocked(true);
        if (name == 'Charge limit popup') v.setCharging(true);
        async.flushMicrotasks();
        open(c);
        async.flushMicrotasks();
        expect(isOpen(c), isFalse);
      });
    });
  }

  test('a passcode asked for before the lock runs nothing after it', () {
    unlocked((async, c, v) {
      var ran = 0;
      final gate = c.read(passcodeGateProvider.notifier);
      gate.request(purpose: 'Enter passcode to open OTA Shield', onSuccess: () => ran++);
      gate.enterDigit(1);
      gate.enterDigit(2);
      v.setLocked(true);
      async.flushMicrotasks();
      expect(c.read(passcodeGateProvider).open, isFalse);
      expect(c.read(passcodeGateProvider).enteredDigits, isEmpty);
      expect(AnalyticsLogger.instance.recent('modal', 'dismiss').last['data'], {'name': 'lock_passcode_gate', 'reason': 'locked'});
      // The rider's next presses are the lock screen's, not the gate's.
      pin(c);
      expect(ran, 0);
      v.setLocked(false);
      async.flushMicrotasks();
      pin(c);
      async.elapse(const Duration(seconds: 30));
      expect(ran, 0, reason: 'nothing is left to run at the next unlock');
      expect(c.read(passcodeGateProvider).open, isFalse);
    });
  });

  test('a restart confirm left up at the lock restarts nothing', () {
    unlocked((async, c, v) {
      c.read(scooterRestartProvider.notifier).request('test');
      pin(c);
      async.flushMicrotasks();
      expect(c.read(scooterRestartProvider), isNotNull);
      v.setLocked(true);
      async.flushMicrotasks();
      expect(c.read(scooterRestartProvider), isNull);
      c.read(scooterRestartProvider.notifier).confirm();
      async.elapse(const Duration(seconds: 15));
      expect(c.read(scooterRestartProvider), isNull);
    });
  });
}
