import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/rider_prefs.dart';
import 'package:opendash/state/backup_controls.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  test('off for everyone, an install whose dashboard last lit the beam too', () async {
    SharedPreferences.setMockInitialValues({PrefsKeys.highBeamOverride: true});
    await PrefsService.init();
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(backupControlsProvider), isEmpty);
  });

  test('a switch is kept across a restart and logged', () {
    final c = ProviderContainer();
    c.read(backupControlsProvider.notifier).set(BackupControl.highBeam, true);
    expect(c.read(backupControlsProvider), {BackupControl.highBeam});
    expect(AnalyticsLogger.instance.recent('settings', 'change').last['data'], {'key': 'backup_highBeam', 'from': false, 'to': true});
    c.dispose();
    final again = ProviderContainer();
    addTearDown(again.dispose);
    expect(again.read(backupControlsProvider.notifier).isOn(BackupControl.highBeam), isTrue);
    again.read(backupControlsProvider.notifier).set(BackupControl.highBeam, false);
    expect(again.read(backupControlsProvider), isEmpty);
    expect(PrefsService.getString(PrefsKeys.backupControls, 'x'), '');
  });

  test("the scooter's, not a rider's: a broken switch is broken for everyone", () {
    expect(RiderPrefs.device, contains(PrefsKeys.backupControls));
    expect(RiderPrefs.isPerRider(PrefsKeys.backupControls), isFalse);
  });

  group('handlebar lock check', () {
    test('on for everyone until turned off, existing installs too', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(handlebarLockCheckProvider), isTrue);
    });

    test('turned off: kept across a restart and logged', () {
      final c = ProviderContainer();
      c.read(handlebarLockCheckProvider.notifier).set(false);
      expect(AnalyticsLogger.instance.recent('settings', 'change').last['data'], {'key': 'handlebarLockCheck', 'from': true, 'to': false});
      c.dispose();
      final again = ProviderContainer();
      addTearDown(again.dispose);
      expect(again.read(handlebarLockCheckProvider), isFalse);
    });

    test("the scooter's, not a rider's: a broken lock is broken for everyone", () {
      expect(RiderPrefs.device, contains(PrefsKeys.handlebarLockCheck));
      expect(RiderPrefs.isPerRider(PrefsKeys.handlebarLockCheck), isFalse);
    });
  });
}
