import 'package:material_ui/material_ui.dart';

import '../../state/format_settings.dart';
import '../../models/battery_diagnostics.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../theme/tokens.dart';
import 'diag_info.dart';

/// Where the scale turns from cool to mild, warm and hot on the pack, in
/// °C: the same scale the companion dashboard uses.
const tempStops = [20.0, 35.0, 45.0, 55.0];

/// The balancing resistors run warmer than the pack: Sola calls 20-60°C the
/// healthy band, so the amber/red stops sit higher than the pack scale's.
const resistorTempStops = [20.0, 50.0, 60.0, 68.0];

/// The heat at each stop, cool to hot, from the palette: teal, green, amber,
/// red in every theme, light or dark.
List<Color> heatHues() => [DashColors.charging, DashColors.eco, DashColors.warning, DashColors.critical];

/// How much of the heat a tile takes over the card: enough to read the
/// scale, little enough that the palette's text stays clear on it
/// (`test/battery_diagnostics_widget_test.dart` holds every palette to 4.5).
const heatTint = 0.3;

/// A silent or broken sensor: the palette's neutral, not a heat.
Color tempSilentColor() => DashColors.slate;

/// Where each stop sits on the 20-55° legend bar.
final legendStops = [for (final t in tempStops) (t - tempStops.first) / (tempStops.last - tempStops.first)];

Color _tint(Color heat) => Color.alphaBlend(heat.withValues(alpha: heatTint), DashColors.inkLift);

Color tempTileColor(double c, [List<double> stops = tempStops]) {
  if (!c.isFinite) return tempSilentColor();
  final hues = heatHues();
  if (c <= stops.first) return _tint(hues.first);
  if (c >= stops.last) return _tint(hues.last);
  for (var i = 1; i < stops.length; i++) {
    if (c <= stops[i]) {
      return _tint(Color.lerp(hues[i - 1], hues[i], (c - stops[i - 1]) / (stops[i] - stops[i - 1]))!);
    }
  }
  return _tint(hues.last);
}

/// Six pack sensors plus the controller and motor, three across so the
/// card stands as tall as the chart and electrical cards beside it, with
/// the scale underneath.
class TempHeatmap extends StatelessWidget {
  const TempHeatmap({
    super.key,
    required this.temps,
    this.balancingTempC,
    this.columns = 3,
    this.tileHeight = 132,
    this.spacing = 10,
    this.useFahrenheit = false,
  });
  final List<PackTemperature> temps;

  /// The balancing-resistor temperature; when present it joins the grid as a
  /// final tile on its own warmer scale.
  final double? balancingTempC;
  final bool useFahrenheit;
  final int columns;
  final double tileHeight;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final tiles = [
      for (final t in temps) (t, tempStops),
      if (balancingTempC != null) (PackTemperature(label: 'Balancing', tempC: balancingTempC), resistorTempStops),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (var i = 0; i < tiles.length; i++)
                  TempTile(
                      key: ValueKey('temp-tile-$i'),
                      reading: tiles[i].$1,
                      stops: tiles[i].$2,
                      width: w,
                      height: tileHeight,
                      useFahrenheit: useFahrenheit),
              ],
            ),
            SizedBox(height: spacing),
            _Legend(key: const ValueKey('temp-legend'), width: constraints.maxWidth, useFahrenheit: useFahrenheit),
          ],
        );
      },
    );
  }
}

class TempTile extends StatelessWidget {
  const TempTile(
      {super.key, required this.reading, required this.width, required this.height, this.stops = tempStops, this.useFahrenheit = false});
  final bool useFahrenheit;
  final PackTemperature reading;
  final List<double> stops;
  final double width;
  final double height;

  Color get color => reading.tempC == null ? tempSilentColor() : tempTileColor(reading.tempC!, stops);

  @override
  Widget build(BuildContext context) {
    final t = reading.tempC == null || !reading.tempC!.isFinite ? null : reading.tempC;
    final info = infoFor(tempInfoId(reading.label));
    final tile = _tile(t);
    if (info == null) return tile;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => showDiagInfo(context, reading.label, info),
      child: tile,
    );
  }

  /// The heat itself, untinted: the bar on top of the tile.
  Color get heat {
    final c = reading.tempC;
    if (c == null || !c.isFinite) return tempSilentColor();
    final hues = heatHues();
    if (c <= stops.first) return hues.first;
    if (c >= stops.last) return hues.last;
    for (var i = 1; i < stops.length; i++) {
      if (c <= stops[i]) return Color.lerp(hues[i - 1], hues[i], (c - stops[i - 1]) / (stops[i] - stops[i - 1]))!;
    }
    return hues.last;
  }

  Widget _tile(double? t) {
    final info = infoFor(tempInfoId(reading.label));
    return AnimatedContainer(
      duration: DashMotion.value,
      curve: DashMotion.valueCurve,
      width: width,
      height: height,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: DashColors.ink,
        borderRadius: BorderRadius.circular(DashRadius.card),
        border: Border.all(color: DashColors.slate, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedContainer(
            duration: DashMotion.value,
            height: 8,
            decoration: BoxDecoration(color: heat, borderRadius: BorderRadius.circular(4)),
          ),
          const Spacer(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(t == null ? '—' : toDisplayTemp(t.round(), useFahrenheit).toString(), style: DashText.value(26, color: DashColors.bone)),
              Text('°', style: DashText.value(22, color: DashColors.bone)),
              const Spacer(),
              if (info != null) Text('ⓘ', style: DashText.caption(DashType.floor)),
            ],
          ),
          Text(reading.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(DashType.floor)),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({super.key, required this.width, required this.useFahrenheit});
  final double width;
  final bool useFahrenheit;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Row(
        children: [
          Text('${toDisplayTemp(tempStops.first.round(), useFahrenheit)}°', style: DashText.caption(DashType.floor)),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 6,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                gradient: LinearGradient(colors: heatHues(), stops: legendStops),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text('${toDisplayTemp(tempStops.last.round(), useFahrenheit)}°', style: DashText.caption(DashType.floor)),
        ],
      ),
    );
  }
}
