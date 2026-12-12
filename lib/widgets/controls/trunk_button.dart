import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/mock_provider.dart';
import '../../state/riding_lockout.dart';
import '../../state/theme_state.dart';
import '../../theme/dash_theme.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../status_bar/status_icons.dart';
import '../../services/analytics_logger.dart';
import '../../theme_pack/core_data.dart' show PackCore;
import '../../themes/engine/wallpaper_glass.dart';

/// The S1 Pro has no boot release lever, so the dashboard carries one: a
/// pill in the lower left the rider can reach the moment they stop. Gone
/// while moving; the control panel keeps its own copy.
class DashboardTrunkButton extends ConsumerWidget {
  const DashboardTrunkButton({super.key, this.wallpaper = false, this.glass = 0});
  final bool wallpaper;

  /// What the picture under the key needs, when it needs more than the
  /// key's own.
  final double glass;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final riding = ref.watch(ridingLockoutProvider);
    final open = ref.watch(
      vehicleProvider.select((v) => v.trunkOpen && v.trunkStateKnown),
    );
    return AnimatedSwitcher(
      duration: DashMotion.normal,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(-0.2, 0),
            end: Offset.zero,
          ).animate(anim),
          child: child,
        ),
      ),
      child: riding
          ? const SizedBox.shrink(key: ValueKey('dash-trunk-off'))
          : TrunkButton(
              key: const ValueKey('dash-trunk'),
              open: open,
              wallpaper: wallpaper,
              glass: glass,
              onTap: () {
                uiTap('ctl-trunk', {'open': open});
                ref.read(vehicleProvider.notifier).toggleTrunk();
              },
            ),
    );
  }
}

class TrunkButton extends ConsumerStatefulWidget {
  const TrunkButton({
    super.key,
    required this.open,
    required this.onTap,
    this.wallpaper = false,
    this.glass = 0,
  });
  final bool open;
  final bool wallpaper;
  final double glass;
  final VoidCallback onTap;

  /// Classic's shortcut key is the same size, so the two read as a pair.
  static const width = 108.0;
  static const height = 96.0;

  @override
  ConsumerState<TrunkButton> createState() => _TrunkButtonState();
}

class _TrunkButtonState extends ConsumerState<TrunkButton> {
  bool _down = false;

  void _set(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(uiThemeProvider);
    final accent = widget.open ? theme.warning : theme.bone;
    final fill = widget.open
        ? theme.warning.withValues(alpha: _down ? 0.28 : 0.16)
        : theme.slate.withValues(alpha: _down ? 0.95 : 0.6);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      onTap: () {
        HapticFeedback.lightImpact();
        widget.onTap();
      },
      child: AnimatedScale(
        scale: _down ? 0.96 : 1,
        duration: DashMotion.fast,
        child: widget.wallpaper
            ? WallpaperGlass(
                tint: theme.ink,
                strength: math.max(PackCore.trunkKeyGlassStrength, widget.glass),
                radius: DashRadius.button,
                child: _face(theme, accent, fill),
              )
            : _face(theme, accent, fill),
      ),
    );
  }

  Widget _face(DashTheme theme, Color accent, Color fill) => AnimatedContainer(
    duration: DashMotion.fast,
    width: TrunkButton.width,
    height: TrunkButton.height,
    decoration: BoxDecoration(
      color: widget.wallpaper ? Colors.transparent : fill,
      borderRadius: BorderRadius.circular(DashRadius.button),
      border: Border.all(
        color: widget.open
            ? theme.warning
            : theme.slate.withValues(alpha: widget.wallpaper ? 0.45 : 1),
        width: 1.5,
      ),
      boxShadow: widget.open
          ? [
              BoxShadow(
                color: theme.warning.withValues(alpha: 0.35),
                blurRadius: 14,
              ),
            ]
          : null,
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // The shortcut key's 32 px mark and gap, so the two labels
        // share a line.
        SizedBox(
          height: 32,
          child: Center(
            child: Transform.scale(
              scale: 1.35,
              child: TrunkOpenIcon(color: accent),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          widget.open ? 'Open' : 'Trunk',
          maxLines: 1,
          style: DashText.value(DashType.ridingLabel, color: accent),
        ),
      ],
    ),
  );
}
