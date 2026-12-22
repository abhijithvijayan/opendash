import 'package:flutter/widgets.dart';

/// The pill that marks an edge a finger can pull from, as a phone's home
/// bar does: [width] x [height], [inset] in from the edge, while the whole
/// band behind it takes the stroke. Core's, in core's neutral greys for a
/// light or a dark palette, never a theme's colours. Slimmer and nearer the
/// edge than the island's tab over other apps (`IslandTab.kt`): on the dash
/// the clock sits under the top one and a theme's keys over the bottom one,
/// and at 8 px and 10 in it touched both.
class EdgeHandle extends StatelessWidget {
  const EdgeHandle({super.key, required this.light});

  static const width = 120.0;
  static const height = 6.0;
  static const inset = 6.0;

  /// At least 3:1 against every palette's ground (a non-text mark), and
  /// quieter than the readouts: a full white bar lit the edge at night.
  static const onLight = Color(0xFF5A606B);
  static const onDark = Color(0xFF8C929C);

  static Color colorFor({required bool light}) => light ? onLight : onDark;

  final bool light;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: const Size(width, height),
        painter: _Pill(colorFor(light: light)),
      );
}

class _Pill extends CustomPainter {
  _Pill(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.height / 2)),
      Paint()
        ..color = color
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_Pill old) => old.color != color;
}
