import 'package:flutter/widgets.dart';

import '../engine/theme_api.dart';
import 'wild_parts.dart';
import 'wild_progress.dart';

class WildChargePower extends StatelessWidget {
  const WildChargePower(this.kit, this.charger, {super.key});

  final ClusterKit kit;
  DashPalette get palette => kit.palette;
  final ChargerKind charger;

  @override
  Widget build(BuildContext context) =>
      kit.chargingPower(charger, _buildReadout);

  Widget _buildReadout(BuildContext context, ChargingPowerView power) {
    final (kw: kw, ratingW: maxW, balancing: balancing) = power;
    return Stack(
      key: const ValueKey('wild-charge-power'),
      alignment: Alignment.topCenter,
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: -50,
          child: CustomPaint(
            size: const Size(76, 120),
            painter: _ChargeBolt(palette),
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (kw == null)
                _readout(null, maxW)
              else
                TweenAnimationBuilder<double>(
                  tween: Tween(end: kw),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  builder: (_, reading, _) => _readout(reading, maxW),
                ),
              const SizedBox(height: 6),
              _BalancingPill(palette, balancing),
            ],
          ),
        ),
      ],
    );
  }

  Widget _readout(double? kw, double ratingW) {
    final value = kw == null ? '—' : '${kw.toStringAsFixed(2)} kW';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          key: const ValueKey('wild-value-CHARGING POWER'),
          maxLines: 1,
          style: wildText(36, palette.bone, weight: FontWeight.w800),
        ),
        Text('CHARGING POWER', style: wildText(20, palette.ash)),
        const SizedBox(height: 4),
        SizedBox(
          width: 192,
          child: WildProgress(
            key: const ValueKey('wild-charge-power-progress'),
            fraction: kw == null || ratingW <= 0
                ? null
                : (kw * 1000 / ratingW).clamp(0.0, 1.0),
            fill: palette.bone,
            track: palette.slate,
            gradient: wildSpectrum,
            label: 'Charging power indicator',
            value: kw == null
                ? 'Unavailable'
                : ratingW <= 0
                ? 'Charger rating unavailable'
                : value,
          ),
        ),
      ],
    );
  }
}

class _BalancingPill extends StatelessWidget {
  const _BalancingPill(this.palette, this.status);

  final DashPalette palette;
  final bool? status;

  @override
  Widget build(BuildContext context) {
    final active = status == true;
    final iconColor = active
        ? (palette.isLight ? palette.eco : palette.charging)
        : palette.slate;
    final tint = active ? palette.charging : palette.ash;
    final label = switch (status) {
      true => 'Cell Balancing Active',
      false => 'Cell Balancing Inactive',
      null => 'Cell Balancing Unavailable',
    };
    return Container(
      key: const ValueKey('wild-charge-balancing'),
      width: 228,
      height: 27,
      decoration: BoxDecoration(
        color: Color.lerp(palette.inkLift, tint, palette.isLight ? 0.17 : 0.15),
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          CustomPaint(
            size: const Size.square(15),
            painter: _BalanceGlyph(
              active,
              iconColor,
              active && palette.isLight ? palette.inkLift : palette.ink,
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: active ? palette.bone : palette.ash,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChargeBolt extends CustomPainter {
  const _ChargeBolt(this.palette);
  final DashPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 318, size.height / 421);
    final paint = Paint();
    final outer = Path()
      ..moveTo(219, 4)
      ..quadraticBezierTo(233, -7, 232, 11)
      ..lineTo(191, 151)
      ..lineTo(309, 151)
      ..quadraticBezierTo(323, 151, 316, 164)
      ..lineTo(96, 419)
      ..quadraticBezierTo(85, 427, 88, 410)
      ..lineTo(128, 255)
      ..lineTo(9, 255)
      ..quadraticBezierTo(-4, 255, 2, 243)
      ..close();
    final inner = Path()
      ..moveTo(191, 77)
      ..lineTo(152, 200)
      ..lineTo(214, 200)
      ..quadraticBezierTo(221, 200, 217, 207)
      ..lineTo(125, 363)
      ..lineTo(166, 234)
      ..lineTo(106, 234)
      ..quadraticBezierTo(98, 234, 102, 227)
      ..close();
    canvas.drawPath(outer, paint..color = palette.eco.withValues(alpha: 0.17));
    canvas.drawPath(
      inner,
      paint..color = palette.charging.withValues(alpha: 0.44),
    );
  }

  @override
  bool shouldRepaint(_ChargeBolt old) => old.palette != palette;
}

class _BalanceGlyph extends CustomPainter {
  const _BalanceGlyph(this.active, this.fill, this.mark);
  final bool active;
  final Color fill;
  final Color mark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas.drawCircle(center, size.width / 2, Paint()..color = fill);
    final path = Path();
    if (active) {
      path
        ..moveTo(4, 7.5)
        ..lineTo(6.5, 10)
        ..lineTo(11, 5.5);
    } else {
      path
        ..moveTo(4.5, 7.5)
        ..lineTo(10.5, 7.5);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = mark
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_BalanceGlyph old) =>
      old.active != active || old.fill != fill || old.mark != mark;
}
