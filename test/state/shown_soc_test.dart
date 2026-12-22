import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/themes/engine/core_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  test('with tenths on, every whole percent is the one the tenths are read from', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.listen(shownSocProvider, (_, _) {});
    c.read(vehicleProvider.notifier).setConnected(true);
    // The mock's raw figure is 0.7 under its whole: 84.3 beside 85.
    c.read(vehicleProvider.notifier).setBattery(85);
    expect(c.read(shownSocProvider), 85, reason: 'not charging: the scooter\'s own');
    c.read(vehicleProvider.notifier).setCharging(true);
    expect(c.read(shownSocProvider), 85, reason: 'tenths off: the scooter\'s own');
    c.read(chargingPercentDecimalProvider.notifier).set(true);
    expect(c.read(shownSocProvider), 84, reason: '84.3 is drawn, so 84 everywhere');
    expect(socPrecise(c.read(vehicleProvider)), (84, '.3'));
    // Riding too, since the rider asked for tenths there (2026-12-12).
    c.read(vehicleProvider.notifier).setCharging(false);
    expect(c.read(shownSocProvider), 84);
    c.read(chargingPercentDecimalProvider.notifier).set(false);
    expect(c.read(shownSocProvider), 85);
  });
}
