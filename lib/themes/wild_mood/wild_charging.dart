import 'package:flutter/widgets.dart';

import '../engine/theme_api.dart';
import 'wild_charge_hero.dart';
import 'wild_charge_power.dart';
import 'wild_parts.dart';
import 'wild_readout_pair.dart';

class WildCharging extends StatelessWidget {
  const WildCharging(this.kit, {super.key});
  final ClusterKit kit;

  static const _details = Rect.fromLTWH(
    966,
    WildLayout.chargeRightMetricsTop,
    260,
    154,
  );

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    return kit.charging((context, c) {
      return Stack(
        key: const ValueKey('wild-charging'),
        children: [
          Positioned.fromRect(
            rect: WildChargeHero.bounds,
            child: WildChargeHero(kit, c),
          ),
          Positioned(
            left: WildLayout.leftPanelLeft,
            width: 238,
            top: WildLayout.chargeLeftMetricsTop,
            height: 154,
            child: WildChargePower(kit, c.charger),
          ),
          Positioned.fromRect(
            rect: _details,
            child: WildReadoutPair(
              key: const ValueKey('wild-charge-details-slot'),
              width: _details.width,
              palette: p,
              readoutsKey: const ValueKey('wild-charge-details'),
              dividerKey: const ValueKey('wild-charge-details-divider'),
              dividerFraction: 0.8,
              first: WildReadoutRow(
                label: 'BATTERY TEMP',
                value: wildTemp(c.pack.text, c.tempUnit),
                palette: p,
                level: c.pack.level,
                iconKey: const ValueKey('wild-charge-details-battery'),
                icon: (ink, _) =>
                    CustomPaint(painter: _ChargeDetailIcon(ink, clock: false)),
              ),
              second: WildReadoutRow(
                label: 'CHARGE STARTED',
                value: c.hasTelemetry ? c.started ?? '—' : '—',
                palette: p,
                maxValueWidth:
                    _details.width -
                    WildReadoutIcon.width -
                    WildReadoutIcon.gap,
                iconKey: const ValueKey('wild-charge-details-clock'),
                icon: (ink, _) =>
                    CustomPaint(painter: _ChargeDetailIcon(ink, clock: true)),
              ),
            ),
          ),
        ],
      );
    });
  }
}

class _ChargeDetailIcon extends CustomPainter {
  const _ChargeDetailIcon(this.ink, {required this.clock});

  final Color ink;
  final bool clock;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 40, size.height / 40);
    final paint = Paint()..color = ink;
    if (!clock) {
      canvas.drawRRect(
        RRect.fromLTRBR(1, 11, 33, 29, const Radius.circular(4)),
        paint,
      );
      canvas.drawRRect(
        RRect.fromLTRBR(35, 16, 39, 24, const Radius.circular(2)),
        paint,
      );
      return;
    }
    const center = Offset(20, 20);
    canvas.drawCircle(
      center,
      14.5,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    final hands = Path()
      ..moveTo(20, 12)
      ..lineTo(20, 21)
      ..lineTo(26, 25);
    canvas.drawPath(
      hands,
      paint
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_ChargeDetailIcon old) =>
      old.ink != ink || old.clock != clock;
}
