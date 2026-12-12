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
      return ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: PackCore.glassBlur,
            sigmaY: PackCore.glassBlur,
            tileMode: TileMode.clamp,
          ),
          child: tinted,
        ),
      );
    }
    return ClipRRect(
      borderRadius: shape,
      child: ValueListenableBuilder<ui.Image?>(
        valueListenable: scope.blurred,
        builder: (context, image, child) => image == null
            ? child!
            : _GlassPiece(image: image, scope: scope, child: child),
        child: tinted,
      ),
    );
  }
}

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

  RenderBox? get box => context.findRenderObject() as RenderBox?;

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
