import 'dart:ui' show ImageFilter, TileMode;

import 'package:material_ui/material_ui.dart';

import '../../theme_pack/core_data.dart';

/// A small frosted surface over a wallpaper where dashboard content needs
/// extra contrast. Its tint never becomes an opaque card, so the image still
/// reads through it.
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
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: PackCore.glassBlur,
          sigmaY: PackCore.glassBlur,
          tileMode: TileMode.clamp,
        ),
        child: DecoratedBox(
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
        ),
      ),
    );
  }
}
