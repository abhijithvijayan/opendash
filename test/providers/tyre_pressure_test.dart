import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/hhmis_mapping.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/scooter_capabilities.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/theme/colors.dart';
import 'package:opendash/widgets/indicators/telltale_icons.dart';
import 'package:opendash/widgets/indicators/telltale_strip.dart';

import '../helpers/stock.dart';

class _Scooter {
  _Scooter(String software) {
    container = ProviderContainer(overrides: [
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(
            identity: stockIdentity(software),
            events: events.stream,
            invoke: (method, args) async {
              if (args is Map && '${args['cmd']}'.startsWith('TPMS')) calls.add('${args['cmd']}=${args['value']}');
              return true;
            },
          )),
    ]);
    container.listen(toastProvider, (_, t) {
      if (t != null) toasts.add(t.message);
    });
    notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1, 'INT_VEHICLE_SPEED': 0});
  }

  final events = StreamController<dynamic>();
  final calls = <String>[];
  final toasts = <String>[];
  late final ProviderContainer container;
  AidlVehicleNotifier get notifier => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;
  VehicleData get state => container.read(vehicleProvider);

  void dispose() {
    container.dispose();
    events.close();
  }
}

VehicleData _apply(Map<String, Object?> batch, [VehicleData v = const VehicleData()]) =>
    applyHhmisUpdate(v, batch);

void main() {
  setUp(AnalyticsLogger.instance.resetForTest);

  group('what the scooter says (MoveOS 5: a low / not-low estimate, no pressure figure)', () {
    test('INT_TYRE_PRESSURE_STATUS 0 is low, 1 is fine; the profile\'s replay counts the same', () {
      expect(const VehicleData().tyrePressureLow, isNull);
      expect(_apply({'INT_TYRE_PRESSURE_STATUS': 0}).tyrePressureLow, isTrue);
      expect(_apply({'INT_TYRE_PRESSURE_STATUS': 1}).tyrePressureLow, isFalse);
      expect(_apply({'INT_TPMS_TOGGLE_VALUE': 0}).tyrePressureLow, isTrue);
      expect(_apply({'INT_TYRE_PRESSURE_STATUS': -1}, const VehicleData(tyrePressureLow: true)).tyrePressureLow, isTrue);
      expect(_apply({'INT_TPMS_TOGGLE_STATE': 1}).tpmsOn, isTrue);
      expect(_apply({'INT_TPMS_TOGGLE_STATE': 0}).tpmsOn, isFalse);
    });

    test('the tell-tale shows only for low with the alerts on, in the warning colour', () {
      expect(telltalesFor(const VehicleData(tyrePressureLow: false)), isEmpty);
      expect(telltalesFor(const VehicleData(tyrePressureLow: true, tpmsOn: false)), isEmpty);
      final t = telltalesFor(const VehicleData(tyrePressureLow: true)).single;
      expect((t.id, t.glyph, t.color), ('tyrePressure', TelltaleGlyph.tyrePressure, DashColors.warning));
    });

    test('only software that has the keys gets the setting', () {
      expect(ScooterCapabilities(software: stockIdentity('gen1-moveos4-4.6.14')).tpms, isFalse);
      for (final s in ['gen1-moveos5-5.0.2', 'gen2-moveos5-5.0.4', 'gen3-moveos5-7.1.30']) {
        expect(ScooterCapabilities(software: stockIdentity(s)).tpms, isTrue, reason: s);
      }
    });
  });

  group('as the stock dashboard handles it', () {
    test('each status goes back as TPMS_VALUE for the profile, and is logged once per change', () {
      final s = _Scooter('gen1-moveos5-5.0.2');
      s.notifier.onEvent({'INT_TYRE_PRESSURE_STATUS': 1});
      s.notifier.onEvent({'INT_TYRE_PRESSURE_STATUS': 1});
      s.notifier.onEvent({'INT_TYRE_PRESSURE_STATUS': 0});
      expect(s.calls, ['TPMS_VALUE=1', 'TPMS_VALUE=0']);
      expect(AnalyticsLogger.instance.recent('hhmis', 'tyre_pressure').map((e) => e['data']), [
        {'low': false},
        {'low': true},
      ]);
      s.dispose();
    });

    test('low while riding: one notice per ride, and one more once parked', () {
      final s = _Scooter('gen3-moveos5-7.1.30');
      s.notifier.onEvent({'INT_TYRE_PRESSURE_STATUS': 0});
      expect(s.toasts, isEmpty, reason: 'parked: nothing until the ride');
      s.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 25});
      s.notifier.onEvent({'INT_VEHICLE_SPEED': 30});
      expect(s.toasts.where((t) => t.contains('Tyre pressure')), hasLength(1));
      s.notifier.onEvent({'INT_VEHICLE_SPEED': 0, 'INT_VEHICLE_STATE': 3});
      expect(s.toasts.where((t) => t.toLowerCase().contains('tyre')), hasLength(2));
      s.notifier.onEvent({'INT_VEHICLE_STATE': 3});
      expect(s.toasts.where((t) => t.toLowerCase().contains('tyre')), hasLength(2));
      s.dispose();
    });

    test('alerts off: no notice; the switch is TPMS_TOGGLE', () {
      final s = _Scooter('gen1-moveos5-5.0.2');
      s.notifier.setTyrePressureAlerts(false);
      expect(s.state.tpmsOn, isFalse);
      s.notifier.onEvent({'INT_TYRE_PRESSURE_STATUS': 0, 'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 25});
      expect(s.toasts.where((t) => t.contains('Tyre pressure')), isEmpty);
      expect(s.calls.first, 'TPMS_TOGGLE=0');
      s.dispose();
    });

    test('MoveOS 4: nothing is sent', () {
      final s = _Scooter('gen1-moveos4-4.6.14');
      s.notifier.setTyrePressureAlerts(true);
      s.notifier.onEvent({'INT_TYRE_PRESSURE_STATUS': 1});
      expect(s.calls, isEmpty);
      s.dispose();
    });
  });
}
