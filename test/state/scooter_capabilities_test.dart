import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/scooter_model.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/widgets/indicators/mode_ladder.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/scooter_capabilities.dart';

import '../helpers/stock.dart';

void main() {
  test('before the software is known, and in the mock, everything is there', () {
    const c = ScooterCapabilities();
    expect(c.sends(HhmisCmd.hazardToggle), isTrue);
    expect(c.hazard, isTrue);
    expect(c.regenModes, isTrue);
    expect(c.feature(RidingFeature.predictedRange), isTrue);
    expect(c.parkAssist, isFalse);
    expect(c.setsBluetoothPriorities, isTrue);
  });

  test('a feature needs both: the scooter fitted with it, and a command for it in its software', () {
    final four = stockIdentity();
    expect(ScooterCapabilities(software: four).feature(RidingFeature.hillHold), isTrue);
    expect(ScooterCapabilities(software: four, available: const {'hillHold': false}).feature(RidingFeature.hillHold), isFalse);

    final without = StockIdentity.fromEvent(
        {...stockContract('gen1-moveos4-4.6.14'), 'commands': [...four.commands.where((c) => c != 'PREDICT_RANGE_TOGGLE' && c != 'HAZARD_LIGHT_TOGGLE')]});
    final c = ScooterCapabilities(software: without);
    expect(c.feature(RidingFeature.predictedRange), isFalse);
    expect(c.feature(RidingFeature.hillHold), isTrue);
    expect(c.hazard, isFalse);
  });

  test('the smart headlight is taken as fitted whatever the scooter says', () {
    expect(const ScooterCapabilities(available: {'smartHeadlight': false}).feature(RidingFeature.smartHeadlight), isTrue);
  });

  test('every recorded build: what it adds and what the app does differently there', () {
    final four = ScooterCapabilities(software: stockIdentity());
    final five = ScooterCapabilities(software: stockIdentity('gen1-moveos5-5.0.2'));
    expect(four.parkAssist, isFalse);
    expect(five.parkAssist, isTrue);
    expect(four.setsBluetoothPriorities, isTrue);
    expect(five.setsBluetoothPriorities, isFalse, reason: 'stock 5.0.2 never sets them');
    for (final c in [four, five]) {
      expect(c.hazard, isTrue);
      expect(c.regenModes, isTrue);
      for (final f in HhmisCmd.features.keys) {
        // 5.0.2 lists the power boost toggle but no longer acts on it
        // (`MoveOs5Profile.ignores`).
        // Smart park: only 7.1.30's dashboard has the switch.
        final offered = !(c == five && f == RidingFeature.adaptivePowerBoost) && f != RidingFeature.smartPark;
        expect(c.feature(f), offered, reason: '${f.name} on ${c.software!.name}');
      }
    }
  });

  test('HYPER only on the Gen 3 models 7.1.30 shows it for; the others leave it to the scene', () {
    final gen3 = stockIdentity('gen3-moveos5-7.1.30');
    for (final t in [3, 6, 25, 26, null]) {
      expect(ScooterCapabilities(software: gen3, vehicleType: t).hyper, isTrue, reason: 'type $t');
    }
    for (final t in [1, 2, 5, 24]) {
      expect(ScooterCapabilities(software: gen3, vehicleType: t).hyper, isFalse, reason: 'type $t');
      expect(ScooterCapabilities(software: stockIdentity('gen1-moveos5-5.0.2'), vehicleType: t).hyper, isTrue);
      expect(ScooterCapabilities(software: stockIdentity(), vehicleType: t).hyper, isTrue);
    }
    expect(ModeLadder.rowsFor(hyper: false), [DriveMode.sport, DriveMode.normal, DriveMode.eco]);
    expect(ModeLadder.rowsFor(hyper: false, active: DriveMode.hyper).first, DriveMode.hyper, reason: 'the mode the scooter is in is always shown');
  });
}
