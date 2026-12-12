import 'dart:async';
import 'dart:ui' as ui show Image;
import 'dart:ui' show ImageFilter, TileMode;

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

/// Marks a plate in the render tree, so [drawnText] can leave out text that
/// already has glass of its own.
class _GlassMark extends SingleChildRenderObjectWidget {
  const _GlassMark({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlassMark();
}

class _RenderGlassMark extends RenderProxyBox {}

/// Where a screen's ground and the glass over it meet: the ground publishes
/// its blurred copy here, made once per picture, and every [WallpaperGlass]
/// under the scope draws its piece of it. The ground covers the scope's box.
class GlassScope extends StatefulWidget {
  const GlassScope({super.key, required this.child});
  final Widget child;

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

  @override
  void publish(ui.Image? image, Object owner) {
    if (image == null && _owner != owner) return;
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
  Widget build(BuildContext context) =>
      _GlassScopeMarker(state: this, child: widget.child);
}

class _GlassScopeMarker extends InheritedWidget {
  const _GlassScopeMarker({required this.state, required super.child});
  final _GlassScopeState state;

  @override
  bool updateShouldNotify(_GlassScopeMarker old) => old.state != state;
}

class _GlassPiece extends SingleChildRenderObjectWidget {
  const _GlassPiece({required this.image, required this.scope, super.child});
  final ui.Image image;
  final _GlassScopeState scope;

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

  ui.Image _image;
  _GlassScopeState scope;

  set image(ui.Image v) {
    if (identical(v, _image)) return;
    _image = v;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final root = scope.box;
    if (root != null && root.attached && size != Size.zero) {
      final toRoot = getTransformTo(root);
      final inRoot = MatrixUtils.transformRect(toRoot, Offset.zero & size);
      final sx = _image.width / root.size.width;
      final sy = _image.height / root.size.height;
      final from = Rect.fromLTRB(
        inRoot.left * sx,
        inRoot.top * sy,
        inRoot.right * sx,
        inRoot.bottom * sy,
      );
      context.canvas.drawImageRect(
        _image,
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
/// lies in it; with [skipGlass], text on a [WallpaperGlass] of its own is
/// left out (it needs no second plate).
List<Rect> drawnText(RenderObject root, RenderBox ref, {Rect? within, bool skipGlass = false}) {
  final out = <Rect>[];
  void visit(RenderObject o) {
    if (skipGlass && o is _RenderGlassMark) return;
    if (o is RenderParagraph && o.attached && o.hasSize) {
      final text = o.text.toPlainText();
      if (text.trim().isNotEmpty) {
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
