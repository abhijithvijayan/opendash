import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui show Image;
import 'dart:ui' show ImageFilter, TileMode;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme_pack/core_data.dart';

/// A local frosted surface over a wallpaper where dashboard content needs
/// extra contrast. The photo stays clear across the rest of the screen.
///
/// Inside a [GlassScope] whose ground has published its blurred copy, the
/// glass is that copy's piece under it: a live backdrop blur cannot be cached
/// and re-blurred every plate on every frame on the head unit's GPU. Outside a
/// scope (a preview tile) it blurs what lies behind it.
class WallpaperGlass extends StatelessWidget {
  const WallpaperGlass({
    super.key,
    required this.tint,
    required this.strength,
    this.radius = 14,
    this.child,
  });

  final Color tint;
  final double strength;
  final double radius;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    if (strength <= 0) return child ?? const SizedBox.expand();
    final opacity = PackCore.glassOpacity(strength);
    final tinted = DecoratedBox(
      decoration: BoxDecoration(
        color: tint.withValues(alpha: opacity),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            tint.withValues(alpha: opacity),
            tint.withValues(alpha: opacity * 0.72),
          ],
        ),
        border: Border.all(
          color: tint.withValues(
            alpha: (opacity * 0.48).clamp(0.035, 0.2).toDouble(),
          ),
        ),
      ),
      child: child ?? const SizedBox.expand(),
    );
    final scope = GlassScope._of(context);
    final shape = BorderRadius.circular(radius);
    if (scope == null) {
      return _GlassMark(child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: PackCore.glassBlur,
            sigmaY: PackCore.glassBlur,
            tileMode: TileMode.clamp,
          ),
          child: tinted,
        ),
      ));
    }
    return _GlassMark(child: ClipRRect(
      borderRadius: shape,
      child: ValueListenableBuilder<ui.Image?>(
        valueListenable: scope.blurred,
        builder: (context, image, child) => image == null
            ? child!
            : _GlassPiece(image: image, scope: scope, child: child),
        child: tinted,
      ),
    ));
  }
}

/// [WallpaperGlass] in the shape of [path], in its own box, its tint even:
/// plates and a ring that meet are drawn as one glass, never as two over
/// each other, at the strongest strength any of them needs.
class ShapedGlass extends StatelessWidget {
  const ShapedGlass({
    super.key,
    required this.tint,
    required this.strength,
    required this.path,
  });

  final Color tint;
  final double strength;
  final Path path;

  @override
  Widget build(BuildContext context) {
    if (strength <= 0) return const SizedBox.expand();
    final opacity = PackCore.glassOpacity(strength);
    final tinted = CustomPaint(
      foregroundPainter: _Edge(
        path,
        tint.withValues(alpha: (opacity * 0.48).clamp(0.035, 0.2).toDouble()),
      ),
      child: ColoredBox(
        color: tint.withValues(alpha: opacity),
        child: const SizedBox.expand(),
      ),
    );
    final scope = GlassScope._of(context);
    final clip = _PathClip(path);
    if (scope == null) {
      return _GlassMark(
        child: ClipPath(
          clipper: clip,
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: PackCore.glassBlur,
              sigmaY: PackCore.glassBlur,
              tileMode: TileMode.clamp,
            ),
            child: tinted,
          ),
        ),
      );
    }
    return _GlassMark(
      child: ClipPath(
        clipper: clip,
        child: ValueListenableBuilder<ui.Image?>(
          valueListenable: scope.blurred,
          builder: (context, image, child) => image == null
              ? child!
              : _GlassPiece(image: image, scope: scope, child: child),
          child: tinted,
        ),
      ),
    );
  }
}

class _PathClip extends CustomClipper<Path> {
  const _PathClip(this.path);
  final Path path;

  @override
  Path getClip(Size size) => path;

  @override
  bool shouldReclip(_PathClip old) => !identical(old.path, path);
}

class _Edge extends CustomPainter {
  const _Edge(this.path, this.color);
  final Path path;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    path,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color,
  );

  @override
  bool shouldRepaint(_Edge old) => !identical(old.path, path) || old.color != color;
}

/// Marks a plate in the render tree, so [drawnText] can leave out text that
/// already has glass of its own.
class _GlassMark extends SingleChildRenderObjectWidget {
  const _GlassMark({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlassMark();
}

class _RenderGlassMark extends RenderProxyBox {}

/// A figure in the least width its count of digits takes ([minWidth], from
/// the face's widest digit), so what stands round it (a plate, a unit) steps
/// only when a digit is added, never between an 11 and a 48 (owner,
/// 2026-12-22). [drawnText] reads the whole room as drawn.
class FigureRoom extends SingleChildRenderObjectWidget {
  const FigureRoom({super.key, required this.minWidth, super.child});
  final double minWidth;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFigureRoom(BoxConstraints(minWidth: minWidth));

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderFigureRoom).additionalConstraints = BoxConstraints(
        minWidth: minWidth,
      );
}

class _RenderFigureRoom extends RenderConstrainedBox {
  _RenderFigureRoom(BoxConstraints c) : super(additionalConstraints: c);
}

/// Where a screen's ground and the glass over it meet: the ground publishes
/// its blurred copy here, made once per picture, and every [WallpaperGlass]
/// under the scope draws its piece of it. The ground covers the scope's box.
class GlassScope extends StatefulWidget {
  const GlassScope({super.key, required this.child}) : relay = false;
  final Widget child;

  /// Above the screens, for core's status strip, which is drawn outside
  /// them: holds the copy of whichever screen's ground published last, and
  /// is no scope to the grounds and glass under it ([StripGlass] reads it).
  const GlassScope.relay({super.key, required this.child}) : relay = true;

  final bool relay;

  static _GlassScopeState? _of(BuildContext context) => context
      .getInheritedWidgetOfExactType<_GlassScopeMarker>()
      ?.state;

  /// Where the ground publishes its blurred copy once it is ready, and null
  /// when it goes; null outside a scope. Held by the ground, so it can still
  /// take its copy back while being disposed.
  static GlassSink? sinkOf(BuildContext context) => _of(context);

  /// Blur of the copy, made at a quarter of the canvas: drawn back at full
  /// size it is the glass's blur (`PackCore.glassBlur`).
  static const copyScale = 0.25;
  static double get copyBlur => PackCore.glassBlur * copyScale;

  @override
  State<GlassScope> createState() => _GlassScopeState();
}

/// A [GlassScope] as its ground sees it.
abstract interface class GlassSink {
  /// [image] from [owner]; null takes back [owner]'s copy and nobody else's.
  void publish(ui.Image? image, Object owner);

  /// The scope's box, which the ground covers: where its plates measure the
  /// text they back.
  RenderBox? get box;
}

class _GlassScopeState extends State<GlassScope> implements GlassSink {
  final blurred = ValueNotifier<ui.Image?>(null);
  Object? _owner;
  _GlassScopeState? _relay;
  ui.Image? _published;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.relay) return;
    // Kept: a ground takes its copy back while this scope is unmounting.
    // A dependency, so a screen moved under a new relay (the dash's
    // boundary has a global key) hands its copy on.
    final relay = context.dependOnInheritedWidgetOfExactType<_GlassRelayMarker>()?.state;
    if (relay == _relay) return;
    _relay = relay;
    if ((_published, _owner) case (final image?, final owner?)) relay?.publish(image, owner);
  }

  @override
  void publish(ui.Image? image, Object owner) {
    _relay?.publish(image, owner);
    if (image == null && _owner != owner) return;
    _published = image;
    _owner = image == null ? null : owner;
    // A ground taken away mid-frame (being unmounted) says so after it.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && _owner == (image == null ? null : owner)) {
          blurred.value = image;
        }
      });
      return;
    }
    blurred.value = image;
  }

  @override
  RenderBox? get box => mounted ? context.findRenderObject() as RenderBox? : null;

  @override
  void dispose() {
    blurred.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.relay
      ? _GlassRelayMarker(state: this, child: widget.child)
      : _GlassScopeMarker(state: this, child: widget.child);
}

class _GlassScopeMarker extends InheritedWidget {
  const _GlassScopeMarker({required this.state, required super.child});
  final _GlassScopeState state;

  @override
  bool updateShouldNotify(_GlassScopeMarker old) => old.state != state;
}

class _GlassRelayMarker extends InheritedWidget {
  const _GlassRelayMarker({required this.state, required super.child});
  final _GlassScopeState state;

  @override
  bool updateShouldNotify(_GlassRelayMarker old) => old.state != state;
}

/// Core's status strip over a picture ground: the relay's piece of the
/// screen's blurred copy under an even [tint], the glass the readings sit on
/// without its gradient and edge, which would mark a band across the screen.
/// The tint is as strong as the picture under [band] needs for every one of
/// [text] to keep the text floor, and of [marks] the gauge floor, over
/// [fitTint] ([stripGlassOpacity]); solid until the copy has been read.
class StripGlass extends StatefulWidget {
  const StripGlass({
    super.key,
    required this.tint,
    required this.fitTint,
    required this.text,
    this.marks = const [],
    required this.band,
    required this.child,
  });

  /// The ink as drawn, and the ink of the palette it is easing to: the
  /// glass is fitted once per palette, not on each step of a fade.
  final Color tint, fitTint;
  final List<Color> text, marks;

  /// Where the strip lies on the canvas.
  final Rect band;
  final Widget child;

  @override
  State<StripGlass> createState() => _StripGlassState();
}

class _StripGlassState extends State<StripGlass> {
  _GlassScopeState? _relay;
  ui.Image? _image;
  (ui.Image, Uint8List)? _pixels;
  (Object, Color, Rect, List<Color>, List<Color>, double)? _fitted;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final relay = context.dependOnInheritedWidgetOfExactType<_GlassRelayMarker>()?.state;
    if (relay == _relay) return;
    _relay?.blurred.removeListener(_changed);
    _relay = relay?..blurred.addListener(_changed);
    _take();
  }

  @override
  void dispose() {
    _relay?.blurred.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(_take);

  void _take() {
    final image = _relay?.blurred.value;
    if (identical(image, _image)) return;
    _image = image;
    if (image == null) return;
    // Read once per copy: what the strip needs is judged on its pixels.
    image.toByteData().then((data) {
      if (data == null || !mounted || !identical(_image, image)) return;
      setState(() => _pixels = (image, data.buffer.asUint8List()));
    }, onError: (_) {});
  }

  double _opacity(ui.Image image, Uint8List rgba) {
    final w = widget;
    final f = _fitted;
    if (f != null &&
        identical(f.$1, rgba) &&
        f.$2 == w.fitTint &&
        f.$3 == w.band &&
        listEquals(f.$4, w.text) &&
        listEquals(f.$5, w.marks)) {
      return f.$6;
    }
    final o = stripGlassOpacity(rgba, image.width, image.height, w.band, w.fitTint, w.text, marks: w.marks);
    _fitted = (rgba, w.fitTint, w.band, w.text, w.marks, o);
    return o;
  }

  @override
  Widget build(BuildContext context) {
    final relay = _relay;
    if (relay == null) return ColoredBox(color: widget.tint, child: widget.child);
    final image = _image;
    final pixels = _pixels;
    final read = image != null && pixels != null && identical(pixels.$1, image);
    final opacity = read ? _opacity(image, pixels.$2) : 1.0;
    // One shape with or without the copy, so the strip keeps its state.
    return _GlassMark(
      child: _GlassPiece(
        image: opacity < 1 ? image : null,
        scope: relay,
        child: ColoredBox(color: widget.tint.withValues(alpha: opacity), child: widget.child),
      ),
    );
  }
}

/// The least glass, in steps of 0.05 from [floor] to a solid [tint], over
/// which every colour of [text] keeps [PackCore.textContrast], and of [marks]
/// [PackCore.gaugeContrast], on every pixel of [band] (canvas coordinates) in
/// [rgba], the blurred copy of the ground ([width] by [height], covering the
/// 1280x768 canvas). The text sits on that copy as drawn, so these pixels
/// are what it is read against.
double stripGlassOpacity(
  Uint8List rgba,
  int width,
  int height,
  Rect band,
  Color tint,
  List<Color> text, {
  List<Color> marks = const [],
  double floor = 0.5,
}) {
  final x0 = (band.left / 1280 * width).floor().clamp(0, width);
  final x1 = (band.right / 1280 * width).ceil().clamp(0, width);
  final y0 = (band.top / 768 * height).floor().clamp(0, height);
  final y1 = (band.bottom / 768 * height).ceil().clamp(0, height);
  final floors = [
    for (final c in text) (c.computeLuminance(), PackCore.textContrast),
    for (final c in marks) (c.computeLuminance(), PackCore.gaugeContrast),
  ];
  // The glass is composited in 8 bits: one channel's linear value by level.
  final lin = List<double>.generate(256, (v) {
    final s = v / 255;
    return s <= 0.04045 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  });
  bool passes(double o) {
    final tr = tint.r * 255 * o, tg = tint.g * 255 * o, tb = tint.b * 255 * o, k = 1 - o;
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        final i = (y * width + x) * 4;
        final l = 0.2126 * lin[(tr + rgba[i] * k).round()] +
            0.7152 * lin[(tg + rgba[i + 1] * k).round()] +
            0.0722 * lin[(tb + rgba[i + 2] * k).round()];
        for (final (t, min) in floors) {
          if ((math.max(l, t) + 0.05) / (math.min(l, t) + 0.05) < min) return false;
        }
      }
    }
    return true;
  }

  for (var step = (floor * 20).round(); step < 20; step++) {
    if (passes(step / 20)) return step / 20;
  }
  return 1;
}

class _GlassPiece extends SingleChildRenderObjectWidget {
  const _GlassPiece({required this.image, required this.scope, super.child});
  final ui.Image? image;
  final GlassSink scope;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGlassPiece(image, scope);

  @override
  void updateRenderObject(BuildContext context, _RenderGlassPiece r) => r
    ..image = image
    ..scope = scope;
}

class _RenderGlassPiece extends RenderProxyBox {
  _RenderGlassPiece(this._image, this.scope);

  ui.Image? _image;
  GlassSink scope;

  set image(ui.Image? v) {
    if (identical(v, _image)) return;
    _image = v;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final root = scope.box;
    final image = _image;
    if (image != null && root != null && root.attached && size != Size.zero) {
      final toRoot = getTransformTo(root);
      final inRoot = MatrixUtils.transformRect(toRoot, Offset.zero & size);
      final sx = image.width / root.size.width;
      final sy = image.height / root.size.height;
      final from = Rect.fromLTRB(
        inRoot.left * sx,
        inRoot.top * sy,
        inRoot.right * sx,
        inRoot.bottom * sy,
      );
      context.canvas.drawImageRect(
        image,
        from,
        offset & size,
        Paint()..filterQuality = FilterQuality.low,
      );
    }
    super.paint(context, offset);
  }
}

/// Where text is drawn under [root], in [ref]'s coordinates: the glyphs'
/// own boxes, not the boxes laid out for them, so a short reading in a slot
/// sized for the longest gives a short rect. [within] keeps only text that
/// lies in it; a figure in a [FigureRoom] gives the room's width; with [skipGlass], text on a [WallpaperGlass] of its own is
/// left out (it needs no second plate). Text faded out is left out.
List<Rect> drawnText(
  RenderObject root,
  RenderBox ref, {
  Rect? within,
  bool skipGlass = false,
  Color? inColor,
}) {
  final out = <Rect>[];
  void visit(RenderObject o) {
    if (skipGlass && o is _RenderGlassMark) return;
    // Faded out, it is not read: no plate waits under it.
    if (o is RenderOpacity && o.opacity == 0) return;
    if (o is RenderAnimatedOpacity && o.opacity.value == 0) return;
    if (o is _RenderFigureRoom && o.attached && o.hasSize) {
      final from = out.length;
      o.visitChildren(visit);
      final room = MatrixUtils.transformRect(
        o.getTransformTo(ref),
        Offset.zero & o.size,
      );
      for (var i = from; i < out.length; i++) {
        final t = out[i];
        out[i] = Rect.fromLTRB(
          math.min(t.left, room.left),
          t.top,
          math.max(t.right, room.right),
          t.bottom,
        );
      }
      return;
    }
    if (o is RenderParagraph && o.attached && o.hasSize) {
      final text = o.text.toPlainText();
      if (text.trim().isNotEmpty && (inColor == null || _inks(o.text, inColor))) {
        final boxes = o.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: text.length),
        );
        if (boxes.isNotEmpty) {
          var r = boxes.first.toRect();
          for (final b in boxes.skip(1)) {
            r = r.expandToInclude(b.toRect());
          }
          // One line: text on more lines keeps its boxes.
          if (boxes.every((b) => (b.top - boxes.first.top).abs() < 1)) {
            r = _inked(r);
          }
          final at = MatrixUtils.transformRect(o.getTransformTo(ref), r);
          if (within == null || within.overlaps(at)) out.add(at);
        }
      }
      return;
    }
    o.visitChildren(visit);
  }

  visit(root);
  return out;
}

/// Whether any of [span]'s text is drawn in [color].
bool _inks(InlineSpan span, Color color) {
  var found = false;
  span.visitChildren((s) {
    if (s.style?.color == color && s is TextSpan && (s.text ?? '').trim().isNotEmpty) {
      found = true;
    }
    return !found;
  });
  return found || (span.style?.color == color && span is TextSpan && (span.text ?? '').trim().isNotEmpty);
}

/// [r], one line's box, narrowed towards where its letters are inked. The
/// box keeps the face's whole ascent and descent, a quarter of a large
/// figure's size above it and a fifth below, so a plate around it stood
/// tall and empty over the speed and thin at its sides. What is trimmed
/// stays under the faces' own capitals and descenders.
Rect _inked(Rect r) => Rect.fromLTRB(
  r.left,
  r.top + 0.16 * r.height,
  r.right,
  r.bottom - 0.08 * r.height,
);

/// [r] grown out to a 4 px grid: a plate never chases a reading by a pixel,
/// so text that shimmers or settles does not rebuild the glass every time.
Rect snapPlate(Rect r) => Rect.fromLTRB(
  (r.left / 4).floorToDouble() * 4,
  (r.top / 4).floorToDouble() * 4,
  (r.right / 4).ceilToDouble() * 4,
  (r.bottom / 4).ceilToDouble() * 4,
);

/// One rect around [rects], or null.
Rect? unionOf(Iterable<Rect> rects) {
  Rect? u;
  for (final r in rects) {
    u = u == null ? r : u.expandToInclude(r);
  }
  return u;
}

/// [child] on a [WallpaperGlass] plate around the text it draws, with
/// [pad] to spare, not around the whole slot it was given; a child that
/// draws no text (a gauge, a glyph) keeps the plate over its whole slot,
/// [outset] beyond it. Measured after frames, at most every 250 ms, and
/// once more after the last frame of a burst (a reading that changed and
/// then held still keeps no plate sized for what it read before).
class FittedGlass extends StatefulWidget {
  const FittedGlass({
    super.key,
    required this.tint,
    required this.strength,
    required this.child,
    this.plateKey,
    this.radius = 16,
    this.pad = 10,
    this.outset = 8,
  });
  final Color tint;
  final double strength, radius, pad, outset;
  final Key? plateKey;
  final Widget child;

  @override
  State<FittedGlass> createState() => _FittedGlassState();
}

class _FittedGlassState extends State<FittedGlass> {
  Rect? _plate;
  late final _fit = PlateFit(() => mounted, _measure);

  @override
  void dispose() {
    _fit.dispose();
    super.dispose();
  }

  void _measure() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final slot = (Offset.zero & box.size).inflate(widget.outset);
    final text = unionOf(drawnText(box, box));
    final next = text == null
        ? slot
        : snapPlate(text.inflate(widget.pad).intersect(slot.inflate(widget.pad)));
    if (next != _plate) setState(() => _plate = next);
  }

  @override
  Widget build(BuildContext context) {
    _fit.queue();
    final o = widget.outset;
    final plate = IgnorePointer(
      child: WallpaperGlass(
        key: widget.plateKey,
        tint: widget.tint,
        strength: widget.strength,
        radius: widget.radius,
        child: const SizedBox.expand(),
      ),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (_plate case final p?)
          Positioned.fromRect(rect: p, child: plate)
        else
          Positioned(left: -o, top: -o, right: -o, bottom: -o, child: plate),
        widget.child,
      ],
    );
  }
}

/// When to fit plates to the text they back: after a frame (a still dash
/// draws none, and nothing changes width without one), at most every
/// [every]. A frame inside that wait leaves a timer for its end, so the
/// last change of a burst is fitted even when no frame follows it.
class PlateFit {
  PlateFit(this._alive, this._fit, {this.every = const Duration(milliseconds: 250)});
  final bool Function() _alive;
  final void Function() _fit;
  final Duration every;
  bool _queued = false;
  Timer? _late;
  final _since = Stopwatch();

  void queue() {
    if (_queued || _late != null || !_alive()) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!_alive()) return;
      final wait = every - _since.elapsed;
      if (_since.isRunning && wait > Duration.zero) {
        _late = Timer(wait, () {
          _late = null;
          if (_alive()) _run();
        });
        return;
      }
      _run();
    });
  }

  void _run() {
    _since
      ..reset()
      ..start();
    _fit();
    queue();
  }

  void dispose() {
    _late?.cancel();
    _late = null;
  }
}

/// A scrim's id for a face whose regions no check measured (Classic's
/// charging screen): every group of text in its rect gets a plate.
const autoScrim = 'auto';

/// One radius for every pill, so they read as one design detail.
const pillRadius = 10.0;

/// Over a picture (owner, 2026-12-13), what core draws reads first by a
/// halo: the palette's ink, tight to the glyph, strongest at its edge, so
/// the photo stays whole. Where a halo does not hold on a picture, the item
/// gets its own pill. [PackCore.haloOpacity] is what the check holds it to.
/// The halo under a mark [width] wide (an arc, a tick, a ring): a stroke
/// [markHaloSpread] wider each side, softened at its edge.
Paint markHalo(Color ink, double width) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeWidth = width + 2 * markHaloSpread
  ..color = ink
  ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5);
const markHaloSpread = 4.0;

List<Shadow> haloShadows(Color ink) => [
  // Stacked tight shadows stand in for a dilation of the glyph: one soft
  // shadow reached only a third of the way to the ink at its edge.
  for (final o in const [Offset(1, 0), Offset(-1, 0), Offset(0, 1), Offset(0, -1)])
    Shadow(color: ink, offset: o, blurRadius: 1),
  Shadow(color: ink, blurRadius: 2.5),
];

/// A solid pill in [color], the palette's ink, [pad] past [child]'s box
/// and outside its layout: what backs an item in the fault red where the
/// picture leaves no glass that holds it ([PackCore.solid]). Off when
/// [on] is false, so the item keeps its place either way.
class SolidPill extends StatelessWidget {
  const SolidPill({
    super.key,
    required this.on,
    required this.color,
    required this.child,
    this.pad = 6,
    this.radius = pillRadius,
  });

  final bool on;
  final Color color;
  final Widget child;
  final double pad, radius;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: on ? _SolidPillPainter(color, pad, radius) : null,
    child: child,
  );
}

class _SolidPillPainter extends CustomPainter {
  const _SolidPillPainter(this.color, this.pad, this.radius);
  final Color color;
  final double pad, radius;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    RRect.fromRectAndRadius(
      (Offset.zero & size).inflate(pad),
      Radius.circular(radius),
    ),
    Paint()..color = color.withValues(alpha: 1),
  );

  @override
  bool shouldRepaint(_SolidPillPainter old) =>
      old.color != color || old.pad != pad || old.radius != radius;
}

/// One plate per group of [texts]: those within [pad] * 4 of each other
/// share one (a column of figures and their captions is one card, not a
/// stack of plates a few pixels apart), each grown by [pad] and snapped
/// ([snapPlate]).
List<Rect> groupPlates(Iterable<Rect> texts, {required double pad}) {
  final groups = <Rect>[];
  for (final t in texts) {
    if (t.isEmpty) continue;
    var g = t.inflate(pad);
    var merged = true;
    while (merged) {
      merged = false;
      for (var i = 0; i < groups.length; i++) {
        if (groups[i].overlaps(g.inflate(pad * 2))) {
          g = g.expandToInclude(groups.removeAt(i));
          merged = true;
          break;
        }
      }
    }
    groups.add(g);
  }
  groups.sort((a, b) => a.top != b.top ? a.top.compareTo(b.top) : a.left.compareTo(b.left));
  return [for (final g in groups) snapPlate(g)];
}
