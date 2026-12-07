import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../engine/theme_api.dart';
import 'wild_parts.dart';

class WildMusic extends StatelessWidget {
  const WildMusic(this.kit, {super.key});

  static const _topInset = 12.0;
  static const height = 232.0 + _topInset;
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: _topInset),
    child: kit.media(_buildPage),
  );

  Widget _buildPage(BuildContext context, MediaView media) {
    final palette = kit.palette;
    if (!media.connected) {
      return Column(
        key: const ValueKey('wild-music-unpaired'),
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _MusicTile(
            color: palette.inkLift,
            size: 56,
            child: Icon(Icons.bluetooth_rounded, size: 30, color: palette.ash),
          ),
          const SizedBox(height: 12),
          Text(
            'Pair your phone\nto play music',
            textAlign: TextAlign.center,
            style: wildText(20, palette.ash),
          ),
        ],
      );
    }

    return Column(
      key: const ValueKey('wild-music-player'),
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _MusicTile(
          color: palette.inkLift,
          size: 64,
          child: kit.mediaArtwork(
            fallback: Icon(
              Icons.music_note_rounded,
              size: 32,
              color: palette.brand ?? palette.bone,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          media.hasTrack ? media.title : 'No track playing',
          key: const ValueKey('wild-track'),
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: wildText(24, palette.bone),
        ),
        Text(
          media.hasTrack ? media.subtitle : 'Start music on your phone',
          key: const ValueKey('wild-artist'),
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: wildText(18, palette.ash),
        ),
        const SizedBox(height: 6),
        SizedBox(
          width: 224,
          height: 20,
          child: Semantics(
            label: 'Playback progress',
            value: media.hasProgress
                ? '${(media.progress * 100).round()}%'
                : 'Unavailable',
            child: CustomPaint(
              key: const ValueKey('wild-music-progress'),
              painter: _PlaybackTrack(
                fraction: media.hasProgress ? media.progress : null,
                fill: palette.bone,
                track: palette.slate,
              ),
            ),
          ),
        ),
        kit.mediaTransport(
          style: ControlStyle(
            fill: const Color(0x00000000),
            foreground: palette.bone,
            glyphSize: 23,
          ),
          primary: ControlStyle(
            fill: palette.bone,
            foreground: palette.ink,
            radius: 26,
            faceInsets: const EdgeInsets.all(14),
            glyphSize: 28,
          ),
        ),
      ],
    );
  }
}

class _MusicTile extends StatelessWidget {
  const _MusicTile({
    required this.color,
    required this.size,
    required this.child,
  });

  final Color color;
  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ColoredBox(color: color, child: child),
    ),
  );
}

class _PlaybackTrack extends CustomPainter {
  const _PlaybackTrack({
    required this.fraction,
    required this.fill,
    required this.track,
  });

  final double? fraction;
  final Color fill;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;

    void segment(double from, double to, Color color) {
      if (to <= from) return;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(from, y - 4, to, y + 4),
          const Radius.circular(4),
        ),
        Paint()..color = color,
      );
    }

    final position = fraction;
    if (position == null) {
      segment(0, size.width, track);
      return;
    }

    final x = 2 + (size.width - 4) * position;
    segment(0, x - 6, fill);
    segment(x + 6, size.width, track);
    if (x + 6 < size.width - 8) {
      canvas.drawCircle(Offset(size.width - 5, y), 1.6, Paint()..color = fill);
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x, y), width: 3.5, height: 18),
        const Radius.circular(2),
      ),
      Paint()..color = fill,
    );
  }

  @override
  bool shouldRepaint(_PlaybackTrack old) =>
      fraction != old.fraction || fill != old.fill || track != old.track;
}
