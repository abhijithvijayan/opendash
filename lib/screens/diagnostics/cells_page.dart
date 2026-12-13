import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/battery_diagnostics.dart';
import '../../providers/battery_diagnostics_provider.dart';
import '../../services/analytics_logger.dart';
import '../../services/diagnostics_methods.dart';
import '../../services/trusted_clock.dart';
import '../../state/battery_health_state.dart';
import '../../state/cell_verdict.dart';
import '../../state/qr_card.dart';
import '../../state/riding_lockout.dart';
import '../../state/scooter_capabilities.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/settings_look.dart';
import 'battery_tab.dart';
import 'cell_deviation_chart.dart';
import 'diagnostics_screen.dart' show diagCellsOpenProvider;

/// Every cell of the pack, for whoever repairs it: the verdict in words,
/// each cell against the average, the list lowest first, which cell keeps
/// being lowest, and a report to carry away on a phone.
class CellsPage extends ConsumerWidget {
  const CellsPage({super.key});

  static const gap = BatteryTab.gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(batteryDiagnosticsProvider);
    final health = ref.watch(batteryHealthProvider);
    final busReadable = ref.watch(scooterCapabilitiesProvider.select((c) => c.diagnostics(DiagMethod.init)));
    final riding = ref.watch(ridingLockoutProvider);
    final verdict = cellVerdict(d, busReadable: busReadable, warning: health.cellWarning, snapshots: health.snapshots);
    final current = d.batteryCurrent;
    final load = current == null
        ? null
        : current.abs() <= BatteryHealthNotifier.restCurrentA
            ? 'At rest, ${current.abs().toStringAsFixed(1)} A'
            : 'Under load, ${current.abs().toStringAsFixed(0)} A';
    final sorted = [...d.cells]..sort((a, b) {
        if (a.state == CellState.missing) return 1;
        if (b.state == CellState.missing) return -1;
        return a.deviationMv.compareTo(b.deviationMv);
      });
    final run = lowestCellRun(health.snapshots);
    final redCell = verdict.kind == CellVerdictKind.weak || verdict.kind == CellVerdictKind.over ? verdict.cell : null;

    return SingleChildScrollView(
      key: const ValueKey('diag-cells'),
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.only(top: 4, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _Chip(
                key: const ValueKey('diag-cells-back'),
                label: 'Battery',
                leading: Icons.chevron_left_rounded,
                onTap: ref.read(diagCellsOpenProvider.notifier).close,
              ),
              const SizedBox(width: 16),
              Expanded(child: Text('Cells', style: DashText.value(28))),
              Text(
                [?load, if (d.cellsInSeries != null) '${d.cellsInSeries} in series'].join(' · '),
                style: DashText.caption(DashType.floor),
              ),
            ],
          ),
          const SizedBox(height: gap),
          _Box(
            key: const ValueKey('diag-cell-verdict'),
            border: verdict.color().withValues(alpha: 0.55),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 6,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(verdict.title, style: DashText.value(30, color: verdict.color())),
                      const SizedBox(height: 6),
                      Text(verdict.detail, style: DashText.caption(DashType.floor)),
                    ],
                  ),
                ),
                const SizedBox(width: 32),
                Expanded(flex: 5, child: _SpreadMeter(rest: d.cellSpreadMv, riding: verdict.ridingSpreadMv)),
              ],
            ),
          ),
          const SizedBox(height: gap),
          _Box(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(
                        d.cellAvgV == null ? 'Each cell against the average' : 'Each cell against the average, ${d.cellAvgV!.toStringAsFixed(3)} V',
                        style: DashText.value(22),
                      ),
                    ),
                    Text('mV · green band ±20 mV', style: DashText.caption(DashType.floor)),
                  ],
                ),
                const SizedBox(height: 8),
                CellDeviationChart(
                  cells: d.cells,
                  balancing: d.balancingCells,
                  ridingCell: verdict.kind == CellVerdictKind.weak ? verdict.cell : null,
                  ridingDevMv: verdict.ridingCellDevMv,
                  named: redCell,
                ),
                Wrap(
                  spacing: 28,
                  runSpacing: 6,
                  children: [
                    if (d.balancingCells.isNotEmpty) Text('B  balancing now', style: DashText.caption(DashType.floor, color: DashColors.normal)),
                    if (verdict.ridingCellDevMv != null)
                      Text('Dashed: how far it fell riding', style: DashText.caption(DashType.floor, color: DashColors.critical)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: gap),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _Box(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('Every cell', style: DashText.value(22))),
                          Text('lowest first', style: DashText.caption(DashType.floor)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      for (final c in sorted) _CellRow(key: ValueKey('diag-cell-row-${c.index}'), cell: c, balancing: d.balancingCells.contains(c.index), named: redCell),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: gap),
              Expanded(
                child: Column(
                  children: [
                    _Box(
                      key: const ValueKey('diag-cell-lowest'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Which cell is lowest', style: DashText.value(22)),
                          const SizedBox(height: 8),
                          if (run == null)
                            Text('No riding readings yet. Ride a few minutes and this names the cell that keeps sitting lowest.',
                                style: DashText.caption(DashType.floor))
                          else ...[
                            Text(
                              run.count == run.of
                                  ? 'Cell ${run.cell}, in all of the last ${run.of} readings. A cell that is always lowest is the one to test first.'
                                  : run.count * 2 > run.of
                                      ? 'Cell ${run.cell}, in ${run.count} of the last ${run.of} readings.'
                                      : 'No cell stands out: the lowest moves from cell to cell, as it should.',
                              style: DashText.caption(DashType.floor, color: DashColors.bone),
                            ),
                            const SizedBox(height: 10),
                            _LowestRow(cells: [
                              for (final s in health.snapshots)
                                if (s.lowestCell != null) s.lowestCell!,
                            ], weak: run.count * 2 > run.of ? run.cell : null),
                            const SizedBox(height: 6),
                            Text('Readings while riding, newest on the right', style: DashText.caption(DashType.floor)),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: gap),
                    _Box(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('The pack', style: DashText.value(22)),
                          const SizedBox(height: 4),
                          if (d.cellsInSeries != null && d.cellsInParallel != null)
                            _Line('Cells', '${d.cellsInSeries} in series × ${d.cellsInParallel} in parallel'),
                          if (d.packVoltage != null) _Line('Pack voltage', '${d.packVoltage!.toStringAsFixed(2)} V'),
                          if (d.cellMinV != null && d.cellMaxV != null)
                            _Line('Lowest · highest cell', '${d.cellMinV!.toStringAsFixed(3)} · ${d.cellMaxV!.toStringAsFixed(3)} V'),
                          if (d.chargeEndCellMv != null)
                            _Line('Charging stops when a cell reaches', '${(d.chargeEndCellMv! / 1000).toStringAsFixed(3)} V'),
                          if (d.usableAh != null) _Line('Usable', '${d.usableAh!.round()} Ah'),
                        ],
                      ),
                    ),
                    const SizedBox(height: gap),
                    _Box(
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Cell report', style: DashText.value(22)),
                                const SizedBox(height: 4),
                                Text('Every cell as text, for a phone to scan and a workshop to read.', style: DashText.caption(DashType.floor)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Opacity(
                            opacity: riding || !verdict.known ? 0.4 : 1,
                            child: _Chip(
                              key: const ValueKey('diag-cell-report'),
                              label: riding ? 'Stop to save' : 'Save report',
                              filled: true,
                              onTap: () {
                                if (riding || !verdict.known) return;
                                _report(ref, d, verdict);
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static void _report(WidgetRef ref, BatteryDiagnostics d, CellVerdict v) {
    final at = TrustedClock.trusted ? TrustedClock.now() : null;
    final text = cellReport(d, v, at);
    logEvent('battery', 'cell_report', {
      'verdict': v.kind.name,
      'spread_mv': d.cellSpreadMv?.round(),
      'cells_mv': [for (final c in d.cells) (c.voltage * 1000).round()],
    });
    ref.read(qrCardProvider.notifier).show(
          QrCard(
            id: 'cell-report',
            title: 'Cell report',
            caption: 'Scan with a phone camera: all ${d.cells.length} cells as text, for whoever repairs the battery.',
            url: text,
            shown: [v.title, if (at != null) _date(at)].join(' · '),
          ),
          from: 'diag-cells',
        );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
String _date(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}';

/// The cells as plain text, small enough for a QR code a phone reads off
/// the screen: a line for the pack, then one per cell.
String cellReport(BatteryDiagnostics d, CellVerdict v, DateTime? at) {
  final head = 'OpenDash cell report · ${at == null ? 'time not set' : _date(at)}';
  final pack = [
    v.title,
    if (d.cellSpreadMv != null) 'spread ${d.cellSpreadMv!.round()} mV',
    if (d.cellAvgV != null) 'avg ${d.cellAvgV!.toStringAsFixed(3)} V',
    if (d.batteryCurrent != null) '${d.batteryCurrent!.toStringAsFixed(1)} A',
  ].join(' · ');
  final lines = [
    for (final c in d.cells)
      c.state == CellState.missing
          ? '${c.index} -'
          : '${c.index} ${c.voltage.toStringAsFixed(3)} V ${c.deviationMv > 0 ? '+' : ''}${c.deviationMv.round()}',
  ];
  return [head, pack, ...lines].join('\n');
}

class _Box extends StatelessWidget {
  const _Box({super.key, required this.child, this.border});
  final Widget child;
  final Color? border;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(DashSpace.cardPad),
        decoration: BoxDecoration(
          color: DashColors.inkLift,
          borderRadius: BorderRadius.circular(SettingsLook.of(context).radius ?? DashRadius.card),
          border: Border.all(color: border ?? DashColors.slate, width: 1.5),
        ),
        child: child,
      );
}

class _Chip extends StatelessWidget {
  const _Chip({super.key, required this.label, required this.onTap, this.leading, this.filled = false});
  final String label;
  final VoidCallback onTap;
  final IconData? leading;
  final bool filled;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Container(
          height: DashTouch.control,
          constraints: const BoxConstraints(minWidth: DashTouch.min),
          padding: EdgeInsets.fromLTRB(leading == null ? 24 : 12, 0, 24, 0),
          decoration: BoxDecoration(
            color: filled ? DashColors.bone : DashColors.slate,
            borderRadius: BorderRadius.circular(DashTouch.control / 2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (leading != null) Icon(leading, size: 28, color: filled ? DashColors.ink : DashColors.bone),
              Text(label, style: DashText.value(20, color: filled ? DashColors.ink : DashColors.bone)),
            ],
          ),
        ),
      );
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(
          children: [
            Expanded(flex: 5, child: Text(label, style: DashText.caption(DashType.floor))),
            const SizedBox(width: 12),
            Flexible(flex: 4, child: Text(value, textAlign: TextAlign.right, style: DashText.value(20))),
          ],
        ),
      );
}

class _CellRow extends StatelessWidget {
  const _CellRow({super.key, required this.cell, required this.balancing, this.named});
  final CellReading cell;
  final bool balancing;
  final int? named;

  @override
  Widget build(BuildContext context) {
    final c = cell;
    final missing = c.state == CellState.missing;
    final color = missing ? DashColors.ash : CellDeviationChart.colorFor(c, named: named);
    final strays = !missing && (c.deviationMv.abs() > BatteryDiagnostics.balanceThresholdMv || c.state == CellState.over);
    final word = switch (c.state) {
      CellState.missing => 'No reading',
      CellState.over => 'Over-voltage',
      CellState.high => 'High',
      CellState.low => c.index == named ? 'Low, weak' : 'Low',
      CellState.ok => 'Even',
    };
    return Container(
      height: 44,
      decoration: BoxDecoration(border: Border(top: BorderSide(color: DashColors.slate))),
      child: Row(
        children: [
          SizedBox(width: 48, child: Text('${c.index}', style: DashText.value(20, color: strays ? DashColors.bone : DashColors.ash))),
          SizedBox(width: 112, child: Text(missing ? '–' : '${c.voltage.toStringAsFixed(3)} V', style: DashText.value(20))),
          SizedBox(
            width: 100,
            child: Text(
              missing ? '' : '${c.deviationMv > 0 ? '+' : ''}${c.deviationMv.round()} mV',
              style: DashText.caption(DashType.floor, color: strays ? color : DashColors.ash),
            ),
          ),
          Expanded(
            child: Text(
              balancing ? '$word · balancing' : word,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DashText.caption(DashType.floor, color: strays ? color : DashColors.ash),
            ),
          ),
        ],
      ),
    );
  }
}

/// The spread on one scale: even under 20 mV, uneven past 60, with where
/// it stands at rest and where it reached riding.
class _SpreadMeter extends StatelessWidget {
  const _SpreadMeter({required this.rest, required this.riding});
  final double? rest;
  final double? riding;

  static const top = 120.0;

  @override
  Widget build(BuildContext context) {
    final r = rest;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(children: [
            TextSpan(text: 'Spread  ', style: DashText.caption(DashType.floor)),
            TextSpan(text: r == null ? '–' : '${r.round()} mV', style: DashText.value(26)),
            if (riding != null) TextSpan(text: '   ${riding!.round()} mV riding', style: DashText.caption(DashType.floor)),
          ]),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, c) {
            double x(double mv) => (mv / top).clamp(0.0, 1.0) * c.maxWidth;
            return SizedBox(
              height: 46,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 8,
                    height: 14,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: Row(
                        children: [
                          Expanded(flex: 20, child: ColoredBox(color: DashColors.eco)),
                          Expanded(flex: 40, child: ColoredBox(color: DashColors.warning.withValues(alpha: 0.6))),
                          Expanded(flex: 60, child: ColoredBox(color: DashColors.critical.withValues(alpha: 0.6))),
                        ],
                      ),
                    ),
                  ),
                  if (riding != null)
                    Positioned(left: x(riding!) - 2, top: 0, width: 4, height: 30, child: ColoredBox(color: DashColors.bone.withValues(alpha: 0.45))),
                  if (r != null) Positioned(left: x(r) - 2, top: 0, width: 4, height: 30, child: ColoredBox(color: DashColors.bone)),
                  for (final (mv, label) in const [(0.0, '0'), (20.0, '20'), (60.0, '60'), (120.0, '120 mV')])
                    Positioned(
                      left: mv == 0 ? 0 : null,
                      right: mv == top ? 0 : null,
                      top: 24,
                      child: mv == 0 || mv == top
                          ? Text(label, style: DashText.caption(DashType.floor))
                          : Transform.translate(
                              offset: Offset(x(mv) - 10, 0),
                              child: Text(label, style: DashText.caption(DashType.floor)),
                            ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _LowestRow extends StatelessWidget {
  const _LowestRow({required this.cells, required this.weak});
  final List<int> cells;
  final int? weak;

  @override
  Widget build(BuildContext context) {
    final recent = cells.length > 10 ? cells.sublist(cells.length - 10) : cells;
    return Row(
      children: [
        for (final (i, c) in recent.indexed) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: Container(
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c == weak ? DashColors.warning.withValues(alpha: 0.2) : DashColors.slate,
                border: Border.all(color: c == weak ? DashColors.warning : DashColors.slate, width: 1.5),
                borderRadius: BorderRadius.circular(DashRadius.chip),
              ),
              child: Text('$c', style: DashText.value(20)),
            ),
          ),
        ],
      ],
    );
  }
}
