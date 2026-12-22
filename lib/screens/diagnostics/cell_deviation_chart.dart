import 'package:material_ui/material_ui.dart';

import '../../models/battery_diagnostics.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// Each cell drawn up or down from the pack average, in millivolts, over a
/// ±20 mV band. Absolute voltages put 3.874 V and 3.906 V at one height;
/// against the average a low cell drops out of the band where anyone sees it.
class CellDeviationChart extends StatelessWidget {
  const CellDeviationChart({
    super.key,
    required this.cells,
    this.balancing = const [],
    this.ridingCell,
    this.ridingDevMv,
    this.named,
  });

  final List<CellReading> cells;

  /// The cell the verdict names as weak or over-voltage.
  final int? named;
  final List<int> balancing;

  /// The cell that falls away under load, and how far it fell.
  final int? ridingCell;
  final double? ridingDevMv;

  static const height = 392.0;

  /// How far below the average the chart reaches: 90 mV holds a healthy
  /// or uneven pack at a readable size, 190 a weak cell and its fall.
  static double depthFor(List<CellReading> cells, {double? ridingDevMv}) =>
      cells.any((c) => c.state != CellState.missing && c.deviationMv < -80) || (ridingDevMv ?? 0) < -80 ? 190 : 90;

  /// The color a cell is drawn in: in the ±20 mV band, out of it, or red
  /// when it is over-voltage or the cell the verdict names as weak.
  static Color colorFor(CellReading c, {int? named}) {
    if (c.state == CellState.over || c.index == named) return DashColors.critical;
    return c.deviationMv.abs() <= BatteryDiagnostics.balanceThresholdMv ? DashColors.eco : DashColors.warning;
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        key: const ValueKey('diag-cell-chart'),
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _Painter(
            cells: cells,
            balancing: balancing,
            ridingCell: ridingCell,
            ridingDevMv: ridingDevMv,
            named: named,
            down: depthFor(cells, ridingDevMv: ridingCell == null ? null : ridingDevMv),
            bone: DashColors.bone,
            ash: DashColors.ash,
            slate: DashColors.slate,
            eco: DashColors.eco,
            critical: DashColors.critical,
            normal: DashColors.normal,
          ),
        ),
      );
}

class _Painter extends CustomPainter {
  _Painter({
    required this.cells,
    required this.balancing,
    required this.ridingCell,
    required this.ridingDevMv,
    required this.named,
    required this.down,
    required this.bone,
    required this.ash,
    required this.slate,
    required this.eco,
    required this.critical,
    required this.normal,
  });

  final List<CellReading> cells;
  final List<int> balancing;
  final int? ridingCell;
  final double? ridingDevMv;
  final int? named;
  final double down;
  final Color bone, ash, slate, eco, critical, normal;

  static const up = 90.0;
  static const top = 34.0, axis = 64.0, labels = 30.0;

  @override
  void paint(Canvas canvas, Size size) {
    final plotH = size.height - top - labels - 34;
    final k = plotH / (up + down);
    final mid = top + up * k;
    double y(double mv) => mid - mv.clamp(-down, up) * k;
    final w = size.width - axis;

    final band = Rect.fromLTRB(0, y(20), w, y(-20));
    canvas.drawRect(band, Paint()..color = eco.withValues(alpha: 0.08));
    _dashed(canvas, Offset(0, band.top), Offset(w, band.top), eco.withValues(alpha: 0.45));
    _dashed(canvas, Offset(0, band.bottom), Offset(w, band.bottom), eco.withValues(alpha: 0.45));
    for (final mv in [60.0, -60.0, if (down > 120) -120.0, if (down > 180) -180.0]) {
      _dashed(canvas, Offset(0, y(mv)), Offset(w, y(mv)), slate);
    }
    canvas.drawRect(Rect.fromLTWH(0, mid - 1, w, 2), Paint()..color = bone);
    for (final mv in [60, 20, -20, -60, if (down > 120) -120, if (down > 180) -180]) {
      _text(canvas, '${mv > 0 ? '+' : ''}$mv', Offset(w + 10, y(mv.toDouble()) - 12), ash, align: TextAlign.left);
    }

    if (cells.isEmpty) return;
    final slot = w / cells.length;
    for (var i = 0; i < cells.length; i++) {
      final c = cells[i];
      final cx = slot * i + slot / 2;
      final barW = slot * 0.6;
      final numberY = size.height - labels;
      final strays = c.deviationMv.abs() > 20 || c.state == CellState.over;
      _text(canvas, '${c.index}', Offset(cx, numberY), strays ? bone : ash, bold: strays);
      if (c.state == CellState.missing) {
        final r = Rect.fromCenter(center: Offset(cx, mid), width: barW, height: 40 * k * 2);
        _dashedRect(canvas, r, ash);
        _text(canvas, '–', Offset(cx, mid - 12), ash);
        continue;
      }
      final color = CellDeviationChart.colorFor(c, named: named);
      final dev = c.deviationMv;
      final end = y(dev);
      final bar = Rect.fromLTRB(cx - barW / 2, dev >= 0 ? end : mid, cx + barW / 2, dev >= 0 ? mid : end);
      final r = const Radius.circular(4);
      canvas.drawRRect(
        dev >= 0 ? RRect.fromRectAndCorners(bar, topLeft: r, topRight: r) : RRect.fromRectAndCorners(bar, bottomLeft: r, bottomRight: r),
        Paint()..color = color,
      );
      if (dev > up || dev < -down) {
        final tip = dev > 0 ? end - 8 : end + 8;
        canvas.drawPath(
          Path()
            ..moveTo(cx - 7, end)
            ..lineTo(cx, tip)
            ..lineTo(cx + 7, end)
            ..close(),
          Paint()..color = color,
        );
      }
      if (c.index == ridingCell && ridingDevMv != null && ridingDevMv! < dev) {
        final low = y(ridingDevMv!);
        _dashedRect(canvas, Rect.fromLTRB(cx - slot * 0.4, mid, cx + slot * 0.4, low), critical, openTop: true);
        // Two short lines: one would be wider than a cell's slot.
        _text(canvas, '${ridingDevMv!.round()}', Offset(cx, low + 4), critical);
        _text(canvas, 'riding', Offset(cx, low + 26), critical);
      }
      final label = '${dev > 0 ? '+' : ''}${dev.round()}';
      final ly = dev >= 0 ? (end - 26).clamp(top - 4, mid) : (end + 4).clamp(mid, numberY - 26);
      if (!(c.index == ridingCell && ridingDevMv != null && ridingDevMv! < dev)) {
        _text(canvas, label, Offset(cx, ly.toDouble()), strays ? color : ash);
      } else {
        _text(canvas, label, Offset(cx - slot * 0.9, (end - 12).toDouble()), color);
      }
      if (balancing.contains(c.index)) {
        canvas.drawCircle(Offset(cx, 14), 13, Paint()
          ..color = normal
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
        _text(canvas, 'B', Offset(cx, 2), normal, size: 16);
      }
    }
  }

  void _text(Canvas canvas, String s, Offset at, Color color, {TextAlign align = TextAlign.center, bool bold = false, double size = 20}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: DashText.caption(size, color: color).copyWith(fontWeight: bold ? FontWeight.w600 : null)),
      textDirection: TextDirection.ltr,
      textAlign: align,
    )..layout();
    final dx = align == TextAlign.center ? at.dx - tp.width / 2 : at.dx;
    tp.paint(canvas, Offset(dx, at.dy));
  }

  void _dashed(Canvas canvas, Offset a, Offset b, Color color) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var x = a.dx; x < b.dx; x += 10) {
      canvas.drawLine(Offset(x, a.dy), Offset((x + 5).clamp(a.dx, b.dx), b.dy), p);
    }
  }

  void _dashedRect(Canvas canvas, Rect r, Color color, {bool openTop = false}) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 2;
    void dash(Offset a, Offset b) {
      final len = (b - a).distance;
      final dir = (b - a) / len;
      for (var t = 0.0; t < len; t += 10) {
        canvas.drawLine(a + dir * t, a + dir * (t + 5 > len ? len : t + 5), p);
      }
    }

    if (!openTop) dash(r.topLeft, r.topRight);
    dash(r.topRight, r.bottomRight);
    dash(r.bottomRight, r.bottomLeft);
    dash(r.bottomLeft, r.topLeft);
  }

  @override
  bool shouldRepaint(_Painter old) => true;
}
