import '../media/now_playing_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/mock_provider.dart';
import '../../state/media_state.dart';
import '../../state/overlay_state.dart';
import '../../state/riding_lockout.dart';
import '../../state/screen_state.dart';
import '../../state/strip_edge.dart';
import '../../state/active_theme.dart';
import '../../state/theme_state.dart';
import '../../themes/engine/theme_api.dart' show PaletteRole, VolumeStyle, VolumeLook;
import '../status_bar/status_bar.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../theme/tokens.dart';

IconData volumeIconFor(int level) => switch (level) {
      0 => Icons.volume_off_rounded,
      <= 33 => Icons.volume_mute_rounded,
      <= 66 => Icons.volume_down_rounded,
      _ => Icons.volume_up_rounded,
    };

/// Bottom-right volume popup, right-aligned with the now playing bar.
class VolumeOverlay extends ConsumerWidget {
  const VolumeOverlay({super.key});

  static const popupWidth = 224.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(volumeOverlayProvider);
    final volume = ref.watch(vehicleProvider.select((v) => v.volume));
    final notifier = ref.read(volumeOverlayProvider.notifier);
    // Shown while riding for a level changed on the handlebar: look, not touch.
    final moving = ref.watch(ridingLockoutProvider);
    // On a full page (Settings, Bluetooth, Apps) there is no now-playing
    // bar for it to sit on, and in the corner it looked lost: there it is
    // centred at the bottom.
    final onPage = ref.watch(overlayTitleProvider) != null;
    // A theme's meter, on its dashboard (and on its own charging face when
    // it asks); pages and core's own charging screen keep the popup.
    final look = ref.watch(activeSkinProvider.select((t) => t.host.volume));
    final dashboard = ref.watch(screenStateProvider.select((s) =>
        s == ScreenState.parked || s == ScreenState.ready || s == ScreenState.riding || (look.onCharging && s == ScreenState.charging)));
    final meterAt = look.style == VolumeStyle.meter && dashboard && !onPage ? look.at : null;

    return Stack(
      children: [
        if (open && !moving)
          Positioned.fill(
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: notifier.dismiss),
          ),
        if (meterAt != null)
          Positioned(
            left: meterAt.dx,
            top: meterAt.dy,
            child: AnimatedOpacity(
              opacity: open ? 1 : 0,
              duration: DashMotion.fast,
              child: IgnorePointer(
                ignoring: !open || moving,
                child: VolumeMeter(volume: volume, fontFamily: look.fontFamily, accent: look.accent, onLevel: notifier.setLevel),
              ),
            ),
          )
        else
        // Over the now-playing bar's title, beside its transport controls:
        // the bar turns into the volume for a few seconds, where the finger
        // that opened it (the album tile) already is. A popup of its own
        // anywhere else crowded the bottom of the dashboard: it sat on the
        // trunk button, then on the dial's "0", then filled the gap in the
        // trip strip (seen in Chrome).
        Positioned(
          left: onPage ? (1280 - popupWidth) / 2 : 1280 - (DashSpace.gutter + NowPlayingBar.controlsWidth + 12) - popupWidth,
          // Above a status strip at the bottom edge, never over its keys.
          top: ref.watch(stripAtBottomProvider) ? 700 - StatusBar.height : 700,
          child: AnimatedOpacity(
            opacity: open ? 1 : 0,
            duration: DashMotion.fast,
            child: IgnorePointer(
              ignoring: !open || moving,
              child: Container(
                key: const ValueKey('volume-popup'),
                // Just the title's width, so the album tile stays visible
                // beside it; opaque, so the title does not show through.
                width: popupWidth,
                height: DashTouch.control,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: DashColors.inkLift,
                  borderRadius: BorderRadius.circular(DashRadius.card),
                  border: Border.all(color: DashColors.slate, width: 1.5),
                ),
                child: Row(
                  children: [
                    Icon(volumeIconFor(volume), size: 20, color: DashColors.ash),
                    SizedBox(
                      key: const ValueKey('volume-slider-target'),
                      width: 114,
                      height: DashTouch.control,
                      child: SliderTheme(
                        data: SliderThemeData(
                          activeTrackColor: DashColors.bone,
                          inactiveTrackColor: DashColors.slate,
                          thumbColor: DashColors.bone,
                          overlayColor: DashColors.bone.withValues(alpha: 0.13),
                          trackHeight: 3,
                          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 8),
                        ),
                        child: Slider(
                          value: volume.toDouble(),
                          max: 100,
                          onChanged: (x) => notifier.setLevel(x.round()),
                        ),
                      ),
                    ),
                    // "100%" on one line: at 40 px the % fell to a second
                    // one (owner, 2026-12-07).
                    SizedBox(
                      width: 56,
                      child: Text('$volume%',
                          key: const ValueKey('volume-popup-level'),
                          maxLines: 1,
                          softWrap: false,
                          style: DashText.value(20),
                          textAlign: TextAlign.right),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The volume as an upright meter: ten segments, the level above them, the
/// speaker below. A tap or a drag on the segments sets the level, the top
/// being 100. Ported from hrishiuttekar's Apex theme (MIT), in the
/// palette's colours: the lit segments take the theme's accent role, else
/// the live accent.
class VolumeMeter extends ConsumerWidget {
  const VolumeMeter({super.key, required this.volume, required this.onLevel, this.fontFamily, this.accent});
  final int volume;
  final ValueChanged<int> onLevel;
  final String? fontFamily;
  final PaletteRole? accent;

  static const segments = 10;
  static const trackHeight = 104.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    final live = ref.watch(accentProvider);
    final accent = this.accent?.of(p, live: live) ?? live;
    final lit = (volume / 100 * segments).ceil().clamp(0, segments);
    void setFrom(double dy) => onLevel(((1 - dy / trackHeight) * 100).round().clamp(0, 100));
    return Container(
      key: const ValueKey('volume-meter'),
      width: VolumeLook.meterSize.width,
      height: VolumeLook.meterSize.height,
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: p.inkLift,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: accent, width: 2),
      ),
      child: Column(
        children: [
          Text('$volume',
              key: const ValueKey('volume-meter-level'),
              style: TextStyle(fontFamily: fontFamily ?? DashText.family, fontSize: 32, height: 1.1, fontWeight: FontWeight.w600, color: p.bone)),
          const SizedBox(height: 4),
          GestureDetector(
            key: const ValueKey('volume-meter-track'),
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => setFrom(d.localPosition.dy),
            onVerticalDragUpdate: (d) => setFrom(d.localPosition.dy),
            child: SizedBox(
              width: VolumeLook.meterSize.width - 4,
              height: trackHeight,
              child: Column(
                children: [
                  for (var i = segments - 1; i >= 0; i--)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 2),
                        child: AnimatedContainer(
                          duration: DashMotion.fast,
                          decoration: BoxDecoration(color: i < lit ? accent : p.slate, borderRadius: BorderRadius.circular(2)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Icon(volumeIconFor(volume), size: 26, color: p.ash),
        ],
      ),
    );
  }
}
