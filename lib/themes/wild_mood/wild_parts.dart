import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../engine/theme_api.dart';

TextStyle wildText(
  double size,
  Color color, {
  FontWeight weight = FontWeight.w600,
}) => TextStyle(
  fontFamily: 'Archivo',
  height: 1.12,
  fontSize: size,
  fontWeight: weight,
  fontFeatures: const [FontFeature.tabularFigures()],
  color: color,
);

String wildTemp(String? value, String unit) =>
    value == null ? '—' : '$value$unit';

enum WildPage {
  temperatures('Temperatures'),
  music('Music'),
  power('Power'),
  torque('Torque'),
  trip('Trip'),
  thisTrip('This Trip'),
  weather('Weather');

  const WildPage(this.label);
  final String label;
}

abstract final class WildLayout {
  static const leftPagesId = 'wild-mood-left';
  static const rightPagesId = 'wild-mood-data';
  static const leftPages = [
    WildPage.temperatures,
    WildPage.music,
    WildPage.power,
    WildPage.torque,
    WildPage.trip,
    WildPage.thisTrip,
    WildPage.weather,
  ];
  static const rightPages = [
    WildPage.torque,
    WildPage.trip,
    WildPage.temperatures,
    WildPage.music,
    WildPage.power,
    WildPage.thisTrip,
    WildPage.weather,
  ];
  static const heroScale = 1.25;
  static const rideArtwork = Rect.fromLTWH(
    640 - 518 * heroScale / 2,
    326 - 468 * heroScale / 2,
    518 * heroScale,
    468 * heroScale,
  );
  static const rideDisc = Rect.fromLTWH(
    640 - 294 * heroScale / 2,
    321 - 294 * heroScale / 2,
    294 * heroScale,
    294 * heroScale,
  );
  static const rideHero = Rect.fromLTWH(445, 166, 390, 270);
  static const sidePanelCenterY = 337.0;
  static const sidePanelHeight = 244.0;
  static const sidePanelTop = sidePanelCenterY - sidePanelHeight / 2;
  static const panelWidth = 256.0;
  static const leftPanelLeft = 54.0;
  static const rightPanelLeft = 970.0;
  static const chargeLeftMetricsTop = 260.0;
  static const chargeRightMetricsTop = sidePanelCenterY - 33;
}

class WildArtwork extends StatelessWidget {
  const WildArtwork(this.name, {super.key});
  final String name;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Image.asset(
      'assets/themes/wild/$name.webp',
      fit: BoxFit.contain,
      excludeFromSemantics: true,
    ),
  );
}

class WildTrunk extends StatelessWidget {
  const WildTrunk(this.kit, {super.key});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) => kit.trunkKey(
    size: const Size(196, 80),
    style: ControlStyle(
      fill: const Color(0xFFEEDBA8),
      foreground: const Color(0xFF173C30),
      radius: 30,
      labelSize: 24,
      faceInsets: const EdgeInsets.only(top: 14, bottom: 6),
      customGlyph: (color) =>
          Icon(Icons.inventory_2_outlined, size: 34, color: color),
    ),
  );
}

class WildBattery extends StatefulWidget {
  const WildBattery(this.kit, {super.key});
  final ClusterKit kit;

  @override
  State<WildBattery> createState() => _BatteryState();
}

class _BatteryState extends State<WildBattery> {
  bool _showRange = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.kit.palette;
    return widget.kit.battery((context, b) {
      Widget value(String label, String text, Color color) => Semantics(
        label: label,
        value: text,
        button: true,
        child: GestureDetector(
          key: const ValueKey('wild-battery'),
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _showRange = !_showRange),
          child: Row(
            children: [
              WildBatteryIcon(
                size: 34,
                color: levelColor(b.level, p, p.brand ?? p.bone),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(text, maxLines: 1, style: wildText(29, color)),
                ),
              ),
            ],
          ),
        ),
      );
      if (_showRange) {
        return widget.kit.range(
          (context, r) => value(
            'Estimated range',
            r.value == null ? '—' : '${r.value} ${r.unit.toLowerCase()}',
            levelColor(r.level, p, r.seen || r.approx ? p.ash : p.bone),
          ),
        );
      }
      return value(
        'Battery charge',
        b.soc == null ? '—' : '${b.soc}%',
        levelColor(b.level, p, b.seen ? p.ash : p.bone),
      );
    });
  }
}

class WildBatteryIcon extends StatelessWidget {
  const WildBatteryIcon({required this.color, required this.size, super.key});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final glyphSize = size * 1.25;
    return SizedBox.square(
      dimension: size,
      child: OverflowBox(
        minWidth: glyphSize,
        minHeight: glyphSize,
        maxWidth: glyphSize,
        maxHeight: glyphSize,
        child: Image.asset(
          'assets/themes/wild/battery.png',
          width: glyphSize,
          height: glyphSize,
          color: color,
          excludeFromSemantics: true,
        ),
      ),
    );
  }
}

class WildMetric extends StatelessWidget {
  const WildMetric({
    super.key,
    required this.label,
    required this.value,
    required this.palette,
    this.icon,
    this.battery = false,
    this.level = Level.normal,
    this.fitValue = false,
  });

  final String label;
  final String value;
  final DashPalette palette;
  final IconData? icon;
  final bool battery;
  final Level level;
  final bool fitValue;

  @override
  Widget build(BuildContext context) {
    final readout = Text(
      value,
      key: ValueKey('wild-value-$label'),
      maxLines: 1,
      overflow: fitValue ? TextOverflow.visible : TextOverflow.ellipsis,
      style: wildText(35, levelColor(level, palette, palette.bone)),
    );
    return Row(
      children: [
        if (battery || icon != null) ...[
          if (battery)
            WildBatteryIcon(color: palette.brand ?? palette.bone, size: 36)
          else
            Icon(icon, size: 36, color: palette.brand),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (fitValue)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: readout,
                )
              else
                readout,
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: wildText(20, palette.ash, weight: FontWeight.w500),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class WildMetricPair extends StatelessWidget {
  const WildMetricPair({super.key, required this.first, required this.second});
  final WildMetric first;
  final WildMetric second;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      first,
      const SizedBox(height: 11),
      ColoredBox(
        color: first.palette.slate,
        child: const SizedBox(height: 1, width: double.infinity),
      ),
      const SizedBox(height: 11),
      second,
    ],
  );
}
