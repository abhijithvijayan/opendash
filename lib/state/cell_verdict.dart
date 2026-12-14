import 'package:material_ui/material_ui.dart';

import '../models/battery_diagnostics.dart';
import '../models/battery_health.dart';
import '../theme/colors.dart';
import 'battery_health_state.dart';

enum CellVerdictKind { waiting, notShared, balanced, slightlyUneven, uneven, weak, over }

/// The cells in words, for a rider or a repairer who cannot tell whether
/// 4.132 V and 16 mV are good. Only the thresholds OpenDash already
/// judges by: 20 mV from the average, a 60 mV spread at rest, a cell
/// falling away under load, and over-voltage.
class CellVerdict {
  const CellVerdict(this.kind, {this.cell, this.cellDevMv, this.spreadMv, this.ridingSpreadMv, this.ridingCellDevMv});
  final CellVerdictKind kind;

  /// The cell it is about, 1-14, and how far it sits from the average.
  final int? cell;
  final double? cellDevMv;
  final double? spreadMv;

  /// The widest spread of the riding readings kept (the last 100, about
  /// eight minutes of riding).
  final double? ridingSpreadMv;

  /// How far under the average the weak cell fell under load.
  final double? ridingCellDevMv;

  bool get known => kind != CellVerdictKind.waiting && kind != CellVerdictKind.notShared;

  String get title => switch (kind) {
        CellVerdictKind.waiting => 'Waiting for the battery',
        CellVerdictKind.notShared => 'Not shared by this scooter',
        CellVerdictKind.balanced => 'Balanced',
        CellVerdictKind.slightlyUneven => 'Slightly uneven',
        CellVerdictKind.uneven => 'Uneven',
        CellVerdictKind.weak => 'Cell $cell is weak',
        CellVerdictKind.over => 'Cell $cell over-voltage',
      };

  String get detail => switch (kind) {
        CellVerdictKind.waiting => 'Every cell reports within about 15 seconds of the scooter waking.',
        CellVerdictKind.notShared =>
          "This scooter's software does not share the battery bus. Nothing is wrong with the battery; charge and range still come from the scooter.",
        CellVerdictKind.balanced => 'Every cell is within 20 mV of the average.',
        CellVerdictKind.slightlyUneven =>
          'Cell $cell is more than 20 mV from the average. Common on a pack that is charging or working; the battery evens it out while it charges.',
        CellVerdictKind.uneven =>
          'Cell $cell sits ${(cellDevMv ?? -1) < 0 ? 'low' : 'high'}: the cells are ${spreadMv?.round()} mV apart. Worth watching. If the same cell keeps standing out, it is the one to test.',
        CellVerdictKind.weak =>
          'Cell $cell falls away from the others when the motor draws${ridingCellDevMv == null ? '' : ', to ${(-ridingCellDevMv!).round()} mV under the average'}. Often a worn cell group: worth showing a battery workshop.',
        CellVerdictKind.over =>
          'Cell $cell is above the voltage where charging should stop. Unplug the charger and have the battery checked.',
      };

  Color color() => switch (kind) {
        CellVerdictKind.waiting || CellVerdictKind.notShared => DashColors.ash,
        CellVerdictKind.balanced => DashColors.eco,
        CellVerdictKind.slightlyUneven || CellVerdictKind.uneven => DashColors.warning,
        CellVerdictKind.weak || CellVerdictKind.over => DashColors.critical,
      };
}

CellVerdict cellVerdict(
  BatteryDiagnostics d, {
  required bool busReadable,
  CellWarning? warning,
  List<BatteryHealthSnapshot> snapshots = const [],
}) {
  if (!busReadable) return const CellVerdict(CellVerdictKind.notShared);
  if (d.cells.isEmpty) return const CellVerdict(CellVerdictKind.waiting);
  final spread = d.cellSpreadMv;
  // Before the missing check: a broken sense lead must not hide a cell
  // being overcharged.
  final over = d.overCell;
  if (over != null) return CellVerdict(CellVerdictKind.over, cell: over.index, spreadMv: spread);
  if (d.cells.any((c) => c.state == CellState.missing)) return const CellVerdict(CellVerdictKind.waiting);
  double? riding;
  for (final s in snapshots) {
    if (riding == null || s.cellSpreadMv > riding) riding = s.cellSpreadMv;
  }
  final far = d.cells.reduce((a, b) => b.deviationMv.abs() > a.deviationMv.abs() ? b : a);
  if (warning?.severity == CellWarningSeverity.warning) {
    final avg = d.cellAvgV;
    return CellVerdict(
      CellVerdictKind.weak,
      cell: warning!.weakCellIndex,
      spreadMv: spread,
      ridingSpreadMv: riding,
      ridingCellDevMv: avg == null ? null : (warning.cellMinV - avg) * 1000,
    );
  }
  if (spread != null && spread >= BatteryHealthNotifier.driftSpreadMv) {
    return CellVerdict(CellVerdictKind.uneven, cell: far.index, cellDevMv: far.deviationMv, spreadMv: spread, ridingSpreadMv: riding);
  }
  if (d.balancingNeeded) {
    return CellVerdict(CellVerdictKind.slightlyUneven, cell: far.index, cellDevMv: far.deviationMv, spreadMv: spread, ridingSpreadMv: riding);
  }
  return CellVerdict(CellVerdictKind.balanced, spreadMv: spread, ridingSpreadMv: riding);
}

/// The cell lowest most often in the last [last] readings that name one,
/// or null under three: a cell that is always lowest is the one to test.
/// Snapshots come every 5 s and cell frames about every 15 s, so a run of
/// snapshots with the same cell figures is one reading, counted once.
({int cell, int count, int of})? lowestCellRun(List<BatteryHealthSnapshot> snapshots, {int last = 10}) {
  final named = <int>[];
  BatteryHealthSnapshot? prev;
  for (final s in snapshots) {
    if (s.lowestCell == null) continue;
    final same = prev != null && prev.cellMin == s.cellMin && prev.cellMax == s.cellMax && prev.cellSpreadMv == s.cellSpreadMv;
    if (!same) named.add(s.lowestCell!);
    prev = s;
  }
  if (named.length < 3) return null;
  final recent = named.sublist(named.length > last ? named.length - last : 0);
  final counts = <int, int>{};
  for (final c in recent) {
    counts[c] = (counts[c] ?? 0) + 1;
  }
  final top = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
  return (cell: top.key, count: top.value, of: recent.length);
}

/// What the run says, and whether its cell stands out: always lowest and
/// outside the ±20 mV band is a cell to test; always lowest inside it is a
/// pack that is simply even.
({String text, bool standsOut}) lowestRunNote(({int cell, int count, int of}) run, {double? cellDevMv}) {
  final most = run.count * 2 > run.of;
  if (!most) return (text: 'No cell stands out: the lowest moves from cell to cell, as it should.', standsOut: false);
  final times = run.count == run.of ? 'all of the last ${run.of} readings' : '${run.count} of the last ${run.of} readings';
  final out = cellDevMv != null && cellDevMv < -BatteryDiagnostics.balanceThresholdMv;
  return out
      ? (text: 'Cell ${run.cell}, in $times, and outside the band. A cell that keeps sitting lowest is the one to test first.', standsOut: true)
      : (text: 'Cell ${run.cell}, in $times, but within 20 mV of the others: nothing to test.', standsOut: false);
}
