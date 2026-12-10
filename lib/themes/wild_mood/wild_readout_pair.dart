import 'package:flutter/widgets.dart';

import '../engine/theme_api.dart';
import 'wild_parts.dart';

class WildReadoutPair extends StatelessWidget {
  const WildReadoutPair({
    super.key,
    required this.width,
    required this.first,
    required this.second,
    required this.palette,
    required this.readoutsKey,
    required this.dividerKey,
    required this.dividerFraction,
  });

  final double width;
  final Widget first;
  final Widget second;
  final DashPalette palette;
  final Key readoutsKey;
  final Key dividerKey;
  final double dividerFraction;

  static const _dividerMargin = 11.0;
  static const _dividerHeight = 2.0;
  static const separatorExtent = 2 * _dividerMargin + _dividerHeight;

  @override
  Widget build(BuildContext context) => Align(
    child: SizedBox(
      width: width,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: IntrinsicWidth(
          child: Column(
            key: readoutsKey,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              first,
              const SizedBox(height: _dividerMargin),
              FractionallySizedBox(
                widthFactor: dividerFraction,
                child: DecoratedBox(
                  key: dividerKey,
                  decoration: BoxDecoration(
                    color: palette.slate,
                    borderRadius: BorderRadius.circular(1),
                  ),
                  child: const SizedBox(height: _dividerHeight),
                ),
              ),
              const SizedBox(height: _dividerMargin),
              second,
            ],
          ),
        ),
      ),
    ),
  );
}

class WildReadoutRow extends StatelessWidget {
  const WildReadoutRow({
    super.key,
    required this.label,
    required this.value,
    required this.palette,
    required this.iconKey,
    required this.icon,
    this.level = Level.normal,
    this.maxValueWidth,
  });

  final String label;
  final String value;
  final DashPalette palette;
  final Key iconKey;
  final Widget Function(Color ink, Color tint) icon;
  final Level level;
  final double? maxValueWidth;

  @override
  Widget build(BuildContext context) {
    final reading = Text(
      value,
      key: ValueKey('wild-value-$label'),
      maxLines: 1,
      style: wildText(35, levelColor(level, palette, palette.bone)),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        WildReadoutIcon(key: iconKey, palette: palette, icon: icon),
        const SizedBox(width: WildReadoutIcon.gap),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (maxValueWidth case final maxWidth?)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: reading,
                ),
              )
            else
              reading,
            const SizedBox(height: 4),
            Text(
              label,
              style: wildText(20, palette.ash, weight: FontWeight.w500),
            ),
          ],
        ),
      ],
    );
  }
}

class WildReadoutIcon extends StatelessWidget {
  const WildReadoutIcon({super.key, required this.palette, required this.icon});

  static const width = 54.0;
  static const gap = 14.0;

  final DashPalette palette;
  final Widget Function(Color ink, Color tint) icon;

  @override
  Widget build(BuildContext context) {
    final ink = palette.brand ?? palette.bone;
    final tint = Color.lerp(
      palette.inkLift,
      ink,
      palette.isLight ? 0.33 : 0.17,
    )!;
    return SizedBox.square(
      dimension: width,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tint,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Center(
          child: SizedBox.square(dimension: 40, child: icon(ink, tint)),
        ),
      ),
    );
  }
}
