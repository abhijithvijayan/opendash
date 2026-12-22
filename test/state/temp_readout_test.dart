import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/state/temp_readout.dart';
import 'package:opendash/themes/engine/core_kit.dart';
import 'package:opendash/themes/engine/readouts.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The figure follows the heat (owner, 2026-12-05): the motor while all is
// cool, the part nearest its limit while one is warm or hot.
const cool = VehicleData(
  hhmisConnected: true,
  vehicleState: VehicleState.ready,
  motorTemp: 60,
  batteryTemp: 30,
  pduTemp: 40,
  pduTempSeen: true,
  mcuTemp: 50,
  mcuTempSeen: true,
);

TempPart? focus(VehicleData v, [TempPart? current]) => heatFocus(tempReadings(v), current);

void main() {
  setUp(() => AnalyticsLogger.instance.resetForTest());

  group('which part', () {
    test('everything cool: none, the figure shows the motor', () {
      expect(focus(cool), isNull);
    });

    test('a warm controller takes the figure', () {
      // MCU derates at 84; warm is within 9 of it.
      expect(focus(cool.copyWith(mcuTemp: 75)), isNull);
      expect(focus(cool.copyWith(mcuTemp: 76)), TempPart.controller);
    });

    test('of two warm parts, the one closest to its own limit', () {
      final v = cool.copyWith(mcuTemp: 79, pduTemp: 82);
      // MCU 5 under 84, BMS 3 under 85.
      expect(focus(v), TempPart.bms);
    });

    test('a hot part before a warm one nearer its limit', () {
      // Battery past its 62 error by 1; the controller 16 past its 84 warn
      // but under its 102 error.
      expect(focus(cool.copyWith(batteryTemp: 63, mcuTemp: 100)), TempPart.pack);
    });

    test('a part shown lets go only once it has cooled 3 more degrees', () {
      final v = cool.copyWith(mcuTemp: 76);
      expect(focus(v.copyWith(mcuTemp: 75), TempPart.controller), TempPart.controller);
      expect(focus(v.copyWith(mcuTemp: 73), TempPart.controller), TempPart.controller);
      expect(focus(v.copyWith(mcuTemp: 72), TempPart.controller), isNull);
    });

    test('another warm part has to lead by more than 2 to take over', () {
      final v = cool.copyWith(mcuTemp: 80);
      expect(focus(v.copyWith(pduTemp: 81), TempPart.controller), TempPart.controller);
      expect(focus(v.copyWith(pduTemp: 83), TempPart.controller), TempPart.controller, reason: 'a tie stays');
      expect(focus(v.copyWith(pduTemp: 84), TempPart.controller), TempPart.bms);
    });

    test('a hot part held across its error line does not drop back to a warm one', () {
      final v = cool.copyWith(mcuTemp: 100, batteryTemp: 63);
      expect(focus(v), TempPart.pack);
      expect(focus(v.copyWith(batteryTemp: 62), TempPart.pack), TempPart.pack);
      expect(focus(v.copyWith(batteryTemp: 59), TempPart.pack), TempPart.controller);
    });

    test('an unknown part is never picked, a motor asleep included', () {
      final asleep = cool.copyWith(vehicleState: VehicleState.parked, motorTemp: 0, mcuTemp: 0);
      expect(focus(asleep), isNull);
      expect(focus(asleep.copyWith(pduTemp: 80)), TempPart.bms);
      expect(focus(cool.copyWith(mcuTemp: 90, mcuTempSeen: false)), isNull);
      expect(focus(cool.copyWith(motorTemp: 150, hhmisConnected: false)), isNull);
    });
  });

  group('the view', () {
    ProviderContainer boot(VehicleData v) {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(vehicleProvider.notifier).state = v;
      c.listen(tempsViewProvider, (_, _) {});
      return c;
    }

    test('cool: the motor, no heat, every part in its unit', () {
      final c = boot(cool);
      final t = c.read(tempsViewProvider);
      expect((t.part, t.heat, t.all), (TempPart.motor, false, false));
      expect(t.textOf(TempPart.motor), '60 °C');
      expect(t.textOf(TempPart.controller), '50 °C');
      c.read(useFahrenheitProvider.notifier).set(true);
      expect(c.read(tempsViewProvider).textOf(TempPart.motor), '140 °F');
    });

    test('a motor asleep reads a dash, never 0', () {
      final c = boot(cool.copyWith(vehicleState: VehicleState.parked, motorTemp: 0));
      final t = c.read(tempsViewProvider);
      expect(t.part, TempPart.motor);
      expect(t.single.text, isNull);
      expect(t.textOf(TempPart.motor), '—');
    });

    test('follows the heat with the banner\'s level, and back, without flicker', () {
      final c = boot(cool);
      final n = c.read(vehicleProvider.notifier);
      n.setMcuTemp(77);
      var t = c.read(tempsViewProvider);
      expect((t.part, t.heat, t.single.level), (TempPart.controller, true, Level.warning));
      for (final x in [75, 76, 74, 75, 73]) {
        n.setMcuTemp(x);
        expect(c.read(tempsViewProvider).part, TempPart.controller, reason: '$x');
      }
      n.setMcuTemp(103);
      expect(c.read(tempsViewProvider).single.level, Level.critical);
      n.setMcuTemp(70);
      t = c.read(tempsViewProvider);
      expect((t.part, t.heat), (TempPart.motor, false));
      expect([for (final e in AnalyticsLogger.instance.recent('dash', 'temp_focus')) e['data']], [
        {'part': 'controller', 'was': null},
        {'part': null, 'was': 'controller'},
      ]);
    });
  });

  group('all four, the rider\'s choice', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await PrefsService.init();
    });
    tearDown(PrefsService.resetForTest);

    test('a tap shows all four and the next one; kept across a restart', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(tempsViewProvider).all, isFalse);
      c.read(tempsAllProvider.notifier).toggle();
      expect(c.read(tempsViewProvider).all, isTrue);
      expect(PrefsService.getBool(PrefsKeys.tempsAll, false), isTrue);

      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      expect(restarted.read(tempsAllProvider), isTrue);
      restarted.read(tempsAllProvider.notifier).toggle();
      expect(restarted.read(tempsAllProvider), isFalse);
      expect(PrefsService.getBool(PrefsKeys.tempsAll, true), isFalse);
      expect([for (final e in AnalyticsLogger.instance.recent('ui', 'tap')) e['data']], [{'target': 'temps-all'}, {'target': 'temps-one'}]);
    });
  });
}
