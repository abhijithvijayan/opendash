import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/bundled_themes.dart' show bundledPictureProvider;
import '../state/ground.dart';
import '../state/pack_registry.dart' show PackRegistry;
import '../state/rider_state.dart' show riderEpochProvider;
import '../state/theme_choice.dart';
import '../themes/engine/theme_api.dart';
import '../themes/pack/pack_theme.dart';

/// The grounds the rider chose under [id], read again only when they can
/// have changed.
final _cardGroundsProvider = Provider.family<Map<String, Object?>, String>((
  ref,
  id,
) {
  ref.watch(groundsRevisionProvider);
  ref.watch(riderEpochProvider);
  return ThemeChoice.groundsFor(id);
});

/// A theme's card as the dash would wear it in [palette]: the gallery's
/// picture of it where there is one ([galleryPicture]), else its ground (the
/// picture the rider chose in a picture set, the rider's own) with the
/// pack's pictures and a sketch of its layout over it, plates as glass.
///
/// Pictures are decoded at card size, off the frame, and kept in the image
/// cache; never at full size.
class ThemeCardPicture extends ConsumerStatefulWidget {
  const ThemeCardPicture(
    this.theme,
    this.palette, {
    super.key,
    required this.width,
    this.galleryPicture = true,
  });

  final DashSkin theme;
  final DashTheme palette;

  /// The card's width on the canvas, for the size pictures are decoded at.
  final double width;
  final bool galleryPicture;

  /// About twice the card's width on the head unit's own pixels (a design
  /// pixel is ~0.68 of one there, at 1.47 per point), in steps so cards of
  /// one size share a decode.
  static int decodeWidth(double width) => (width * 1.5 / 64).ceil() * 64;

  /// What the card draws in: a picture set shows the palette its chosen
  /// picture brings, on [shown]'s side.
  static DashTheme paletteFor(
    DashSkin theme,
    DashTheme shown,
    Map<String, Object?> grounds,
  ) {
    if (theme is! PackTheme || !theme.pictureSet) return shown;
    final choice = grounds['choice'];
    if (choice is! String) return shown;
    if (theme.grounds[choice]?.containsKey(shown.name) ?? false) return shown;
    final pair = theme.backgroundPalettes[choice];
    // A picture with one side wears it day and night.
    final id = shown.isLight ? pair?.light ?? pair?.dark : pair?.dark ?? pair?.light;
    return (id == null ? null : theme.palette(id)?.palette) ?? shown;
  }

  static BackgroundSpec groundOf(
    DashSkin theme,
    DashTheme p,
    Map<String, Object?> grounds,
  ) => groundFor(theme, p, grounds);

  /// Each picture the card draws, by name: `ground`, or a pack's asset.
  static Map<String, ImageProvider> picturesOf(
    DashSkin theme,
    BackgroundSpec ground,
    double width,
  ) {
    final w = decodeWidth(width);
    ImageProvider source(String? path, Uint8List? bytes) =>
        bytes != null ? MemoryImage(bytes) : FileImage(File(path!));
    return {
      if (ground case ImageBackground(:final path, :final bytes))
        'ground': ResizeImage(source(path, bytes), width: w),
      if (theme is PackTheme)
        for (final MapEntry(key: asset, value: size)
            in theme.cardPictures.entries)
          if (theme.pictures[asset] != null ||
              theme.pictureBytes[asset] != null)
            asset: ResizeImage(
              source(theme.pictures[asset], theme.pictureBytes[asset]),
              width: math.max(16, (size.width / 1280 * w).round()),
            ),
    };
  }

  /// Starts decoding the cards of [themes] before their page is opened.
  static void precache(
    BuildContext context,
    Iterable<(DashSkin, DashTheme)> themes,
    double width,
  ) {
    for (final (theme, shown) in themes) {
      final grounds = ThemeChoice.groundsFor(theme.id);
      final p = paletteFor(theme, shown, grounds);
      for (final provider in picturesOf(
        theme,
        groundOf(theme, p, grounds),
        width,
      ).values) {
        precacheImage(provider, context, onError: (_, _) {});
      }
    }
  }

  @override
  ConsumerState<ThemeCardPicture> createState() => _ThemeCardPictureState();
}

class _ThemeCardPictureState extends ConsumerState<ThemeCardPicture> {
  final _streams = <String, (ImageProvider, ImageStream, ImageStreamListener)>{};
  final _images = <String, ImageInfo>{};

  void _follow(Map<String, ImageProvider> wanted) {
    for (final name in [..._streams.keys]) {
      final (provider, stream, listener) = _streams[name]!;
      if (wanted[name] == provider) continue;
      stream.removeListener(listener);
      _streams.remove(name);
      _images.remove(name)?.dispose();
    }
    for (final MapEntry(key: name, value: provider) in wanted.entries) {
      if (_streams.containsKey(name)) continue;
      final stream = provider.resolve(
        createLocalImageConfiguration(context),
      );
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, sync) {
          if (_streams[name]?.$3 != listener) return info.dispose();
          _images.remove(name)?.dispose();
          _images[name] = info;
          // Already in the cache, it comes while this card is built.
          if (!sync && mounted) setState(() {});
        },
        onError: (_, _) {},
      );
      _streams[name] = (provider, stream, listener);
      stream.addListener(listener);
    }
  }

  @override
  void dispose() {
    for (final (_, stream, listener) in _streams.values) {
      stream.removeListener(listener);
    }
    for (final i in _images.values) {
      i.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final picture = widget.galleryPicture &&
            PackRegistry.isGalleryThemeId(theme.id)
        ? ref.watch(bundledPictureProvider(theme.id))
        : null;
    final grounds = ref.watch(_cardGroundsProvider(theme.id));
    final p = ThemeCardPicture.paletteFor(theme, widget.palette, grounds);
    final ground = ThemeCardPicture.groundOf(theme, p, grounds);
    _follow(
      picture != null
          ? const {}
          : ThemeCardPicture.picturesOf(theme, ground, widget.width),
    );
    final overPicture = ground is ImageBackground;
    final images = {
      for (final MapEntry(:key, :value) in _images.entries)
        if (key != 'ground') key: value.image,
    };
    final sketch = theme is PackTheme
        ? theme.cardSketch(p, images: images, overPicture: overPicture)
        : theme.preview(p);
    final painted = RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: ThemeCardPainter(
          ground,
          _images['ground']?.image,
          sketch ?? _DialSketch(p),
        ),
      ),
    );
    if (picture == null) return painted;
    return Image(
      image: ResizeImage(
        MemoryImage(picture),
        width: ThemeCardPicture.decodeWidth(widget.width),
      ),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => painted,
    );
  }
}

@visibleForTesting
class ThemeCardPainter extends CustomPainter {
  ThemeCardPainter(this.ground, this.picture, this.sketch);
  final BackgroundSpec ground;
  final ui.Image? picture;
  final CustomPainter sketch;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    switch (ground) {
      case SolidBackground(:final color):
        canvas.drawRect(all, Paint()..color = color);
      case GradientBackground(:final colors, :final stops, :final begin, :final end):
        canvas.drawRect(
          all,
          Paint()
            ..shader = LinearGradient(
              colors: colors,
              stops: stops,
              begin: begin,
              end: end,
            ).createShader(all),
        );
      case ImageBackground(:final ink, :final scrims):
        canvas.drawRect(all, Paint()..color = ink);
        if (picture case final image?) {
          paintImage(
            canvas: canvas,
            rect: all,
            image: image,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.low,
          );
        }
        // The glass the check found each reading needs, at its strength.
        canvas.save();
        canvas.scale(size.width / 1280);
        for (final s in scrims) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(s.rect, const Radius.circular(24)),
            Paint()..color = ink.withValues(alpha: s.opacity.clamp(0.0, 1.0)),
          );
        }
        canvas.restore();
    }
    sketch.paint(canvas, size);
  }

  @override
  bool shouldRepaint(ThemeCardPainter old) =>
      old.ground != ground ||
      old.picture != picture ||
      old.sketch.runtimeType != sketch.runtimeType ||
      sketch.shouldRepaint(old.sketch);
}

/// Core's generic dial, for a theme that draws no card of its own.
class _DialSketch extends CustomPainter {
  _DialSketch(this.t);
  final DashTheme t;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height * 0.62);
    final rect = Rect.fromCircle(center: c, radius: size.height * 0.42);
    canvas.drawArc(
      rect,
      math.pi * 0.83,
      math.pi * 1.34,
      false,
      Paint()
        ..color = t.slate
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawArc(
      rect,
      math.pi * 0.83,
      math.pi * 0.8,
      false,
      Paint()
        ..color = t.bone
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );
    final dots = [t.eco, t.normal, t.sport, t.hyper];
    for (var i = 0; i < dots.length; i++) {
      canvas.drawCircle(
        Offset(size.width * 0.5 + (i - 1.5) * 18, size.height * 0.84),
        4,
        Paint()..color = dots[i],
      );
    }
  }

  @override
  bool shouldRepaint(_DialSketch old) => old.t != t;
}
