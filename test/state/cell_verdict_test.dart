import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/battery_diagnostics.dart';
import 'package:opendash/models/battery_health.dart';
import 'package:opendash/state/cell_verdict.dart';

BatteryDiagnostics pack(List<double> mv, {int? chargeEndCellMv}) =>
    BatteryDiagnostics.compute(cellVoltages: [for (final v in mv) v / 1000], temps: const [], chargeEndCellMv: chargeEndCellMv);

List<double> even([Map<int, double> at = const {}]) => [for (var i = 1; i <= 14; i++) at[i] ?? 3890 + (i % 3) * 4.0];

BatteryHealthSnapshot snap({int? lowest, double spread = 20}) => BatteryHealthSnapshot(
      timestamp: 0,
      soc: 80,
      rawSoc: 80,
      odometer: 0,
      cellMin: 3.8,
      cellMax: 3.9,
      cellSpreadMv: spread,
      packVoltage: 54,
      currentA: 30,
      tempC: 30,
      driveMode: 2,
      lowestCell: lowest,
    );

void main() {
  test('a scooter that does not share the bus says so, whatever the cells', () {
    final v = cellVerdict(pack(even()), busReadable: false);
    expect(v.kind, CellVerdictKind.notShared);
    expect(v.title, 'Not shared by this scooter');
  });

  test('no cells yet, or a cell missing, is waiting, never balanced', () {
    expect(cellVerdict(const BatteryDiagnostics(), busReadable: true).kind, CellVerdictKind.waiting);
    final missing = even()..[3] = 0;
    expect(cellVerdict(pack(missing), busReadable: true).kind, CellVerdictKind.waiting);
    expect(cellVerdict(pack(missing), busReadable: true).title, 'Waiting for the battery');
  });

  test('every cell within 20 mV is balanced', () {
    final v = cellVerdict(pack(even()), busReadable: true);
    expect(v.kind, CellVerdictKind.balanced);
    expect(v.title, 'Balanced');
    expect(v.spreadMv, 8);
  });

  test('a cell past 20 mV from the average is slightly uneven', () {
    final v = cellVerdict(pack(even({7: 3862})), busReadable: true);
    expect(v.kind, CellVerdictKind.slightlyUneven);
    expect(v.cell, 7);
  });

  test('a spread of 60 mV or more is uneven, naming the lowest cell', () {
    final v = cellVerdict(pack(even({7: 3820})), busReadable: true);
    expect(v.kind, CellVerdictKind.uneven);
    expect(v.cell, 7);
    expect(v.title, 'Uneven');
  });

  test('a cell sagging under load is weak, and says how far it fell', () {
    final d = pack(even({7: 3820}));
    final w = CellWarning(weakCellIndex: 7, cellMinV: 3.73, spreadMv: 170, severity: CellWarningSeverity.warning);
    final v = cellVerdict(d, busReadable: true, warning: w, snapshots: [snap(spread: 120), snap(spread: 179)]);
    expect(v.kind, CellVerdictKind.weak);
    expect(v.cell, 7);
    expect(v.title, 'Cell 7 is weak');
    expect(v.ridingSpreadMv, 179);
    expect(v.ridingCellDevMv, closeTo((3.73 - d.cellAvgV!) * 1000, 0.01));
  });

  test('over-voltage beats a weak cell', () {
    final d = pack(even({2: 4300}), chargeEndCellMv: 4150);
    final w = CellWarning(weakCellIndex: 7, cellMinV: 3.7, spreadMv: 200, severity: CellWarningSeverity.warning);
    final v = cellVerdict(d, busReadable: true, warning: w);
    expect(v.kind, CellVerdictKind.over);
    expect(v.cell, 2);
    expect(v.title, 'Cell 2 over-voltage');
  });

  test('an advisory at rest alone is uneven, not weak', () {
    final w = CellWarning(weakCellIndex: 7, cellMinV: 3.82, spreadMv: 70, severity: CellWarningSeverity.advisory);
    expect(cellVerdict(pack(even({7: 3820})), busReadable: true, warning: w).kind, CellVerdictKind.uneven);
  });

  group('which cell is lowest', () {
    test('the same cell ten times running', () {
      expect(lowestCellRun([for (var i = 0; i < 12; i++) snap(lowest: 7, spread: 10.0 + i)]), (cell: 7, count: 10, of: 10));
    });

    test('the most often lowest of the last ten', () {
      final s = [for (final (i, c) in [3, 7, 7, 1, 7, 3, 7, 7, 2, 7].indexed) snap(lowest: c, spread: 10.0 + i)];
      expect(lowestCellRun(s), (cell: 7, count: 6, of: 10));
    });

    test('fewer than three readings, or none that name a cell, say nothing', () {
      expect(lowestCellRun([snap(lowest: 7, spread: 1), snap(lowest: 7, spread: 2)]), isNull);
      expect(lowestCellRun([for (var i = 0; i < 5; i++) snap()]), isNull);
    });
  });

  group('review fixes', () {
    test('a missing cell does not hide an over-voltage one', () {
      final mv = even({2: 4300})..[5] = 0;
      final v = cellVerdict(pack(mv, chargeEndCellMv: 4150), busReadable: true);
      expect(v.kind, CellVerdictKind.over);
      expect(v.cell, 2);
    });

    test('uneven names the cell farthest out, high or low', () {
      final v = cellVerdict(pack(even({4: 3970})), busReadable: true);
      expect(v.kind, CellVerdictKind.uneven);
      expect(v.cell, 4);
      expect(v.detail, contains('sits high'));
      expect(cellVerdict(pack(even({7: 3820})), busReadable: true).detail, contains('sits low'));
    });

    test('the same cell frame read on several ticks counts once', () {
      expect(lowestCellRun([for (var i = 0; i < 10; i++) snap(lowest: 7)]), isNull, reason: 'ten ticks, one frame');
      final distinct = [for (var i = 0; i < 4; i++) snap(lowest: 7, spread: 20.0 + i)];
      expect(lowestCellRun(distinct), (cell: 7, count: 4, of: 4));
    });
  });

  group('what the lowest-cell run says', () {
    test('always lowest but inside the band: nothing to test, nothing amber', () {
      final n = lowestRunNote((cell: 7, count: 10, of: 10), cellDevMv: -8);
      expect(n.standsOut, isFalse);
      expect(n.text, contains('within 20 mV'));
      expect(n.text, isNot(contains('test first')));
    });

    test('always lowest and out of the band: the one to test first', () {
      final n = lowestRunNote((cell: 7, count: 10, of: 10), cellDevMv: -74);
      expect(n.standsOut, isTrue);
      expect(n.text, contains('test first'));
    });

    test('the lowest moving around is said plainly', () {
      final n = lowestRunNote((cell: 7, count: 4, of: 10), cellDevMv: -30);
      expect(n.standsOut, isFalse);
      expect(n.text, contains('moves from cell to cell'));
    });
  });
}
