import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../state/riding_lockout.dart';
import '../../state/scooter_capabilities.dart';
import '../../state/theme_state.dart';
import '../../state/toast_state.dart';
import '../../theme/typography.dart';
import '../../theme/tokens.dart';
import '../../services/analytics_logger.dart';
import '../status_bar/status_bar.dart';
import 'telltale_strip.dart';

/// Drive modes stacked like a gear indicator, HYPER at the top. On a scooter
/// it only shows the mode: no stock service has a command to choose one (the
/// handlebar MODE button does), so a tap says so. The mock's notifier can
/// select one while stopped. On the move the ladder is read-only and only the
/// current mode stays at full strength. A mode the VCU reports as unavailable
/// is dimmed further and says so when tapped.
class ModeLadder extends ConsumerWidget {
  const ModeLadder({
    super.key,
    this.rowHeight = maxRowHeight,
    this.wallpaper = false,
  });

  final double rowHeight;
  final bool wallpaper;

  /// HYPER is left out on a scooter without it ([ScooterCapabilities.hyper]),
  /// unless the scooter says it is in it.
  static List<DriveMode> rowsFor({required bool hyper, DriveMode? active}) => [
    if (hyper || active == DriveMode.hyper) DriveMode.hyper,
    DriveMode.sport,
    DriveMode.normal,
    DriveMode.eco,
  ];
  static const readOnlyOpacity = 0.4;
  static const unavailableOpacity = 0.2;
  static const maxRowHeight = DashTouch.min;

  /// The ladder ends just above the trunk button and starts under the
  /// tell-tale strip, which an alert or call banner pushes down by [shift].
  /// Rows give up height before they run into either: a fifth row and a
  /// banner together leave 54 px each.
  static const bottom = 480.0;
  static const clearTop = StatusBar.height + TelltaleStrip.height + 12;

  static double rowHeightFor(int count, double shift) =>
      math.min(maxRowHeight, (bottom - clearTop - shift) / count);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(vehicleProvider.select((v) => v.driveMode));
    final rows = rowsFor(
      hyper: ref.watch(scooterCapabilitiesProvider.select((c) => c.hyper)),
      active: active,
    );
    final modesAvailable = ref.watch(
      vehicleProvider.select((v) => v.modesAvailable),
    );
    // The rider's own mode (MoveOS 5), when it is switched on or in use.
    final (customLabel, customActive) = ref.watch(
      vehicleProvider.select(
        (v) => (
          v.customRide.enabled == true || v.customRideActive
              ? v.customRide.label
              : null,
          v.customRideActive,
        ),
      ),
    );
    // 5.0.x hides the custom mode with DIY_MODE off in the tech pack; the
    // mode the scooter is in still shows.
    final diy = ref.watch(scooterCapabilitiesProvider.select((c) => c.diyMode));
    // Each row in its own mode's colour, not the live accent: cruise turns
    // the dial green, and Normal lit in green would read as Eco.
    final theme = ref.watch(uiThemeProvider);
    final idle = theme.ash;
    final riding = ref.watch(ridingLockoutProvider);
    final height = rowHeight;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (customLabel != null && (diy || customActive))
          _row(
            ref,
            key: 'custom',
            label: customLabel.toUpperCase(),
            active: customActive,
            riding: riding,
            available: true,
            accent: theme.diy,
            idle: idle,
            height: height,
            wallpaper: wallpaper,
            // Like the stock modes on the scooter, it is chosen on the
            // handlebar; OpenDash never sends the custom mode.
            onTap: () {
              uiTap('mode-ladder', {'mode': 'custom', 'allowed': true});
              ref
                  .read(toastProvider.notifier)
                  .show('Mode is on the handlebar switch');
            },
          ),
        for (final mode in rows)
          _row(
            ref,
            key: mode.name,
            label: mode.label,
            active: mode == active && !customActive,
            riding: riding,
            // The mode the VCU is in is never drawn as unavailable.
            available: mode == active || mode.availableIn(modesAvailable),
            accent: theme.accentFor(mode),
            idle: idle,
            height: height,
            wallpaper: wallpaper,
            onTap: () {
              final vehicle = ref.read(vehicleProvider.notifier);
              uiTap('mode-ladder', {
                'mode': mode.name,
                'allowed': vehicle.selectsDriveMode,
              });
              if (!vehicle.selectsDriveMode) {
                ref
                    .read(toastProvider.notifier)
                    .show('Mode is on the handlebar switch');
                return;
              }
              vehicle.selectDriveMode(mode);
            },
          ),
      ],
    );
  }

  Widget _row(
    WidgetRef ref, {
    required String key,
    required String label,
    required bool active,
    required bool riding,
    required bool available,
    required Color accent,
    required Color idle,
    required double height,
    required bool wallpaper,
    required VoidCallback onTap,
  }) {
    final ink = ref.watch(uiThemeProvider).ink;
    void refused(String reason) =>
        uiTap('mode-ladder', {'mode': key, 'allowed': false, 'reason': reason});
    return Listener(
      // While riding the gesture is dropped, not ignored; the pointer
      // listener still records that the rider tried.
      onPointerDown: riding ? (_) => refused('riding') : null,
      child: GestureDetector(
        key: ValueKey('mode-row-$key'),
        behavior: HitTestBehavior.opaque,
        onTap: riding
            ? null
            : () {
                if (!available) {
                  refused('unavailable');
                  ref
                      .read(toastProvider.notifier)
                      .show(
                        '$label is not available right now',
                        type: ToastType.warning,
                      );
                  return;
                }
                onTap();
              },
        child: AnimatedOpacity(
          duration: DashMotion.normal,
          curve: Curves.easeOut,
          // On the move the rows are read-only and stand back, but the mode
          // the scooter is in stays at full strength: at 40 % it was about
          // 1.5:1 on the ground.
          opacity: !available
              ? unavailableOpacity
              : riding && !active
              ? readOnlyOpacity
              : 1.0,
          child: SizedBox(
            height: height,
            width: 272,
            child: Row(
              children: [
                AnimatedContainer(
                  duration: DashMotion.slow,
                  curve: Curves.easeOut,
                  width: 4,
                  height: active ? 44 : 0,
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(2),
                    boxShadow: active
                        ? [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.5),
                              blurRadius: 8,
                            ),
                          ]
                        : null,
                  ),
                ),
                const SizedBox(width: 20),
                AnimatedDefaultTextStyle(
                  duration: DashMotion.slow,
                  curve: Curves.easeOut,
                  style:
                      (active
                              ? DashText.mode(accent)
                              : DashText.mode(
                                  idle.withValues(alpha: 0.8),
                                  size: 24,
                                ))
                          .copyWith(
                            shadows: wallpaper
                                ? [
                                    Shadow(
                                      color: ink.withValues(alpha: 0.9),
                                      blurRadius: 4,
                                    ),
                                  ]
                                : null,
                          ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
