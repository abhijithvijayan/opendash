import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../state/energy_used_state.dart';
import '../../state/format_settings.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../util/format.dart';
import 'trip_icons.dart';
import 'widget_panel.dart';

/// One "By mode" bar: its label, colour, distance today and bar fraction.
class ModeBar {
  const ModeBar(this.key, this.label, this.color, this.km, this.fraction);

  static const labelWidth = 88.0;
  final String key;
  final String label;
  final Color color;
  final double km;
  final double fraction;
}

/// The bars to draw, longest ride = 1. The rider's own mode (MoveOS 5) is
/// appended when the scooter has told us it exists, so it shows from boot
/// and not only once it is selected.
List<ModeBar> modeBars(VehicleData v) {
  final base = <(String, String, Color, double)>[
    (
      'eco',
      DriveMode.eco.label,
      DashColors.forMode(DriveMode.eco),
      v.ecoDistance,
    ),
    (
      'normal',
      DriveMode.normal.label,
      DashColors.forMode(DriveMode.normal),
      v.normalDistance,
    ),
    (
      'sport',
      DriveMode.sport.label,
      DashColors.forMode(DriveMode.sport),
      v.sportDistance,
    ),
    (
      'hyper',
      DriveMode.hyper.label,
      DashColors.forMode(DriveMode.hyper),
      v.hyperDistance,
    ),
    if (v.customRide.known)
      (
        'custom',
        v.customRide.label.toUpperCase(),
        DashColors.current.diy,
        v.customRide.todayKm ?? 0,
      ),
  ];
  final max = base.fold(0.0, (a, e) => a > e.$4 ? a : e.$4);
  return [
    for (final e in base)
      ModeBar(e.$1, e.$2, e.$3, e.$4, max <= 0 ? 0.0 : e.$4 / max),
  ];
}

/// Bar fraction per mode, longest ride = 1. (Kept for existing callers.)
Map<DriveMode, double> modeBarFractions(VehicleData v) {
  final km = {
    DriveMode.eco: v.ecoDistance,
    DriveMode.normal: v.normalDistance,
    DriveMode.sport: v.sportDistance,
    DriveMode.hyper: v.hyperDistance,
  };
  final max = km.values.fold(0.0, (a, b) => a > b ? a : b);
  return {for (final e in km.entries) e.key: max <= 0 ? 0.0 : e.value / max};
}

/// Wh/km for the day, 0 for "no row". The scooter's own figure when it
/// sends one. Both Gen 3 scooters of the 2026-11-29 audit (7.1.30, 7.1.90)
/// send it only as a 3-character zero, so there it is OpenDash's "kWh used"
/// over today's distance, once that distance is worth dividing by. Ours is
/// gross: everything that left the pack, with regen not taken off, so it
/// reads higher than a net figure would.
double shownEfficiency({required double scooter, required double kwhToday, required double todayKm}) {
  if (scooter > 0) return scooter;
  if (todayKm < 1 || kwhToday <= 0) return 0;
  return kwhToday * 1000 / todayKm;
}

class TripStatsPage extends ConsumerWidget {
  const TripStatsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(
      vehicleProvider.select(
        (v) => (
          v.dailyDistance,
          v.dailyTopSpeed,
          v.dailyAvgSpeed,
          v.ecoDistance,
          v.normalDistance,
          v.sportDistance,
          v.hyperDistance,
          v.regenRangeKm,
          v.customRide,
        ),
      ),
    );
    final energyUsed = ref.watch(energyUsedProvider);
    final efficiency = shownEfficiency(
      scooter: ref.watch(vehicleProvider.select((v) => v.rideEfficiency)),
      kwhToday: energyUsed,
      todayKm: v.$1,
    );
    final rideDistanceKm = ref.watch(
      vehicleProvider.select((v) => v.rideDistanceKm),
    );
    final useMiles = ref.watch(useMilesProvider);
    final data = VehicleData(
      dailyDistance: v.$1,
      dailyTopSpeed: v.$2,
      dailyAvgSpeed: v.$3,
      ecoDistance: v.$4,
      normalDistance: v.$5,
      sportDistance: v.$6,
      hyperDistance: v.$7,
      regenRangeKm: v.$8,
      energyUsed: energyUsed,
      customRide: v.$9,
    );
    final bars = modeBars(data);

    return Padding(
      padding: WidgetPanel.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text('This ride', style: DashText.caption(20)),
          const SizedBox(height: 6),
          _StatRow(
            key: const ValueKey('trip-this-ride'),
            glyph: TripGlyph.route,
            value: toDisplayDistanceD(rideDistanceKm, useMiles),
            decimals: 1,
            unit: distanceUnit(useMiles),
          ),
          const SizedBox(height: 14),
          Text('Today', style: DashText.caption(20)),
          const SizedBox(height: 6),
          _StatRow(
            key: const ValueKey('trip-today-km'),
            glyph: TripGlyph.route,
            value: toDisplayDistanceD(data.dailyDistance, useMiles),
            decimals: toDisplayDistanceD(data.dailyDistance, useMiles) < 99.95 ? 1 : 0,
            unit: distanceUnit(useMiles),
          ),
          const SizedBox(height: 6),
          _StatRow(
            key: const ValueKey('trip-top'),
            glyph: TripGlyph.topSpeed,
            value: toDisplayDistance(data.dailyTopSpeed, useMiles).toDouble(),
            unit: '${speedUnit(useMiles)} top',
          ),
          const SizedBox(height: 6),
          _StatRow(
            key: const ValueKey('trip-avg'),
            glyph: TripGlyph.average,
            value: toDisplayDistance(data.dailyAvgSpeed, useMiles).toDouble(),
            unit: '${speedUnit(useMiles)} avg',
          ),
          const SizedBox(height: 6),
          _StatRow(
            key: const ValueKey('trip-energy'),
            glyph: TripGlyph.energy,
            value: data.energyUsed,
            decimals: 2,
            unit: 'kWh used',
          ),
          const SizedBox(height: 6),
          _StatRow(
            key: const ValueKey('trip-regen'),
            glyph: TripGlyph.regen,
            iconColor: DashColors.eco,
            value: toDisplayDistanceD(data.regenRangeKm, useMiles),
            decimals: 1,
            unit: '${distanceUnit(useMiles)} regen',
          ),
          if (efficiency > 0) ...[
            const SizedBox(height: 6),
            _StatRow(
              key: const ValueKey('efficiency'),
              glyph: TripGlyph.efficiency,
              value: useMiles ? efficiency * kmPerMile : efficiency,
              unit: 'Wh/${distanceUnit(useMiles)}',
            ),
          ],
          const SizedBox(height: 14),
          Text('By mode', style: DashText.caption(20)),
          const SizedBox(height: 8),
          // Label, bar and distance in the 200 px column at the 20 px text
          // floor: "NORMAL" (86 px) and "6 804 km" (81 px) whole.
          for (final (i, bar) in bars.indexed) ...[
            if (i > 0) const SizedBox(height: 6),
            Row(
              key: ValueKey('mode-bar-${bar.key}'),
              children: [
                SizedBox(
                  width: ModeBar.labelWidth,
                  child: Text(
                    bar.label,
                    style: DashText.caption(20, color: bar.color),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                  ),
                ),
                const SizedBox(width: 4),
                DataBar(
                  fraction: bar.fraction,
                  color: bar.color,
                  width: 16,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${_modeDistance(toDisplayDistanceD(bar.km, useMiles))} ${distanceUnit(useMiles)}',
                    style: DashText.caption(20, color: DashColors.bone),
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// One decimal under 10, as stock draws every mode: whole numbers read a
/// 0.2 km hop as nothing.
String _modeDistance(double d) =>
    d < 9.95 ? d.toStringAsFixed(1) : groupThousands(d.round());

class _StatRow extends StatelessWidget {
  const _StatRow({
    super.key,
    required this.glyph,
    required this.value,
    required this.unit,
    this.iconColor,
    this.decimals = 0,
  });
  final TripGlyph glyph;
  final Color? iconColor;
  final double value;
  final int decimals;
  final String unit;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        TripStatIcon(glyph: glyph, color: iconColor ?? DashColors.ash),
        const SizedBox(width: 12),
        AnimatedValue(
          value: value,
          decimals: decimals,
          style: DashText.value(28),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            unit,
            style: DashText.caption(DashType.floor),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
