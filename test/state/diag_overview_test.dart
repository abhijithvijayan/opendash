import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/services/fault_catalog.dart';
import 'package:opendash/services/storage_wear.dart';
import 'package:opendash/state/cell_verdict.dart';
import 'package:opendash/state/diag_overview.dart';

OverviewInputs inputs({
  CellVerdictKind cells = CellVerdictKind.balanced,
  VehicleData? v,
  List<FaultSeverity> canFaults = const [],
  LinkState scooter = LinkState.good,
  LinkState bus = LinkState.good,
  int? availableMb = 1200,
  StorageWear? wear,
  int switchesTried = 0,
}) =>
    OverviewInputs(
      cells: CellVerdict(cells, cell: 7, spreadMv: 16),
      vehicle: v ?? const VehicleData(liveInputs: LiveInputs(), motorTempSeen: true, mcuTempSeen: true, hhmisConnected: true),
      canFaults: canFaults,
      scooterLink: scooter,
      busLink: bus,
      availableMb: availableMb,
      wear: wear,
      switchesTried: switchesTried,
    );

DiagCard card(DiagOverview o, DiagCardId id) => o.cards.firstWhere((c) => c.id == id);

void main() {
  test('all is well: All good, six cards, every one good', () {
    final o = diagOverview(inputs());
    expect(o.headline, 'All good');
    expect(o.cards.map((c) => c.id), DiagCardId.values);
    expect(o.cards.where((c) => c.health != DiagHealth.good && c.health != DiagHealth.unknown), isEmpty);
    expect(o.worst, DiagHealth.good);
  });

  test('battery follows the cell verdict', () {
    expect(card(diagOverview(inputs(cells: CellVerdictKind.uneven)), DiagCardId.battery).health, DiagHealth.attention);
    expect(card(diagOverview(inputs(cells: CellVerdictKind.weak)), DiagCardId.battery).health, DiagHealth.problem);
    expect(card(diagOverview(inputs(cells: CellVerdictKind.over)), DiagCardId.battery).health, DiagHealth.problem);
    expect(card(diagOverview(inputs(cells: CellVerdictKind.notShared)), DiagCardId.battery).health, DiagHealth.unknown);
    expect(card(diagOverview(inputs(cells: CellVerdictKind.waiting)), DiagCardId.battery).health, DiagHealth.unknown);
  });

  test('motor and controller go by the scooter\'s own thermal limits', () {
    const base = VehicleData(liveInputs: LiveInputs(), motorTempSeen: true, mcuTempSeen: true, hhmisConnected: true);
    expect(card(diagOverview(inputs(v: base.copyWith(thermalWarning: true))), DiagCardId.motor).health, DiagHealth.problem);
    expect(card(diagOverview(inputs(v: base.copyWith(motorTemp: 200))), DiagCardId.motor).health, DiagHealth.problem);
    expect(card(diagOverview(inputs(v: base)), DiagCardId.motor).health, DiagHealth.good);
    const asleep = VehicleData(liveInputs: LiveInputs());
    expect(card(diagOverview(inputs(v: asleep)), DiagCardId.motor).health, DiagHealth.unknown);
  });

  test('a fault active now is a problem; a warning bit is attention', () {
    const base = VehicleData(liveInputs: LiveInputs(), motorTempSeen: true, mcuTempSeen: true, hhmisConnected: true);
    final active = diagOverview(inputs(v: base.copyWith(faultActive: true, faultCode: 'E042')));
    expect(card(active, DiagCardId.faults).health, DiagHealth.problem);
    expect(card(active, DiagCardId.faults).value, 'E042');
    expect(card(diagOverview(inputs(canFaults: [FaultSeverity.warning])), DiagCardId.faults).health, DiagHealth.attention);
    expect(card(diagOverview(inputs(canFaults: [FaultSeverity.critical])), DiagCardId.faults).health, DiagHealth.problem);
    expect(card(diagOverview(inputs()), DiagCardId.faults).value, '0');
  });

  test('switches: no signal from the handlebar is unknown, not a problem', () {
    final o = diagOverview(inputs(v: const VehicleData(motorTempSeen: true, mcuTempSeen: true, hhmisConnected: true)));
    expect(card(o, DiagCardId.switches).health, DiagHealth.unknown);
  });

  test('a lost scooter link is a problem, a quiet bus is attention', () {
    expect(card(diagOverview(inputs(scooter: LinkState.problem)), DiagCardId.links).health, DiagHealth.problem);
    expect(card(diagOverview(inputs(bus: LinkState.attention)), DiagCardId.links).health, DiagHealth.attention);
  });

  test('the head unit short of memory, or worn storage, is attention', () {
    expect(card(diagOverview(inputs(availableMb: 120)), DiagCardId.headUnit).health, DiagHealth.attention);
    expect(card(diagOverview(inputs(wear: const StorageWear(lifeA: 11, lifeB: 11, preEol: 2))), DiagCardId.headUnit).health, DiagHealth.attention);
    expect(card(diagOverview(inputs(availableMb: null)), DiagCardId.headUnit).health, DiagHealth.unknown);
  });

  test('the headline counts what needs a look and names it', () {
    const base = VehicleData(liveInputs: LiveInputs(), motorTempSeen: true, mcuTempSeen: true, hhmisConnected: true);
    final o = diagOverview(inputs(cells: CellVerdictKind.uneven, v: base.copyWith(faultActive: true, faultCode: 'E042')));
    expect(o.headline, '2 things to look at');
    expect(o.subline, contains('Faults'));
    expect(o.subline, contains('Battery'));
    expect(o.worst, DiagHealth.problem);
    expect(diagOverview(inputs(cells: CellVerdictKind.uneven)).headline, '1 thing to look at');
  });

  test('nothing wrong but parts unread is not All good', () {
    final o = diagOverview(inputs(cells: CellVerdictKind.waiting, availableMb: null));
    expect(o.headline, 'Nothing wrong seen');
    expect(o.subline, contains('not read yet'));
    expect(o.subline, contains('Battery'));
    expect(o.worst, DiagHealth.good);
  });

  group('mock parity', () {
    const base = VehicleData(liveInputs: LiveInputs(), motorTempSeen: true, mcuTempSeen: true, hhmisConnected: true, motorTemp: 41, mcuTemp: 63);

    test('motor and controller carry how close the nearer one is to where the scooter holds power back', () {
      final c = card(diagOverview(inputs(v: base)), DiagCardId.motor);
      expect(c.heat, closeTo(63 / base.thermalLimits.mcuWarn, 1e-9));
      expect(c.detail, 'Controller 63° of ${base.thermalLimits.mcuWarn}°');
      expect(card(diagOverview(inputs(v: const VehicleData())), DiagCardId.motor).heat, isNull);
    });

    test('switches count the ones tried on Live data', () {
      expect(card(diagOverview(inputs(switchesTried: 3)), DiagCardId.switches).value, '3 of 8 tried');
    });

    test('faults count only bits that change the state', () {
      expect(card(diagOverview(inputs(canFaults: [FaultSeverity.info, FaultSeverity.info])), DiagCardId.faults).value, '0');
      expect(card(diagOverview(inputs(canFaults: [FaultSeverity.info, FaultSeverity.warning])), DiagCardId.faults).value, '1');
    });

    test('memory at the guard line counts as short, as the guard counts it', () {
      expect(card(diagOverview(inputs(availableMb: 250)), DiagCardId.headUnit).health, DiagHealth.attention);
      expect(card(diagOverview(inputs()), DiagCardId.headUnit).value, '1.2 GB');
    });
  });
}
