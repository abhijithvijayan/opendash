import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../engine/theme_api.dart';
import 'wild_parts.dart';

class WildCharging extends StatelessWidget {
  const WildCharging(this.kit, {super.key});
  final ClusterKit kit;

  // Compensate for the charging artwork's transparent margins.
  static const _artwork = Rect.fromLTWH(380, 86, 474, 474);
  static const _arcCenter = Offset(640, 335);

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    return kit.charging((context, c) {
      final soc = c.soc?.clamp(0, 100);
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
            rect: Rect.fromCenter(center: _arcCenter, width: 446, height: 446),
            child: CustomPaint(painter: _ChargeArc(soc, p.charging, p.slate)),
          ),
          Positioned.fromRect(
            rect: WildLayout.hero,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  soc == null ? '—' : '$soc%',
                  key: const ValueKey('wild-charge-soc'),
                  style: wildText(120, p.bone),
                ),
              ),
            ),
          ),
          Positioned(
            left: 98,
            width: 238,
            top: WildLayout.sidePanelTop,
            child: WildMetricPair(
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
          ),
          Positioned(
            left: 925,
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
            left: 386,
            right: 386,
            top: 544,
            child: Column(
              children: [
                kit.chargeLimitKey(
                  Center(
                    child: Text(
                      c.stale ? 'Charge status unavailable' : c.status,
                      key: const ValueKey('wild-charge-label'),
                      style: wildText(
                        29,
                        c.stale || c.notCharging ? p.warning : p.charging,
                      ),
                      maxLines: 2,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                if (c.notCharging && !c.stale)
                  Text('Check charger connection', style: wildText(20, p.ash)),
                if (!c.complete && !c.notCharging && !c.stale)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (soc == null || soc < 80)
                        _estimate(p, c.to80At, '80% at'),
                      _estimate(p, c.fullAt, '100% at'),
                    ],
                  ),
                if (c.balancing && !c.stale)
                  Text(
                    'Cell balancing in progress',
                    style: wildText(20, p.ash),
                  ),
              ],
            ),
          ),
        ],
      );
    });
  }

  Widget _estimate(DashPalette p, String? value, String label) => SizedBox(
    width: 190,
    child: Column(
      children: [
        Text(value ?? '—', maxLines: 1, style: wildText(28, p.bone)),
        const SizedBox(height: 3),
        Text(label, style: wildText(20, p.ash)),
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
      radius: size.shortestSide / 2 - 10,
    );
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(
      circle.center,
      circle.width / 2,
      pen
        ..color = track
        ..strokeWidth = 2,
    );
    if (soc case final percent? when percent > 0) {
      canvas.drawArc(
        circle,
        2 * math.pi / 3,
        2 * math.pi * percent / 100,
        false,
        pen
          ..color = fill
          ..strokeWidth = 17,
      );
    }
  }

  @override
  bool shouldRepaint(_ChargeArc old) =>
      old.soc != soc || old.fill != fill || old.track != track;
}
