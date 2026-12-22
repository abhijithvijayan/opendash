import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/battery_diagnostics.dart';
import '../../models/battery_health.dart';
import '../../providers/battery_diagnostics_provider.dart';
import '../../providers/mock_provider.dart';
import '../../services/diagnostics_methods.dart';
import '../../state/scooter_capabilities.dart';
import '../../state/battery_health_state.dart';
import '../../state/charge_energy_state.dart';
import '../../state/format_settings.dart';
import '../../state/riding_settings.dart';
import '../../theme/colors.dart';
import '../../themes/engine/core_kit.dart' show shownSocProvider, shownSocTenthProvider, socFigure;
import '../../theme/typography.dart';
import '../../theme/tokens.dart';
import '../../state/cell_verdict.dart';
import '../settings/settings_look.dart';
import '../settings/widgets.dart' show PrimaryButton;
import 'cell_bar_chart.dart';
import 'diagnostics_screen.dart' show diagCellsOpenProvider;
import 'diag_info.dart';
import 'temp_heatmap.dart';

/// The motor and its controller read exactly 0 while the controller sleeps
/// (`VehicleData.motorTempKnown`); that is no reading, so it shows as none.
List<PackTemperature> heatmapTemps(List<PackTemperature> temps, {required bool motorOn}) => [
      for (final t in temps)
        !motorOn && t.tempC == 0 && (t.label == 'Motor' || t.label == 'MCU') ? PackTemperature(label: t.label) : t,
    ];

/// The label, value and colour of the balance stat tile. An over-voltage cell
/// takes over the tile in red, since it matters more than the
/// deviation-based even/uneven read.
typedef BalanceTile = ({String label, String value, Color color});

BalanceTile balanceTile(BatteryDiagnostics d) {
  final over = d.overCell;
  if (over != null) {
    return (label: 'Cell ${over.index} over', value: '${over.voltage.toStringAsFixed(3)} V', color: DashColors.critical);
  }
  return (
    label: 'Balance',
    value: d.balancingNeeded ? 'Uneven' : 'Even',
    color: d.balancingNeeded ? DashColors.warning : DashColors.eco,
  );
}

/// The cell figures in a sentence, for a rider who cannot tell whether
/// 4.132 V and 5 mV are good. Null until a cell has reported. The pack is
/// called uneven from the spread the battery page's advisory starts at;
/// under load any pack spreads further, so it says which it is.
({String text, Color color})? packSummary(BatteryDiagnostics d) {
  final over = d.overCell;
  if (over != null) {
    return (text: 'Cell ${over.index} over-voltage · ${over.voltage.toStringAsFixed(3)} V', color: DashColors.critical);
  }
  final spread = d.cellSpreadMv;
  if (spread == null) return null;
  final mv = 'spread ${spread.round()} mV';
  if (spread >= BatteryHealthNotifier.driftSpreadMv) {
    final current = d.batteryCurrent;
    final when = current == null
        ? ''
        : current.abs() <= BatteryHealthNotifier.restCurrentA
            ? ' at rest'
            : ' under load';
    return (text: 'Cells uneven · $mv$when', color: DashColors.warning);
  }
  return d.balancingNeeded
      ? (text: 'Cells slightly uneven · $mv', color: DashColors.warning)
      : (text: 'Cells balanced · $mv', color: DashColors.eco);
}

/// What the companion dashboard shows on a laptop, on the scooter's own
/// screen: pack health, every cell, every sensor, and the bus figures.
class BatteryTab extends ConsumerWidget {
  const BatteryTab({super.key});

  /// The one gap on every Diagnostics tab: between tiles, across and down,
  /// between cards, and ahead of a section's header (whose own 12 makes 24).
  static const gap = 12.0;

  /// The BMS states amp-hours only. The kWh beside them is an estimate at a
  /// typical lithium (NMC) cell voltage, shown with "≈"; nothing else uses it.
  static const _estimateCellV = 3.65;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(batteryDiagnosticsProvider);
    final soh = d.soh;
    final spread = d.cellSpreadMv;
    final measuredKwh = ref.watch(measuredCapacityProvider);
    // The capacity measured over charges is the only figure here that
    // follows the pack's condition. 2026-11-29: the BMS's own (0x651 x
    // 0x653) read the same 3.53 kWh on every Gen 1 pack in the logs of six
    // scooters, one with a weak cell among them, and its SoH byte read 100
    // on all six: that is what the pack was built to hold, and is named so.
    final usableAh = d.usableAh;
    final series = d.cellsInSeries;
    final (capacityLabel, capacityInfo) = measuredKwh != null
        ? ('Capacity', 'capacity')
        : usableAh != null
            ? ('Usable', 'design-capacity')
            : ('Health', 'soh');
    final capacityValue = measuredKwh != null
        ? '${measuredKwh.toStringAsFixed(2)} kWh'
        : usableAh != null
            ? '${usableAh.round()} Ah'
            : soh == null
                ? '—'
                : '${soh.round()}%';
    final layout = d.cellsInSeries != null && d.cellsInParallel != null ? '${d.cellsInSeries}S${d.cellsInParallel}P' : null;
    // What the figure rests on, and the pack's layout when it is known.
    final capacityNote = [
      if (measuredKwh != null) 'from your charges',
      if (measuredKwh == null && usableAh != null && series != null) '≈ ${(usableAh * series * _estimateCellV / 1000).toStringAsFixed(1)} kWh',
      if (measuredKwh == null && usableAh == null) "the battery's own",
      ?layout,
    ].join(' · ');
    final trueRangeOn = ref.watch(
      ridingSettingsProvider.select((s) => s.isOn(RidingFeature.predictedRange)),
    );
    final trueRange = ref.watch(trueRangeProvider);
    final rangeKnown = ref.watch(vehicleProvider.select((v) => v.rangeKnown));
    final useMiles = ref.watch(useMilesProvider);
    final health = ref.watch(batteryHealthProvider);
    final busReadable = ref.watch(scooterCapabilitiesProvider.select((c) => c.diagnostics(DiagMethod.init)));
    final (packMin, packMax) = ref.watch(vehicleProvider.select((v) => (v.batteryMinTemp, v.batteryMaxTemp)));
    final useF = ref.watch(useFahrenheitProvider);
    final motorOn = ref.watch(vehicleProvider.select((v) => v.vehicleState.motorOn));
    final cycles = cycleCountShown(
      d,
      odometerKm: ref.watch(vehicleProvider.select((v) => v.odometer)),
      peakRangeKm: ref.watch(vehicleProvider.select((v) => v.peaks.rangeKm)),
    );
    final charging = ref.watch(vehicleProvider.select((v) => v.isCharging));
    final chargeRate = chargeRateShown(d, charging: charging);
    // The BMS keeps estimating a time to full on an idle pack (31 and 46 min
    // with no charger, 2026-11-29 logs): it only means something while
    // charging.
    // The BMS estimates both chargers at once; only the one plugged in is
    // the rider's, and below 80 % its time to 80 % is the one stock shows.
    final fast = ref.watch(vehicleProvider.select((v) => v.hyperCharging));
    final below80 = ref.watch(vehicleProvider.select((v) => v.batterySoc < 80));
    // The figure every other screen shows: with tenths on this tile said
    // "12%" under a status bar at "11.3%" (a rider, 2026-12).
    final soc = ref.watch(shownSocProvider);
    final socTenth = ref.watch(shownSocTenthProvider);
    final verdict = cellVerdict(d, busReadable: busReadable, warning: health.cellWarning, snapshots: health.snapshots);
    final to80 = charging && below80 ? etaLabel(fast ? d.etaFastTo80Min : d.etaSlowTo80Min) : '—';
    final toFull = charging ? etaLabel(fast ? d.etaFastToFullMin : d.etaSlowToFullMin) : '—';
    return SingleChildScrollView(
      key: const ValueKey('diag-battery'),
      // The other tabs open on a section header, which stands 12 px down.
      padding: const EdgeInsets.only(top: 12),
      physics: const ClampingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // One even row: what a rider asks first. Charging adds its own
          // row while the charger is in.
          _evenRow([
            DiagStatTile(
              key: const ValueKey('diag-charge'),
              label: 'Charge',
              value: soc == null ? '—' : '${socFigure(soc, socTenth)}%',
              color: DashColors.bone,
              note: trueRangeOn
                  ? Wrap(
                      key: const ValueKey('diag-stock-range'),
                      children: [
                        _note('About '),
                        _note(rangeKnown ? '${toDisplayDistance(trueRange.stockRangeKm, useMiles)} ${distanceUnit(useMiles)}' : '—'),
                        _note(' stock'),
                      ],
                    )
                  : _note('From the scooter'),
            ),
            DiagStatTile(
              key: const ValueKey('diag-capacity'), infoId: capacityInfo,
              label: capacityLabel,
              value: busReadable ? capacityValue : 'Not shared',
              color: busReadable ? DashColors.bone : DashColors.ash,
              dashed: !busReadable,
              note: _note(capacityNote),
            ),
            DiagStatTile(
              key: const ValueKey('diag-spread'), infoId: 'spread',
              label: 'Cell spread',
              value: !busReadable ? 'Not shared' : spread == null ? '—' : '${spread.round()} mV',
              color: !busReadable || spread == null ? DashColors.ash : spread <= 20 ? DashColors.eco : spread <= 40 ? DashColors.warning : DashColors.critical,
              dashed: !busReadable,
              note: !busReadable
                  ? _note('Cells not shared')
                  : Wrap(
                      children: [
                        Builder(builder: (_) {
                          final t = balanceTile(d);
                          return KeyedSubtree(key: const ValueKey('diag-balance'), child: _note(t.value, color: t.color));
                        }),
                        _note(' · avg '),
                        KeyedSubtree(key: const ValueKey('diag-avg'), child: _note(d.cellAvgV == null ? '—' : '${d.cellAvgV!.toStringAsFixed(3)} V')),
                      ],
                    ),
            ),
            if (cycles != null)
              DiagStatTile(
                key: const ValueKey('diag-cycles'), infoId: 'cycles',
                label: 'Charges',
                value: '$cycles',
                color: DashColors.bone,
                note: _note('Full-charge cycles'),
              ),
            if (trueRangeOn)
              DiagStatTile(
                key: const ValueKey('diag-true-range'), infoId: 'true-range',
                label: 'True range',
                value: rangeKnown ? '${toDisplayDistance(trueRange.trueRangeKm, useMiles)} ${distanceUnit(useMiles)}' : '—',
                color: DashColors.bone,
                note: Wrap(
                  children: [
                    KeyedSubtree(
                      key: const ValueKey('diag-km-pct'),
                      child: _note(trueRange.kmPerPercent > 0
                          ? '${toDisplayDistanceD(trueRange.kmPerPercent, useMiles).toStringAsFixed(2)} ${distanceUnit(useMiles)}/%'
                          : '—'),
                    ),
                    _note(' · '),
                    KeyedSubtree(
                      key: const ValueKey('diag-confidence'),
                      child: _note('${trueRange.confidencePercent}% sure',
                          color: trueRange.confidencePercent >= 70 ? DashColors.eco : trueRange.confidencePercent >= 30 ? DashColors.warning : DashColors.ash),
                    ),
                  ],
                ),
              ),
          ]),
          if (chargeRate != null || to80 != '—' || toFull != '—') ...[
            const SizedBox(height: gap),
            _evenRow([
              if (chargeRate != null)
                DiagStatTile(
                  key: const ValueKey('diag-charge-rate'), infoId: 'charge-rate',
                  label: 'Charge rate',
                  value: '$chargeRate%',
                  color: DashColors.eco,
                ),
              if (to80 != '—')
                DiagStatTile(
                  key: const ValueKey('diag-eta-80'),
                  label: 'To 80%',
                  value: to80,
                  color: DashColors.bone,
                ),
              DiagStatTile(
                key: const ValueKey('diag-eta-full'),
                label: 'To full',
                value: toFull,
                color: DashColors.bone,
              ),
            ]),
          ],
          const SizedBox(height: gap),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [
                    if (!busReadable)
                      const _NoBusCard()
                    else
                      _Card(
                        title: 'Cell voltages',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    verdict.title,
                                    key: const ValueKey('diag-cells-verdict'),
                                    style: DashText.value(24, color: verdict.color()),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                PrimaryButton(
                                  'Every cell ›',
                                  key: const ValueKey('diag-open-cells'),
                                  onTap: ref.read(diagCellsOpenProvider.notifier).open,
                                ),
                              ],
                            ),
                            if (packSummary(d) case final s? when verdict.known) ...[
                              const SizedBox(height: 6),
                              Text(s.text, key: const ValueKey('diag-cells-summary'), style: DashText.caption(DashType.floor, color: s.color)),
                            ],
                            const SizedBox(height: 8),
                            CellBarChart(cells: d.cells, avgVoltage: d.cellAvgV, balancingCells: d.balancingCells),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: gap),
              Expanded(
                child: _Card(
                  title: 'Temperatures',
                  child: Column(
                    children: [
                      TempHeatmap(temps: heatmapTemps(d.temps, motorOn: motorOn), balancingTempC: d.balancingTemp, useFahrenheit: useF, spacing: gap, columns: 4, tileHeight: 100),
                      const SizedBox(height: 8),
                      // HHMIS's own coldest / hottest pack reading
                      // (FLOAT_BATTERY_MIN_TEMP / MAX_TEMP); present
                      // even when the CAN stream is not.
                      _ValueRow(key: const ValueKey('diag-pack-min'), label: 'Pack min', value: _packTemp(packMin, useF)),
                      _ValueRow(key: const ValueKey('diag-pack-max'), label: 'Pack max', value: _packTemp(packMax, useF)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: gap),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _Card(title: 'Pack now', child: _PackNow(d))),
                const SizedBox(width: gap),
                Expanded(child: _Card(title: 'Limits the pack sets', child: _PackLimits(d))),
              ],
            ),
          ),
          // Across the page, under both columns: in the right one it left
          // the left one 180 px short.
          if (health.snapshots.length >= 2) ...[
            const SizedBox(height: gap),
            _Card(
              title: 'Cell spread trend',
              child: _CellSpreadTrend(snapshots: health.snapshots),
            ),
          ],
          if (trueRangeOn && health.segments.isNotEmpty) ...[
            const SizedBox(height: gap),
            _Card(
              title: 'Rides',
              child: _RideHistoryTable(segments: health.segments, useMiles: useMiles, useFahrenheit: useF),
            ),
          ],
        ],
      ),
    );
  }
}

/// Figures in one row, each an even share of it.
Widget _evenRow(List<Widget> tiles) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(width: BatteryTab.gap),
            Expanded(child: tiles[i]),
          ],
        ],
      ),
    );

Widget _note(String text, {Color? color}) =>
    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(DashType.floor, color: color ?? DashColors.ash));

/// The cycle count, when the distance ridden allows it: a pack cannot
/// have gone further per cycle than a full charge takes it. The bound is
/// [cycleRangeFactor] times the longest range the scooter itself has
/// reported (`ScooterPeaks.rangeKm`), and with no odometer, no range or
/// a count of zero there is nothing to judge by and nothing is shown.
///
/// 2026-11-29, the logs of six scooters: 0x6D8 b0-15 read 25 on a Gen 1
/// (4.6.14) with 33,680 km (1,347 km a cycle) and 76 on a Gen 1 (5.0.2)
/// with 42,655 km (561), against 64 at 6,518 km (102) and 19 at 3,003 km
/// (158) on two Gen 3. What the word counts on a Gen 1 is open: a third
/// Gen 1 read 162 at 148 km, which this bound cannot tell from a pack
/// moved from another scooter.
int? cycleCountShown(BatteryDiagnostics d, {required int odometerKm, required int peakRangeKm}) {
  final n = d.cycleCount;
  if (n == null || n <= 0 || odometerKm <= 0 || peakRangeKm <= 0) return null;
  return odometerKm / n > peakRangeKm * cycleRangeFactor ? null : n;
}

/// Twice the longest reported range: room for a peak learned below a full
/// charge and for a count of partial cycles, and still under the least
/// wrong Gen 1 figure (561 km a cycle, about three full ranges).
const cycleRangeFactor = 2;

/// The charge rate worth showing: only while charging, and only above zero.
int? chargeRateShown(BatteryDiagnostics d, {required bool charging}) {
  final rate = d.chargingRatePercent;
  return charging && rate != null && rate > 0 ? rate : null;
}

/// Minutes to "Xh Ym" (or "Ym" under an hour); "—" when unknown or zero.
String etaLabel(int? minutes) {
  if (minutes == null || minutes <= 0) return '—';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return h > 0 ? '${h}h ${m}m' : '${m}m';
}

String _packTemp(double? celsius, bool useF) =>
    celsius == null ? '—' : '${(useF ? celsius * 9 / 5 + 32 : celsius).toStringAsFixed(1)} ${tempUnit(useF)}';

class _ValueRow extends StatelessWidget {
  const _ValueRow({super.key, required this.label, required this.value, this.color});
  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Row(
        children: [
          Expanded(child: Text(label, style: DashText.caption(DashType.floor))),
          const SizedBox(width: 12),
          Text(value, style: DashText.value(20, color: color ?? DashColors.bone)),
        ],
      ),
    );
  }
}

/// The readout-card look, a size up: label on top, value centred. When given an
/// [infoId] with a catalog entry, a tap reveals its one-liner and the tile
/// carries a small ⓘ hint.
class DiagStatTile extends StatelessWidget {
  const DiagStatTile({super.key, required this.label, required this.value, required this.color, this.infoId, this.note, this.dashed = false});
  final String label;
  final String value;
  final Color color;
  final String? infoId;

  /// A line under the value: what it is measured by, or what it means.
  final Widget? note;

  /// A figure this scooter does not share: an outline, no fill.
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    final info = infoFor(infoId);
    final tile = Container(
      constraints: const BoxConstraints(minHeight: 76),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: dashed ? null : DashColors.inkLift,
        borderRadius: BorderRadius.circular(SettingsLook.of(context).radius ?? DashRadius.card),
        border: Border.all(color: DashColors.slate, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: DashText.caption(DashType.floor))),
              if (info != null)
                Text('ⓘ', style: DashText.caption(DashType.floor, color: DashColors.ash.withValues(alpha: 0.7))),
            ],
          ),
          const SizedBox(height: 4),
          AnimatedDefaultTextStyle(
            duration: DashMotion.fast,
            style: DashText.value(dashed ? 22 : 28, color: color),
            child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (note != null) ...[const SizedBox(height: 4), note!],
        ],
      ),
    );
    if (info == null) return tile;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => showDiagInfo(context, label, info),
      child: tile,
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('diag-card-${title.toLowerCase().replaceAll(' ', '-')}'),
      padding: const EdgeInsets.all(DashSpace.cardPad),
      decoration: BoxDecoration(color: DashColors.inkLift, borderRadius: BorderRadius.circular(DashRadius.card)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title.toUpperCase(), style: DashText.caption(DashType.floor).copyWith(letterSpacing: 1.2)),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

/// In place of the cells on a scooter whose software keeps the battery
/// bus to itself: what is missing, and that the battery is not at fault.
class _NoBusCard extends StatelessWidget {
  const _NoBusCard();

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('diag-battery-no-bus'),
        width: double.infinity,
        padding: const EdgeInsets.all(DashSpace.cardPad),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(SettingsLook.of(context).radius ?? DashRadius.card),
          border: Border.all(color: DashColors.slate, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("This scooter doesn't share its cells", style: DashText.value(24)),
            const SizedBox(height: 8),
            Text(
              "Cell voltages and pack temperatures come from a service this scooter's software leaves out. "
              'Nothing is wrong with the battery: charge, range and charges still come from the scooter.',
              style: DashText.caption(DashType.floor),
            ),
          ],
        ),
      );
}

String _signed(double? x, int decimals, String unit) => x == null ? '—' : '${x >= 0 ? '+' : ''}${x.toStringAsFixed(decimals)} $unit';

/// What the pack is doing this moment.
class _PackNow extends StatelessWidget {
  const _PackNow(this.d);
  final BatteryDiagnostics d;

  @override
  Widget build(BuildContext context) {
    final a = d.batteryCurrent;
    final what = a == null || a.abs() < 0.5 ? '' : (a > 0 ? ', charging' : ', giving');
    return Column(
      children: [
        _ValueRow(label: 'Voltage', value: d.packVoltage == null ? '—' : '${d.packVoltage!.toStringAsFixed(2)} V'),
        _ValueRow(label: 'Current', value: '${_signed(a, 1, 'A')}$what'),
        _ValueRow(label: 'Power', value: _signed(d.packPowerKw, 2, 'kW')),
        _ValueRow(
          label: 'Balancing',
          value: d.balancingActive ? 'Balancing now' : 'Not now',
          color: d.balancingActive ? DashColors.eco : DashColors.ash,
        ),
      ],
    );
  }
}

/// What the battery lets the motor take and give back: it sets these
/// itself, and changes them as it goes.
class _PackLimits extends StatelessWidget {
  const _PackLimits(this.d);
  final BatteryDiagnostics d;

  @override
  Widget build(BuildContext context) {
    String kw(double? w) => w == null ? '—' : '${(w / 1000).toStringAsFixed(1)} kW';
    return Column(
      children: [
        _ValueRow(label: 'Most it gives', value: kw(d.dischargeLimitW)),
        _ValueRow(label: 'Most it takes back braking', value: kw(d.regenLimitW)),
      ],
    );
  }
}

class _RideHistoryTable extends StatelessWidget {
  const _RideHistoryTable({required this.segments, required this.useMiles, required this.useFahrenheit});
  final List<RideSegment> segments;
  final bool useMiles;
  final bool useFahrenheit;

  @override
  Widget build(BuildContext context) {
    final recent = segments.length > 10 ? segments.sublist(segments.length - 10) : segments;
    final reversed = recent.reversed.toList();
    final head = DashText.caption(DashType.floor);
    final best = reversed.fold<double>(0, (m, s) => s.kmPerPercent > m ? s.kmPerPercent : m);
    final unit = distanceUnit(useMiles);
    // Fixed columns for the facts, the rest for the bar: the distance a
    // percent went, drawn, so the good and the bad rides stand out without
    // reading a column of decimals.
    Widget row({required Widget date, required Widget mode, required Widget dist, required Widget used, required Widget bar}) => Row(
          children: [
            SizedBox(width: 96, child: date),
            SizedBox(width: 110, child: mode),
            SizedBox(width: 100, child: dist),
            SizedBox(width: 90, child: used),
            Expanded(child: bar),
          ],
        );
    Text cell(String t, {Color? color}) =>
        Text(t, maxLines: 1, softWrap: false, overflow: TextOverflow.fade, style: DashText.caption(DashType.floor, color: color ?? DashColors.bone));
    return Column(
      children: [
        row(
          date: Text('Date', style: head),
          mode: Text('Mode', style: head),
          dist: Text('Distance', style: head),
          used: Text('Used', style: head),
          bar: Text('$unit per 1% of battery, longer is better', style: head, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        const SizedBox(height: 6),
        for (final seg in reversed)
          Container(
            key: ValueKey('ride-${seg.timestamp}'),
            height: 44,
            decoration: BoxDecoration(border: Border(top: BorderSide(color: DashColors.slate))),
            child: Builder(builder: (_) {
              final mode = seg.driveMode == null ? null : driveModeFromIndex(seg.driveMode!);
              final color = mode == null ? DashColors.ash : DashColors.forMode(mode);
              return row(
                date: cell(_formatDate(seg.timestamp), color: DashColors.ash),
                mode: cell(mode == null ? '—' : _title(mode.label), color: color),
                dist: cell('${_segmentDistance(seg, useMiles)} $unit'),
                used: cell('${seg.socUsed.toStringAsFixed(1)}%'),
                bar: Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: best <= 0 ? 0 : (seg.kmPerPercent / best).clamp(0.0, 1.0),
                          child: Container(
                            key: ValueKey('ride-bar-${seg.timestamp}'),
                            height: 12,
                            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(DashRadius.chip)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(width: 56, child: cell(toDisplayDistanceD(seg.kmPerPercent, useMiles).toStringAsFixed(2))),
                  ],
                ),
              );
            }),
          ),
      ],
    );
  }

  static String _title(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1).toLowerCase();

  /// A distance measured in metres to one decimal; the whole-km
  /// odometer's to the kilometre it can tell.
  static String _segmentDistance(RideSegment seg, bool useMiles) => seg.distanceM != null
      ? toDisplayDistanceD(seg.distanceKm, useMiles).toStringAsFixed(1)
      : '${toDisplayDistance(seg.distanceKm.round(), useMiles)}';

  String _formatDate(int epoch) {
    final d = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[d.month - 1]} ${d.day.toString().padLeft(2, '0')}';
  }
}

class _CellSpreadTrend extends StatelessWidget {
  const _CellSpreadTrend({required this.snapshots});
  final List<BatteryHealthSnapshot> snapshots;

  @override
  Widget build(BuildContext context) {
    final points = snapshots.map((s) => s.cellSpreadMv).toList();
    if (points.length < 2) return const SizedBox.shrink();
    final trending = points.length >= 5 &&
        points.sublist(points.length - 5).reduce((a, b) => a + b) / 5 >
            points.sublist(0, (points.length / 2).floor()).reduce((a, b) => a + b) /
                (points.length / 2).floor();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 60,
          child: CustomPaint(
            size: const Size(double.infinity, 60),
            painter: _SparklinePainter(points),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Text('${points.last.round()} mV', style: DashText.caption(DashType.floor, color: DashColors.bone)),
            if (trending) ...[
              const SizedBox(width: 6),
              Text('↑', style: DashText.value(18, color: DashColors.warning)),
            ],
          ],
        ),
      ],
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter(this.points);
  final List<double> points;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    var min = points[0], max = points[0];
    for (final p in points) {
      if (p < min) min = p;
      if (p > max) max = p;
    }
    final range = max - min;
    final yScale = range > 0 ? size.height * 0.8 / range : 1.0;
    final xStep = size.width / (points.length - 1);
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x = i * xStep;
      final y = size.height * 0.9 - (points[i] - min) * yScale;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = DashColors.bone
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_SparklinePainter old) => true;
}
