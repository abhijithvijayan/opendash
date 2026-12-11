import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../engine/theme_api.dart';
import 'wild_parts.dart';
import 'wild_progress.dart';

class WildMusic extends StatelessWidget {
  const WildMusic(this.kit, {super.key});

  final ClusterKit kit;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: double.infinity, child: kit.media(_buildPage));

  Widget _buildPage(BuildContext context, MediaView media) {
    final palette = kit.palette;
    if (!media.connected) {
      return Column(
        key: const ValueKey('wild-music-unpaired'),
        mainAxisSize: MainAxisSize.min,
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
      mainAxisSize: MainAxisSize.min,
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
        WildProgress(
          key: const ValueKey('wild-music-progress'),
          fraction: media.hasProgress ? media.progress : null,
          fill: palette.bone,
          track: palette.slate,
          label: 'Playback progress',
          value: media.hasProgress
              ? '${(media.progress * 100).round()}%'
              : 'Unavailable',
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
