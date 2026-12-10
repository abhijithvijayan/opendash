import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../../theme/tokens.dart' show DashTouch;
import '../engine/theme_api.dart';
import 'wild_parts.dart';

class WildCharging extends StatelessWidget {
  const WildCharging(this.kit, {super.key});
  final ClusterKit kit;

  // Compensate for the charging artwork's transparent margins.
  static const _arcX = 640.0;
  static const _arcY = 335.0;
  static const _arcCenter = Offset(_arcX, _arcY);
  static const _artwork = Rect.fromLTWH(
    _arcX - 260 * WildLayout.heroScale,
    _arcY - 249 * WildLayout.heroScale,
    474 * WildLayout.heroScale,
    474 * WildLayout.heroScale,
  );
  static const _arcSize = 446 * WildLayout.heroScale;

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    return kit.charging((context, c) {
      final soc = c.soc?.clamp(0, 100);
      final showEstimates = !c.complete && !c.notCharging && !c.stale;
      // The wider completed readout clears the foliage on the left.
      final readoutShift = c.complete ? 18.0 : 0.0;
      return Stack(
        key: const ValueKey('wild-charging'),
        children: [
          Positioned.fromRect(
            rect: _artwork,
            child: const WildArtwork(
              'charge',
              key: ValueKey('wild-charge-art'),
            ),
          ),
          Positioned.fromRect(
            rect: Rect.fromCenter(
              center: _arcCenter,
              width: _arcSize,
              height: _arcSize,
            ),
            child: CustomPaint(painter: _ChargeArc(soc, p.charging, p.slate)),
          ),
          Positioned.fromRect(
            rect: Rect.fromLTWH(
              445 + readoutShift,
              showEstimates ? 175 : 194,
              390,
              114,
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  soc == null ? '—' : '$soc%',
                  key: const ValueKey('wild-charge-soc'),
                  style: wildText(150, p.bone).copyWith(
                    height: 0.76,
                    leadingDistribution: TextLeadingDistribution.even,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: WildLayout.leftPanelLeft,
            width: 238,
            top: WildLayout.chargeLeftMetricsTop,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WildMetricPair(
                  first: WildMetric(
                    label: 'CHARGING POWER',
                    value: c.stale || c.rateKw == null ? '—' : '${c.rateKw} kW',
                    palette: p,
                  ),
                  second: WildMetric(
                    label: 'ENERGY USED',
                    value: c.stale ? '—' : '${c.addedKwh} kWh',
                    palette: p,
                  ),
                ),
                if (c.balancing && !c.stale) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Cell balancing in progress',
                    style: wildText(25, p.ash),
                  ),
                ],
              ],
            ),
          ),
          Positioned(
            left: 966,
            width: 260,
            top: WildLayout.chargeRightMetricsTop,
            child: WildMetricPair(
              first: WildMetric(
                label: 'BATTERY TEMP',
                value: wildTemp(c.pack.text, c.tempUnit),
                palette: p,
                battery: true,
                level: c.pack.level,
              ),
              second: WildMetric(
                label: 'CHARGE STARTED',
                value: c.stale ? '—' : c.started ?? '—',
                palette: p,
                icon: Icons.schedule_outlined,
              ),
            ),
          ),
          Positioned(
            left: 386 + readoutShift,
            right: 386 - readoutShift,
            // Keep the readouts above the animals and foliage at the bottom.
            top: showEstimates ? 250 : 297,
            child: Column(
              children: [
                kit.chargeLimitKey(
                  SizedBox(
                    height: DashTouch.min,
                    child: Align(
                      alignment: showEstimates
                          ? Alignment.bottomCenter
                          : Alignment.center,
                      child: Text(
                        c.stale ? 'Charge status unavailable' : c.status,
                        key: const ValueKey('wild-charge-label'),
                        style: wildText(
                          36.25,
                          c.stale || c.notCharging ? p.warning : p.charging,
                        ),
                        maxLines: 2,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
                if (c.notCharging && !c.stale)
                  Text('Check charger connection', style: wildText(25, p.ash)),
                if (showEstimates)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (soc == null || soc < 80)
                        _estimate(p, c.to80At, '80% at'),
                      _estimate(p, c.fullAt, '100% at'),
                    ],
                  ),
              ],
            ),
          ),
        ],
      );
    });
  }

  Widget _estimate(DashPalette p, String? value, String label) => SizedBox(
    width: 158,
    child: Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(value ?? '—', maxLines: 1, style: wildText(35, p.bone)),
        ),
        const SizedBox(height: 3),
        Text(label, style: wildText(25, p.ash)),
      ],
    ),
  );
}

class _ChargeArc extends CustomPainter {
  const _ChargeArc(this.soc, this.fill, this.track);
  final int? soc;
  final Color fill;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final circle = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: size.shortestSide / 2 - 10 * WildLayout.heroScale,
    );
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(
      circle.center,
      circle.width / 2,
      pen
        ..color = track
        ..strokeWidth = 2 * WildLayout.heroScale,
    );
    if (soc case final percent? when percent > 0) {
      canvas.drawArc(
        circle,
        2 * math.pi / 3,
        2 * math.pi * percent / 100,
        false,
        pen
          ..color = fill
          ..strokeWidth = 17 * WildLayout.heroScale,
      );
    }
  }

  @override
  bool shouldRepaint(_ChargeArc old) =>
      old.soc != soc || old.fill != fill || old.track != track;
}
