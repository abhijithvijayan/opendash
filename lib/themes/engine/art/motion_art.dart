// Core's moving art (`ClusterKit.art`), first drawn for the Motion themes:
// one ticker, one painter, fed from the kit's readouts. The art only draws;
// it reads nothing but what the kit hands the cluster, and it takes no taps.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../theme_api.dart';
import 'blades.dart';
import 'ember.dart';
import 'pulse.dart';
import 'ribbon.dart';
import 'terrain.dart';

/// The arts there are, by the name a theme or a pack asks for.
MotionArt createArt(String name) => switch (name) {
      'pulse' => PulseArt(),
      'ember' => EmberArt(),
      'blades' => BladesArt(),
      'ribbon' => RibbonArt(),
      'terrain' => TerrainArt(),
      _ => throw ArgumentError('no art "$name"'),
    };

/// Where the art is drawn on the 1280x768 canvas: its dial, the speed's
/// field it keeps clear, and the rows it stops above. The Motion layout's
/// (the Motion packs), held equal by `test/themes/art_test.dart`.
abstract final class ArtLayout {
  static const center = Offset(640, 370);
  static const hero = Rect.fromLTWH(440, 284, 400, 168);
  static const unitTop = 452.0;
  static const figuresTop = 568.0;
}

double clampD(double v, double a, double b) => v < a ? a : (v > b ? b : v);
double lerpD(double a, double b, double t) => a + (b - a) * t;
double easeOut(double x) => 1 - math.pow(1 - clampD(x, 0, 1), 3).toDouble();
double easeIO(double x) {
  x = clampD(x, 0, 1);
  return x < .5 ? 4 * x * x * x : 1 - math.pow(-2 * x + 2, 3) / 2;
}

Color withA(Color c, double a) => c.withValues(alpha: clampD(a, 0, 1) * c.a);

/// What the art draws from, read once per change of the readouts.
class ArtInput {
  const ArtInput({
    required this.palette,
    required this.accent,
    required this.speed,
    required this.power,
    required this.regen,
    required this.kind,
    this.reverse = false,
    required this.riding,
    this.entrance = 1,
    this.ground,
  });

  final DashPalette palette;

  /// The accent the dash wears now: the mode's, or reverse, parked,
  /// charging.
  final Color accent;

  /// 0..1 of the dial's full scale ([HeroView.dial]: the fastest this
  /// scooter has gone, never a model's number); 0 while stale.
  final double speed;

  /// 0..1 of what this scooter has reported, out or regen.
  final double power;
  final bool regen;
  final HeroKind kind;

  /// Going backward ([HeroView.backward]).
  final bool reverse;

  /// Moving: the ambient motion calms to a steady gauge, and a mode
  /// change plays short and dim. Motion pulls the eye hardest from the
  /// edge of vision, where a rider has the dash.
  final bool riding;

  /// Core's entrance ([ClusterKit.entrance]), 0..1: the art draws in over
  /// it. 1 the rest of the time, so a cluster built again (back from
  /// Settings) shows at once.
  final double entrance;

  /// The theme's ground under the art (null: the palette's ink).
  final BackgroundSpec? ground;

  bool get light => palette.isLight;

  /// The ground's colour at [at] on the 1280x768 canvas, for a veil that
  /// matches it, whichever way its gradient runs.
  Color groundAt(Offset at) => switch (ground) {
    SolidBackground(:final color) => color,
    GradientBackground(:final colors, :final stops, :final begin, :final end) =>
      _along(colors, stops, _t(Alignment(at.dx / 640 - 1, at.dy / 384 - 1), begin, end)),
    _ => palette.ink,
  };

  /// Where [p] falls between [begin] (0) and [end] (1).
  static double _t(Alignment p, Alignment begin, Alignment end) {
    final dx = end.x - begin.x, dy = end.y - begin.y;
    final len = dx * dx + dy * dy;
    if (len == 0) return 0;
    return clampD(((p.x - begin.x) * dx + (p.y - begin.y) * dy) / len, 0, 1);
  }

  static Color _along(List<Color> colors, List<double>? stops, double t) {
    final at = stops ?? [for (var i = 0; i < colors.length; i++) i / (colors.length - 1)];
    for (var i = 1; i < colors.length; i++) {
      if (t <= at[i]) {
        final span = at[i] - at[i - 1];
        return Color.lerp(colors[i - 1], colors[i], span <= 0 ? 1 : (t - at[i - 1]) / span)!;
      }
    }
    return colors.last;
  }
}

/// One theme's drawing and the state it keeps between frames (phases,
/// particles, smoothed values). Paints on the 1280x768 design canvas.
abstract class MotionArt {
  /// Speed and power eased toward the readouts, so the art glides where
  /// the digits jump.
  double speed = 0, power = 0;

  /// 0 at a stop, 1 riding, eased over about a second.
  double calm = 0;

  /// Seconds since the accent last changed (large when it never has).
  double change = 99;

  /// Whether the scooter was moving when the accent last changed.
  bool _changedRiding = false;

  /// The clock at the last frame painted.
  double last = -1;

  /// The accent eased over a mode change, and the one before it.
  Color accent = const Color(0xFFFFFFFF);
  Color previous = const Color(0xFFFFFFFF);

  void advance(ArtInput a, double dt) {
    final k = math.min(1.0, dt * 5);
    speed = lerpD(speed, a.speed, k);
    power = lerpD(power, a.power, k);
    calm = lerpD(calm, a.riding ? 1 : 0, math.min(1.0, dt * 2));
    change += dt;
  }

  void changeTo(Color now, {required bool riding}) {
    previous = tint;
    accent = now;
    change = 0;
    _changedRiding = riding;
  }

  /// How long a mode change plays: short on the move.
  double get changeSpan => _changedRiding ? .6 : 1.2;

  /// The mode change, 0 to 1 over [changeSpan].
  double get changeT => clampD(change / changeSpan, 0, 1);

  /// How bright a mode change plays: dimmer on the move.
  double get changeGain => _changedRiding ? .5 : 1;

  /// The accent eased over three quarters of the change: 0 the old, 1 the
  /// new.
  double get modeK => easeIO(change / (changeSpan * .75));

  /// The accent drawn now, between [previous] and the current one.
  Color get tint => Color.lerp(previous, accent, modeK)!;

  /// A burst that rises and falls over the change.
  double get burst => change < changeSpan ? math.sin(math.pi * change / changeSpan) * changeGain : 0;

  /// How fast the ambient motion runs, and how far it swings: full at a
  /// stop, low on the move.
  double get ambientRate => lerpD(1, .2, calm);
  double get ambientAmp => lerpD(1, .4, calm);

  /// True when this art moves on its own even with nothing changing.
  bool get ambient => false;

  /// Nothing left to draw differently: the ticker may stop.
  bool settled(ArtInput a) =>
      !ambient &&
      a.entrance >= 1 &&
      change >= changeSpan &&
      (speed - a.speed).abs() < 1e-3 &&
      (power - a.power).abs() < 1e-3 &&
      (calm - (a.riding ? 1 : 0)).abs() < 1e-3;

  /// The art as it stands once everything has eased, its own motion back
  /// at its start: for a test that compares two frames of it.
  @visibleForTesting
  void rest(ArtInput a) {
    speed = a.speed;
    power = a.power;
    calm = a.riding ? 1 : 0;
    change = 99;
    previous = accent = a.accent;
    resetPhase();
  }

  /// Puts the art's own motion back at its start ([rest]).
  @protected
  void resetPhase() {}

  /// How much of the art is veiled behind the readouts ([readoutFields]),
  /// 0..1: an art that runs behind them dims there, in the ground's own
  /// colour with a soft edge, so the numbers lead.
  double get veil => 0;

  /// Soft light drawn everywhere, the mode badge's field included.
  void paintUnder(Canvas c, ArtInput a) {}

  /// The art itself, kept off the mode badge ([clearField]).
  void paint(Canvas c, ArtInput a, double dt);
}

/// Hosts a [MotionArt]: ticks it while it moves, at most 30 times a second
/// (the head unit's raster has no room for a second 60 fps layer), stops
/// when it has settled, and repaints it alone, under its own boundary.
class ArtLayer extends StatefulWidget {
  const ArtLayer({super.key, required this.input, required this.create, this.veil, this.clear});
  final ArtInput input;
  final MotionArt Function() create;

  /// Where no art runs, with a soft edge of the ground around it: the
  /// readouts. Null: the Motion layout's ([readoutFields]), veiled as much
  /// as the art says ([MotionArt.veil]); given, always and fully.
  final List<Rect>? veil;

  /// Where no art is drawn at all: the mode badge. Null: [clearField].
  final List<Rect>? clear;

  @override
  State<ArtLayer> createState() => _ArtLayerState();
}

class _ArtLayerState extends State<ArtLayer> with SingleTickerProviderStateMixin {
  late final MotionArt _art = widget.create()
    ..accent = widget.input.accent
    ..previous = widget.input.accent;
  late final Ticker _ticker;
  final _clock = ValueNotifier<double>(0);

  /// The art being drawn, for the tests.
  MotionArt get art => _art;

  /// [MotionArt.rest], drawn on the next frame.
  @visibleForTesting
  void rest() {
    _art.rest(widget.input);
    _clock.value += _frame;
  }
  late final _ArtPainter _painter = _ArtPainter(_art, () => widget.input, _clock, veil: widget.veil, clear: widget.clear);

  /// The clock when the ticker last stopped: a restart counts on from it.
  double _base = 0;

  static const _frame = .030;

  void _tick(Duration e) {
    final now = _base + e.inMicroseconds / 1e6;
    if (_art.last >= 0 && _art.settled(widget.input)) {
      _base = now;
      _ticker.stop();
      return;
    }
    if (_art.last < 0 || now - _clock.value >= _frame) _clock.value = now;
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void didUpdateWidget(ArtLayer old) {
    super.didUpdateWidget(old);
    final now = widget.input.accent;
    if (now != _art.accent) _art.changeTo(now, riding: widget.input.riding);
    if (!_ticker.isActive) _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(key: const ValueKey('motion-art'), size: Size.infinite, painter: _painter),
    ),
  );
}

/// Where no art is drawn: the mode badge.
const clearField = Rect.fromLTWH(530, 190, 220, 92);

/// What a veil keeps clear: the battery, the range and the speed with its
/// unit line, each the whole box the dash protects for it
/// (the Motion packs' protected regions). Inside, no art at all: the figures
/// stand on the ground itself; around, the art fades in over [veilFeather].
/// Dimmed art left inside once made most of a box faint art and its digits
/// a few per cent of what was drawn there (Blades by day, 3.4:1 measured on
/// CI's Linux against 7.2:1 on macOS, 2026-12-01).
const readoutFields = [
  Rect.fromLTWH(96, 300, 280, 112),
  Rect.fromLTWH(904, 300, 280, 112),
  Rect.fromLTRB(440, 284, 840, 484),
];

Path _outside(Iterable<Rect> rects, {double radius = 0}) {
  final holes = Path();
  for (final r in rects) {
    holes.addRRect(RRect.fromRectAndRadius(r, Radius.circular(radius)));
  }
  return Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & const Size(1280, 768)), holes);
}

/// How far a veil's edge fades.
const veilFeather = 32.0;

/// Where the art ends: 16 px over the figures (MotionLayout.figuresTop 568).
const artFloor = 552.0;

/// Repaints on the layer's clock alone: a new readout is drawn on the next
/// tick, never as a frame of its own.
class _ArtPainter extends CustomPainter {
  _ArtPainter(this.art, this.input, this.clock, {List<Rect>? veil, List<Rect>? clear})
      : _fields = veil ?? readoutFields,
        _always = veil != null,
        _outsideFields = _outside(veil ?? readoutFields),
        // The mode's word keeps a clear field: art under a 28 px word drowns it.
        _outsideClear = _outside(clear ?? const [clearField], radius: 24),
        super(repaint: clock);
  final MotionArt art;
  final ArtInput Function() input;
  final ValueNotifier<double> clock;
  final List<Rect> _fields;
  final bool _always;
  final Path _outsideFields, _outsideClear;

  @override
  void paint(Canvas canvas, Size size) {
    final a = input();
    final now = clock.value;
    final dt = art.last < 0 ? 0.0 : clampD(now - art.last, 0, .05);
    art.last = now;
    art.advance(a, dt);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / 1280, size.height / 768);
    art.paintUnder(canvas, a);
    canvas.clipPath(_outsideClear);
    final veil = _always ? 1.0 : art.veil;
    if (veil > 0) canvas.clipPath(_outsideFields);
    art.paint(canvas, a, dt);
    if (veil > 0) {
      for (final r in _fields) {
        softRect(canvas, r, veilFeather, withA(a.groundAt(r.center), veil), fill: false);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ArtPainter old) => old.art != art;
}

// Drawing helpers shared by the arts.

/// An arc, and with [glow] a soft halo [glow] px wider: two translucent
/// strokes, no blur (a blur filter is redrawn on every frame). With
/// [fadeBelow] the arc fades out over the 24 px above that y.
void strokeArc(
  Canvas c,
  Offset center,
  double r,
  double a0,
  double sweep,
  double width,
  Color color, {
  double glow = 0,
  bool round = true,
  double? fadeBelow,
}) {
  final rect = Rect.fromCircle(center: center, radius: r);
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = round ? StrokeCap.round : StrokeCap.butt;
  void pass(double w, Color k) {
    paint.strokeWidth = w;
    if (fadeBelow == null) {
      paint.color = k;
    } else {
      paint
        ..color = const Color(0xFF000000)
        ..shader = linearV(fadeBelow - 24, fadeBelow, [k, withA(k, 0)]);
    }
    c.drawArc(rect, a0, sweep, false, paint);
  }

  if (glow > 0) {
    pass(width + glow, withA(color, .10));
    pass(width + glow / 2, withA(color, .18));
  }
  pass(width, color);
}

/// [r] filled with [color], its edge fading out over [feather] outside it:
/// nine pieces, each pixel drawn once, no blur and no layer.
void softRect(Canvas c, Rect r, double feather, Color color, {bool fill = true}) {
  final clear = withA(color, 0);
  final f = feather;
  if (fill) c.drawRect(r, Paint()..color = color);
  void strip(Rect at, Offset from, Offset to) =>
      c.drawRect(at, Paint()..shader = ui.Gradient.linear(from, to, [color, clear]));
  strip(Rect.fromLTRB(r.left, r.top - f, r.right, r.top), Offset(0, r.top), Offset(0, r.top - f));
  strip(Rect.fromLTRB(r.left, r.bottom, r.right, r.bottom + f), Offset(0, r.bottom), Offset(0, r.bottom + f));
  strip(Rect.fromLTRB(r.left - f, r.top, r.left, r.bottom), Offset(r.left, 0), Offset(r.left - f, 0));
  strip(Rect.fromLTRB(r.right, r.top, r.right + f, r.bottom), Offset(r.right, 0), Offset(r.right + f, 0));
  for (final corner in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
    final box = Rect.fromLTRB(
      corner.dx == r.left ? r.left - f : r.right,
      corner.dy == r.top ? r.top - f : r.bottom,
      corner.dx == r.left ? r.left : r.right + f,
      corner.dy == r.top ? r.top : r.bottom + f,
    );
    c.drawRect(box, Paint()..shader = ui.Gradient.radial(corner, f, [color, clear]));
  }
}

/// 1 above [y] - 24, 0 from [y] down: a soft edge for art that must stop
/// short of a row.
double fadeAbove(double at, double y) => clampD((y - at) / 24, 0, 1);

/// A soft round glow of [color], [radius] across, drawn only inside its
/// circle: the ground stays showing everywhere else.
void glowSpot(Canvas c, Offset center, double radius, Color color, double alpha) {
  if (alpha <= 0) return;
  c.drawCircle(center, radius, Paint()..shader = ui.Gradient.radial(center, radius, [withA(color, alpha), withA(color, 0)]));
}

Path polyPath(List<Offset> pts) {
  final p = Path()..moveTo(pts.first.dx, pts.first.dy);
  for (final o in pts.skip(1)) {
    p.lineTo(o.dx, o.dy);
  }
  return p..close();
}

ui.Gradient linearV(double y0, double y1, List<Color> colors, [List<double>? stops]) =>
    ui.Gradient.linear(Offset(0, y0), Offset(0, y1), colors, stops);
