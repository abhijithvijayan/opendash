import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../../theme/tokens.dart' show DashTouch;
import '../engine/theme_api.dart';
import 'wild_parts.dart';
import 'wild_readout_pair.dart';

class WildTrip extends StatelessWidget {
  const WildTrip(this.kit, {super.key});

  final ClusterKit kit;

  static const _resetIconSize = 20.0;
  static const _resetSlotWidth = 27.0;
  static const _readoutWidth =
      WildReadoutIcon.width +
      WildReadoutIcon.gap +
      _TripReadout.distanceWidth +
      _resetSlotWidth;
  static const _readoutHeight =
      2 * _TripReadout.height + WildReadoutPair.separatorExtent;

  @override
  Widget build(BuildContext context) => kit.ride(
    (context, ride) => kit.trip((context, trip, tap, reset) {
      final palette = kit.palette;
      final outerInset = (WildLayout.panelWidth - _readoutWidth) / 2;
      final readingCenter =
          (WildLayout.sidePanelHeight - _readoutHeight) / 2 +
          _TripReadout.distanceHeight / 2;

      return Stack(
        fit: StackFit.expand,
        children: [
          WildReadoutPair(
            width: WildLayout.panelWidth,
            first: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                tap(
                  _TripReadout(
                    label: trip.ride ? 'THIS RIDE' : 'TRIP',
                    value: trip.value,
                    unit: trip.distanceUnit,
                    palette: palette,
                    iconKey: const ValueKey('wild-trip-icon'),
                    icon: Icons.route_rounded,
                  ),
                ),
                const SizedBox(width: _resetSlotWidth),
              ],
            ),
            second: _TripReadout(
              label: 'ODOMETER',
              value: ride.odo,
              unit: ride.distanceUnit,
              palette: palette,
              iconKey: const ValueKey('wild-odometer-icon'),
              icon: Icons.speed_rounded,
            ),
            palette: palette,
            readoutsKey: const ValueKey('wild-trip'),
            dividerKey: const ValueKey('wild-trip-divider'),
            dividerFraction: 0.8,
          ),
          if (reset != null)
            Positioned(
              top: readingCenter - DashTouch.control / 2,
              right: outerInset,
              width: DashTouch.min,
              height: DashTouch.control,
              // The glyph uses the narrow visual slot. The tap target
              // extends left over the unit while leaving the number tappable.
              child: reset(
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(
                      right: (_resetSlotWidth - _resetIconSize) / 2,
                    ),
                    child: Icon(
                      Icons.refresh_rounded,
                      key: const ValueKey('wild-trip-reset-icon'),
                      color: palette.ash,
                      size: _resetIconSize,
                      semanticLabel: 'Reset trip',
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }, decimalPlaces: 2),
  );
}

class _TripReadout extends StatelessWidget {
  const _TripReadout({
    required this.label,
    required this.value,
    required this.unit,
    required this.palette,
    required this.iconKey,
    required this.icon,
  });

  static const _numberWidth = 96.0;
  static const _unitGap = 7.0;
  static const _unitWidth = 52.0;
  static const distanceWidth = _numberWidth + _unitGap + _unitWidth;
  static const distanceHeight = 40.0;
  static const _labelGap = 4.0;
  static const _labelHeight = 23.0;
  static const height = distanceHeight + _labelGap + _labelHeight;

  final String label;
  final String? value;
  final String unit;
  final DashPalette palette;
  final Key iconKey;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final valueStyle = wildText(35, palette.bone);
    return SizedBox(
      height: height,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          WildReadoutIcon(
            key: iconKey,
            palette: palette,
            icon: (ink, _) => Icon(icon, size: 40, color: ink),
          ),
          const SizedBox(width: WildReadoutIcon.gap),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                label: value == null ? 'Unavailable' : '$value $unit',
                excludeSemantics: true,
                child: SizedBox(
                  height: distanceHeight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: _numberWidth,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            value ?? '—',
                            key: ValueKey('wild-value-$label'),
                            maxLines: 1,
                            style: valueStyle,
                          ),
                        ),
                      ),
                      const SizedBox(width: _unitGap),
                      SizedBox(
                        width: _unitWidth,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            value == null ? '' : unit,
                            key: ValueKey('wild-unit-$label'),
                            maxLines: 1,
                            style: valueStyle,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: _labelGap),
              SizedBox(
                height: _labelHeight,
                width: distanceWidth,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: wildText(20, palette.ash, weight: FontWeight.w500),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class WildThisTrip extends StatelessWidget {
  const WildThisTrip(this.kit, {super.key});

  final ClusterKit kit;

  @override
  Widget build(BuildContext context) => kit.ride(
    (context, ride) => kit.screenTrip((context, distance) {
      final p = kit.palette;
      return SizedBox(
        width: double.infinity,
        child: Column(
          key: const ValueKey('wild-this-trip'),
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomPaint(
              size: const Size(150, 62),
              painter: _WindingRoad(p.brand ?? p.ash),
            ),
            const SizedBox(height: 5),
            Text(
              distance == null
                  ? '—'
                  : '$distance ${ride.distanceUnit.toLowerCase()}',
              key: const ValueKey('wild-this-trip-distance'),
              style: wildText(42, p.bone, weight: FontWeight.w800),
              maxLines: 1,
            ),
            Text('THIS TRIP', style: wildText(21, p.ash)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: SizedBox(
                width: 164,
                height: 1,
                child: ColoredBox(color: p.slate),
              ),
            ),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: ride.odo == null
                        ? '—'
                        : '${ride.odo} ${ride.distanceUnit.toLowerCase()}',
                    style: wildText(
                      22,
                      ride.odoSeen ? p.ash : p.bone,
                      weight: FontWeight.w800,
                    ),
                  ),
                  TextSpan(text: '  ALL TIME', style: wildText(20, p.ash)),
                ],
              ),
              key: const ValueKey('wild-this-trip-total'),
              maxLines: 1,
            ),
          ],
        ),
      );
    }),
  );
}

class _WindingRoad extends CustomPainter {
  const _WindingRoad(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 108, 1);
    final road = Path()
      ..moveTo(18, 62)
      ..cubicTo(20, 47, 78, 42, 65, 31)
      ..cubicTo(53, 21, 38, 24, 49, 15)
      ..cubicTo(58, 8, 77, 6, 88, 0)
      ..lineTo(93, 0)
      ..cubicTo(86, 6, 70, 11, 67, 17)
      ..cubicTo(61, 25, 98, 23, 99, 36)
      ..cubicTo(101, 48, 67, 54, 66, 62)
      ..close();
    canvas.drawPath(
      road,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0.48),
            color.withValues(alpha: 0.08),
          ],
        ).createShader(const Rect.fromLTWH(0, 0, 108, 62)),
    );

    final center = Path()
      ..moveTo(44, 62)
      ..cubicTo(44, 51, 92, 45, 84, 34)
      ..cubicTo(76, 24, 49, 24, 58, 16)
      ..cubicTo(66, 8, 83, 6, 90, 0);
    final lane = Paint()
      ..color = color.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final measure = center.computeMetrics().first;
    for (var start = 5.0; start < measure.length; start += 12) {
      canvas.drawPath(measure.extractPath(start, start + 6), lane);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WindingRoad old) => old.color != color;
}
