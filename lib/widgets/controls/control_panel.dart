import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/active_theme.dart';
import '../../state/backup_controls.dart';
import '../../themes/engine/theme_api.dart' show QuickControlsPull, StripEdge, TelltaleAnchor;

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../state/control_panel.dart';
import '../../state/hints.dart';
import '../../state/riding_lockout.dart';
import '../../state/riding_settings.dart';
import '../../state/scooter_restart.dart';
import '../../state/settings_state.dart';
import '../../state/theme_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../gauges/arc_paint.dart';
import '../indicators/beam_icon.dart';
import '../indicators/telltale_strip.dart';
import '../indicators/trip_strip.dart';
import '../overlays/alert_overlay.dart';
import '../status_bar/status_bar.dart';
import '../status_bar/status_icons.dart';
import 'edge_swipe.dart';
import 'quick_shade.dart';
import '../../theme/tokens.dart';
import '../../services/analytics_logger.dart';
import '../../services/diagnostics_methods.dart';
import '../../state/auto_brightness.dart';
import '../../state/scooter_capabilities.dart';

/// Touch stand-in for the left handlebar switch cluster. Slides in from the
/// right edge between the status bar and the trip strip; a swipe from the
/// edge opens it, a swipe back closes it, and the handle still taps.
class ControlPanel extends ConsumerWidget {
  const ControlPanel({super.key, required this.charging});

  /// Charging mode shows only brightness and settings (and lock, when shown).
  final bool charging;

  static const width = 232.0;
  static const handleHit = 56.0;
  static const top = StatusBar.height;
  static const height = 768 - StatusBar.height - TripStrip.height;
  static const edgeZone = 60.0;
  static const buttonSize = DashTouch.primary;
  static const compactButtonSize = DashTouch.min;
  static const columnGap = 16.0;
  static const swipeVelocity = 200.0;

  /// The lock key is available to everyone. Tests can override its visibility.
  static bool? _showLockOverride;
  static bool get showLock => _showLockOverride ?? true;
  @visibleForTesting
  static set showLock(bool? value) => _showLockOverride = value;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(controlPanelOpenProvider);
    final panel = ref.read(controlPanelOpenProvider.notifier);
    // An alert banner takes the top of the panel's band, so the panel moves
    // under it and uses secondary-size buttons without captions so every button
    // stays reachable.
    final shift = ref.watch(alertBannerShiftProvider);
    final compact = shift > 0;
    final size = compact ? compactButtonSize : buttonSize;
    final keys = quickKeys(ref, charging: charging, close: panel.close);
    final shade = ref.watch(activeSkinProvider.select((t) => t.host.shade));
    final pull = ref.watch(activeSkinProvider.select((t) => t.host.quickControls));
    final band = charging ? 0.0 : ref.watch(telltaleBandProvider);
    if (shade != null && pull == QuickControlsPull.topPull) {
      return QuickShade(open: open, shift: shift, band: band, keys: [for (final g in keys) ...g], style: shade, onClose: panel.close);
    }
    final groups = [
      for (final g in keys) [for (final k in g) k.button(size: size, compact: compact)],
    ];
    if (pull == QuickControlsPull.topPull) {
      return _TopBand(open: open, shift: shift, band: band, size: size, groups: groups, onClose: panel.close);
    }
    // Two buttons per row: a single column of 80px keys with captions would
    // not fit the band.
    final children = <Widget>[];
    for (final group in groups) {
      if (group.isEmpty) continue;
      if (children.isNotEmpty) children.add(const _GroupDivider());
      for (var i = 0; i < group.length; i += 2) {
        if (i > 0) children.add(SizedBox(height: compact ? 8 : 12));
        children.add(
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              group[i],
              if (i + 1 < group.length) ...[
                const SizedBox(width: columnGap),
                group[i + 1],
              ],
            ],
          ),
        );
      }
    }
    if (pull == QuickControlsPull.topRightPull) {
      return _TopBand(open: open, shift: shift, size: size, groups: groups, grid: children, onClose: panel.close);
    }

    // The quick shade's cards and brightness beside the keys, at a stop
    // only: on the move the panel is the keys alone, as it always was.
    final stop = shade != null && pull == QuickControlsPull.rightEdge && !ref.watch(ridingLockoutProvider);
    final keyColumn = Column(mainAxisAlignment: MainAxisAlignment.center, children: children);

    return TweenAnimationBuilder<double>(
      tween: Tween(end: open ? 1 : 0),
      duration: DashMotion.normal,
      curve: Curves.easeOutCubic,
      builder: (context, t, _) {
        // Built only while it is out, so nothing of it waits off the glass.
        final column = stop && t > 0;
        final surface = width + (column ? ShadeEdgeColumn.width + 1.5 : 0);
        return Stack(
          children: [
            if (open)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: panel.close,
                  onHorizontalDragEnd: (d) {
                    if (d.primaryVelocity != null &&
                        d.primaryVelocity! > swipeVelocity) {
                      panel.close();
                    }
                  },
                  child: ColoredBox(
                    key: const ValueKey('ctl-scrim'),
                    color: DashColors.ink.withValues(alpha: 0.15),
                  ),
                ),
              ),
            Positioned(
              right: -surface * (1 - t),
              top: top,
              height: height,
              width: surface + handleHit,
              // The band shift is deliberately not animated: the buttons
              // resize instantly, so the surface must too.
              child: Padding(
                padding: EdgeInsets.only(top: shift),
                child: Row(
                  children: [
                    _Handle(
                      key: const ValueKey('ctl-handle'),
                      open: open,
                      onTap: panel.toggle,
                    ),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragEnd: (d) {
                        if (d.primaryVelocity != null &&
                            d.primaryVelocity! > swipeVelocity) {
                          panel.close();
                        }
                      },
                      child: Container(
                        key: const ValueKey('ctl-surface'),
                        width: surface,
                        height: height - shift,
                        decoration: BoxDecoration(
                          color: DashColors.inkLift,
                          border: Border(
                            left: BorderSide(color: DashColors.slate, width: 1.5),
                          ),
                        ),
                        child: column
                            ? Row(
                                children: [
                                  ShadeEdgeColumn(style: shade, compact: compact, onClose: panel.close),
                                  Container(width: 1.5, margin: const EdgeInsets.symmetric(vertical: 24), color: DashColors.slate),
                                  Expanded(child: keyColumn),
                                ],
                              )
                            : keyColumn,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!open)
              Positioned(
                key: const ValueKey('ctl-edge'),
                right: 0,
                top: top + shift,
                width: edgeZone,
                height: height - shift,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragEnd: (d) {
                    if (d.primaryVelocity != null &&
                        d.primaryVelocity! < -swipeVelocity) {
                      hintUsed(ref, Hint.quickControls);
                      panel.open();
                    }
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The quick controls put away by a swipe up, logged as the pull is.
void swipeClose(VoidCallback close) {
  uiSwipe('ctl-swipe-close');
  close();
}

/// How far a pull from the top hangs below the strip (and any banner) on
/// the dashboard: the tell-tale row, when the theme keeps it under the
/// strip. The tell-tales are drawn above the controls (`main.dart`), so
/// with this nothing of the band or the shade ever lies on one.
final telltaleBandProvider = Provider<double>(
  (ref) => ref.watch(activeSkinProvider.select((t) => t.host.telltales == TelltaleAnchor.belowStatus && t.host.statusStrip == StripEdge.top))
      ? TelltaleStrip.height
      : 0,
);

/// One of core's quick keys: what it shows and what a tap does. The edge
/// panel, the band and the quick shade all draw these, so a rule changed
/// here changes it everywhere.
class QuickKey {
  const QuickKey({
    required this.id,
    required this.caption,
    required this.icon,
    required this.onTap,
    this.label,
    this.active = false,
    this.activeColor,
    this.enabled = true,
    this.armed = false,
    this.captionColor,
    this.onLongPress,
    this.shadeIconWidth = 44,
  });

  final String id;

  /// Under a round key.
  final String caption;

  /// The word where a key has room for one (the shade); else [caption].
  final String? label;
  final Widget Function(Color fg) icon;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool active;
  final Color? activeColor;
  final bool enabled;
  final bool armed;
  final Color? captionColor;
  final double shadeIconWidth;

  String get word => label ?? caption;

  /// The glyph's colour on a key drawn with the palette.
  Color get foreground => !enabled ? DashColors.slate : (active ? DashColors.ink : DashColors.ash);

  Widget button({required double size, required bool compact}) => ControlButton(
        key: ValueKey(id),
        size: size,
        active: active,
        activeColor: activeColor ?? DashColors.bone,
        enabled: enabled,
        armed: armed,
        caption: compact ? null : caption,
        captionColor: captionColor,
        onTap: onTap,
        onLongPress: onLongPress,
        child: icon(foreground),
      );
}

/// The quick keys in their groups: the handlebar's stand-ins (hazard, beam),
/// then the screen's (brightness; settings, lock and restart at a stop).
List<List<QuickKey>> quickKeys(WidgetRef ref, {required bool charging, required VoidCallback close}) {
  final riding = ref.watch(ridingLockoutProvider);
  final highBeam = ref.watch(vehicleProvider.select((v) => v.highBeam));
  final lowBeam = ref.watch(vehicleProvider.select((v) => v.lowBeam));
  final headlamp = highBeam || lowBeam;
  final smartHeadlight = ref.watch(
    vehicleProvider.select((v) => v.smartHeadlight),
  );
  // The VCU is holding the lamp: a tap pauses it rather than fights it.
  final beamAuto = headlamp && smartHeadlight == SmartHeadlight.auto;
  final brightness = ref.watch(brightnessProvider);
  final autoBrightness =
      ref.watch(
        ridingSettingsProvider.select(
          (s) => s.isOn(RidingFeature.autoBrightness),
        ),
      ) &&
      ref.watch(autoBrightnessProvider.select((a) => a.boost == null));
  final armed = ref.watch(lockConfirmProvider);
  final locking = ref.watch(lockingProvider);
  final canRestart = ref.watch(vehicleProvider.select(restartAvailable));
  // A reduced diagnostics server cannot restart the head unit.
  final hasRestart = ref.watch(scooterCapabilitiesProvider.select((c) => c.diagnostics(DiagMethod.execute)));
  final hazard = ref.watch(vehicleProvider.select((v) => v.hazard));
  final hazardAvailable = ref.watch(
    scooterCapabilitiesProvider.select((c) => c.hazard),
  );
  // Only for a broken handlebar switch, once the rider turns it on
  // (Settings → My scooter → Backup controls): it fights a working one.
  final beamKey = ref.watch(backupControlsProvider.select((b) => b.contains(BackupControl.highBeam)));
  final n = ref.read(vehicleProvider.notifier);
  return [
    if (!charging)
      [
        // The scooter says when it has no hazard function
        // (BOOL_HAZARD_LIGHT_FEATURE_AVAILABLE); unknown counts as present.
        if (hazardAvailable)
          QuickKey(
            id: 'ctl-hazard',
            active: hazard,
            activeColor: DashColors.warning,
            caption: 'HAZ',
            label: 'HAZARD',
            onTap: () {
              uiTap('ctl-hazard');
              n.toggleHazard();
            },
            icon: (fg) => Icon(Icons.warning_amber_rounded, size: 42, color: fg),
          ),
        // A backup control (2026-11-30: the owner's handlebar button is
        // broken, and every pull at a stop found no key; 2026-12-06: off by
        // default, since it fights a working switch). With the lamp lit it switches
        // the high beam, or pauses a smart headlight that holds it. With
        // the lamp out the only thing it moves is the smart headlight: a
        // pause for the ride ahead, or its end. The DRL switch it also was
        // before riding never moved the lamp (on Gen 1 and on MoveOS 5),
        // and the indicators are the handlebar's.
        if (beamKey && headlamp)
          QuickKey(
            id: 'ctl-beam',
            active: true,
            activeColor: highBeam ? DashColors.normal : DashColors.eco,
            caption: beamAuto
                ? 'AUTO'
                : highBeam
                ? 'HIGH'
                : 'LOW',
            captionColor: beamAuto ? DashColors.bone : null,
            onTap: () {
              uiTap('ctl-beam', {'smart': smartHeadlight.name});
              n.toggleHighBeam();
            },
            onLongPress: smartHeadlight == SmartHeadlight.paused
                ? () {
                    uiLongPress('ctl-beam');
                    n.resumeSmartHeadlight();
                  }
                : null,
            icon: (fg) => BeamIcon(high: highBeam, on: true, color: fg),
          )
        else if (beamKey)
          QuickKey(
            id: 'ctl-beam',
            enabled: smartHeadlight != SmartHeadlight.off,
            caption: switch (smartHeadlight) {
              SmartHeadlight.auto => 'AUTO',
              SmartHeadlight.paused => 'PAUSED',
              SmartHeadlight.off => 'OFF',
            },
            captionColor: smartHeadlight == SmartHeadlight.auto ? DashColors.bone : null,
            onTap: () {
              uiTap('ctl-beam', {'smart': smartHeadlight.name, 'lit': false});
              if (smartHeadlight == SmartHeadlight.paused) {
                n.resumeSmartHeadlight();
              } else {
                n.pauseSmartHeadlight();
              }
            },
            onLongPress: smartHeadlight == SmartHeadlight.paused
                ? () {
                    uiLongPress('ctl-beam');
                    n.resumeSmartHeadlight();
                  }
                : null,
            icon: (fg) => BeamIcon(high: true, on: false, color: fg),
          ),
      ],
    [
      // Lit from medium up, so a glance tells low from the rest.
      QuickKey(
        id: 'ctl-brightness',
        active: brightness >= 60,
        activeColor: DashColors.warning,
        caption: autoBrightness ? 'AUTO' : brightnessLabel(brightness).toUpperCase(),
        onTap: () {
          uiTap('ctl-brightness');
          ref.read(brightnessProvider.notifier).cyclePreset();
        },
        onLongPress: riding
            ? null
            : () {
                uiLongPress('ctl-brightness');
                ref
                    .read(settingsSectionProvider.notifier)
                    .set(SettingsSection.display);
                ref.read(settingsScreenOpenProvider.notifier).open();
              },
        icon: (fg) => SunIcon(color: fg, size: 30),
      ),
      // The dashboard pill is the trunk control; the panel's slot goes to
      // settings, which is otherwise hidden behind the toolbar.
      if (!riding) ...[
        QuickKey(
          id: 'ctl-settings',
          caption: 'SET',
          label: 'SETTINGS',
          onTap: () {
            uiTap('ctl-settings');
            close();
            ref.read(settingsScreenOpenProvider.notifier).open();
          },
          icon: (fg) => GearIcon(color: fg, size: 30),
        ),
        if (ControlPanel.showLock)
          QuickKey(
            id: 'ctl-lock',
            shadeIconWidth: ControlPanel.buttonSize - 14,
            activeColor: DashColors.critical,
            armed: armed,
            enabled: !locking,
            caption: locking ? 'LOCKING' : armed ? 'LOCK?' : 'LOCK',
            captionColor: armed || locking ? DashColors.critical : null,
            onTap: () {
              uiTap('ctl-lock', {'armed': armed});
              ref.read(lockConfirmProvider.notifier).tap();
            },
            icon: (fg) => LockGlyph(armed: armed, locking: locking, ringSize: ControlPanel.buttonSize - 14),
          ),
        // Behind the passcode: a mis-tap here would reboot the head unit.
        if (hasRestart)
        QuickKey(
          id: 'ctl-restart',
          enabled: canRestart,
          caption: 'RESTART',
          onTap: () {
            uiTap('ctl-restart');
            close();
            ref
                .read(scooterRestartProvider.notifier)
                .request('control_panel');
          },
          icon: (fg) => Icon(Icons.restart_alt_rounded, size: 30, color: fg),
        ),
      ],
    ],
  ];
}

/// The quick controls as a band dropped under the status strip, for a theme
/// that pulls them from the top (`QuickControlsPull.topPull`). The pull
/// itself is on the status strip (`main.dart`), which is drawn above this.
/// Clear of the turn-signal corners, and as low as one row of keys, so the
/// middle of the screen stays in view on the move.
class _TopBand extends StatelessWidget {
  const _TopBand({required this.open, required this.shift, this.band = 0, required this.size, required this.groups, this.grid, required this.onClose});
  final bool open;
  final double shift;

  /// The tell-tale row the keys hang under ([telltaleBandProvider]).
  final double band;
  final double size;
  final List<List<Widget>> groups;
  final VoidCallback onClose;

  /// The right edge's rows of two keys, for a pull from the top-right
  /// (`QuickControlsPull.topRightPull`): the panel hangs under the strip at
  /// the right, clear of the right turn-signal corner, instead of a band.
  final List<Widget>? grid;

  static const inset = 120.0;
  static const padding = 12.0;

  @override
  Widget build(BuildContext context) {
    final keys = <Widget>[];
    for (final group in groups) {
      if (group.isEmpty) continue;
      if (keys.isNotEmpty) {
        keys.add(Container(
          key: const ValueKey('ctl-divider'),
          margin: const EdgeInsets.symmetric(horizontal: 12),
          width: 1,
          height: size - 16,
          color: DashColors.slate,
        ));
      }
      for (var i = 0; i < group.length; i++) {
        if (i > 0) keys.add(const SizedBox(width: ControlPanel.columnGap));
        keys.add(group[i]);
      }
    }
    final height = band + size + 2 * padding;
    Widget closeOnSwipeUp(Widget child) => EdgeSwipe(target: 'ctl-swipe-close', down: false, claim: true, onSwipe: () => swipeClose(onClose), child: child);

    return Stack(
      children: [
        if (open)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onClose,
              child: closeOnSwipeUp(ColoredBox(key: const ValueKey('ctl-scrim'), color: DashColors.ink.withValues(alpha: 0.15))),
            ),
          ),
        if (grid case final grid?)
          Positioned(
            right: inset,
            top: ControlPanel.top + shift,
            width: ControlPanel.width,
            // Clipped at its top: it slides out from under the strip and
            // never over the banner above it.
            child: ClipRect(
              child: AnimatedSlide(
                duration: DashMotion.normal,
                curve: Curves.easeOutCubic,
                offset: open ? Offset.zero : const Offset(0, -1),
                child: IgnorePointer(
                  ignoring: !open,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    child: closeOnSwipeUp(Container(
                      key: const ValueKey('ctl-surface'),
                      padding: const EdgeInsets.symmetric(vertical: 2 * padding),
                      decoration: BoxDecoration(
                        color: DashColors.inkLift,
                        border: Border(
                          left: BorderSide(color: DashColors.slate, width: 1.5),
                          right: BorderSide(color: DashColors.slate, width: 1.5),
                          bottom: BorderSide(color: DashColors.slate, width: 1.5),
                        ),
                        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
                      ),
                      child: Column(mainAxisSize: MainAxisSize.min, children: grid),
                    )),
                  ),
                ),
              ),
            ),
          )
        else
        AnimatedPositioned(
          duration: DashMotion.normal,
          curve: Curves.easeOutCubic,
          left: inset,
          right: inset,
          top: open ? ControlPanel.top + shift : ControlPanel.top - height,
          height: height,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            child: closeOnSwipeUp(Container(
              key: const ValueKey('ctl-surface'),
              padding: EdgeInsets.only(top: band),
              decoration: BoxDecoration(
                color: DashColors.inkLift,
                border: Border(bottom: BorderSide(color: DashColors.slate, width: 1.5)),
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
              ),
              alignment: Alignment.center,
              child: open ? Row(mainAxisSize: MainAxisSize.min, children: keys) : const SizedBox.shrink(),
            )),
          ),
        ),
      ],
    );
  }
}

class _GroupDivider extends StatelessWidget {
  const _GroupDivider();

  @override
  Widget build(BuildContext context) => Padding(
    key: const ValueKey('ctl-divider'),
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Container(
      width: ControlPanel.buttonSize * 2 + ControlPanel.columnGap,
      height: 1,
      color: DashColors.slate,
    ),
  );
}

class _Handle extends StatefulWidget {
  const _Handle({super.key, required this.open, required this.onTap});
  final bool open;
  final VoidCallback onTap;

  @override
  State<_Handle> createState() => _HandleState();
}

class _HandleState extends State<_Handle> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final color = _down ? DashColors.ash : DashColors.slate;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: () {
        HapticFeedback.lightImpact();
        widget.onTap();
      },
      child: SizedBox(
        width: ControlPanel.handleHit,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedRotation(
                key: const ValueKey('ctl-chevron'),
                turns: widget.open ? 0.5 : 0,
                duration: DashMotion.normal,
                curve: Curves.easeOutCubic,
                child: ChevronIcon(color: DashColors.ash, size: 16),
              ),
              const SizedBox(height: 8),
              AnimatedContainer(
                duration: DashMotion.fast,
                width: 6,
                height: 96,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small "‹" pointing left; rotated by the handle when the panel is open.
class ChevronIcon extends StatelessWidget {
  const ChevronIcon({super.key, required this.color, this.size = 12});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _ChevronPainter(color));
}

class _ChevronPainter extends CustomPainter {
  _ChevronPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.7, h * 0.1)
        ..lineTo(w * 0.3, h / 2)
        ..lineTo(w * 0.7, h * 0.9),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_ChevronPainter old) => old.color != color;
}

/// Lock icon that becomes a spinning glyph with a progress ring while the
/// lock command is in flight.
class LockGlyph extends StatelessWidget {
  const LockGlyph({
    super.key,
    required this.armed,
    required this.locking,
    this.ringSize = 58,
  });
  final bool armed;
  final bool locking;

  /// Ring diameter; sized to the button it sits in.
  final double ringSize;

  @override
  Widget build(BuildContext context) {
    final color = armed || locking ? DashColors.critical : DashColors.ash;
    return SizedBox(
      width: ringSize,
      height: ringSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (locking && useAidlVehicle)
            SizedBox.square(
              dimension: ringSize - 4,
              child: CircularProgressIndicator(
                key: const ValueKey('lock-progress'),
                strokeWidth: 2,
                color: DashColors.critical,
                backgroundColor: DashColors.ash.withValues(alpha: 0.35),
                strokeCap: StrokeCap.round,
              ),
            )
          else
            TweenAnimationBuilder<double>(
              key: ValueKey(locking),
              tween: Tween(begin: 0, end: locking ? 1 : 0),
              duration: locking ? LockingNotifier.duration : Duration.zero,
              curve: Curves.easeInOut,
              builder: (context, t, _) => CustomPaint(
                key: const ValueKey('lock-progress'),
                painter: LockProgressPainter(
                  locking ? t : 0,
                  DashColors.ash.withValues(alpha: 0.35),
                  DashColors.critical,
                ),
                child: Center(
                  child: Transform.rotate(
                    angle: locking ? t * 2 * math.pi : 0,
                    child: Icon(
                      locking
                          ? Icons.sync_rounded
                          : armed
                          ? Icons.lock_rounded
                          : Icons.lock_outline_rounded,
                      size: ringSize * 0.6,
                      color: color,
                    ),
                  ),
                ),
              ),
            ),
          if (locking && useAidlVehicle)
            Icon(Icons.sync_rounded, size: ringSize * 0.48, color: color)
        ],
      ),
    );
  }
}

/// 270° arc, thin track, filled to [progress].
class LockProgressPainter extends CustomPainter {
  LockProgressPainter(this.progress, this.track, this.fill);
  final double progress;
  final Color track;
  final Color fill;

  static const sweepDeg = 270.0;
  static const startDeg = 135.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: size.width / 2 - 2,
    );
    canvas.drawArc(
      rect,
      deg(startDeg),
      deg(sweepDeg),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = track,
    );
    drawGlowArc(
      canvas,
      rect,
      deg(startDeg),
      deg(sweepDeg * progress.clamp(0, 1)),
      fill,
      3,
    );
  }

  @override
  bool shouldRepaint(LockProgressPainter old) =>
      old.progress != progress || old.fill != fill || old.track != track;
}

class ControlButton extends StatefulWidget {
  const ControlButton({
    super.key,
    required this.child,
    required this.active,
    required this.activeColor,
    required this.onTap,
    this.size = ControlPanel.buttonSize,
    this.enabled = true,
    this.armed = false,
    this.caption,
    this.captionColor,
    this.onLongPress,
  });

  final Widget child;
  final bool active;
  final Color activeColor;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final double size;
  final bool enabled;

  /// Lock confirmation state: red pulsing border.
  final bool armed;

  /// Short label under the circle, for gloved-hand identification.
  final String? caption;
  final Color? captionColor;

  @override
  State<ControlButton> createState() => _ControlButtonState();
}

class _ControlButtonState extends State<ControlButton>
    with SingleTickerProviderStateMixin {
  bool _down = false;
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );

  @override
  void initState() {
    super.initState();
    if (widget.armed) _pulse.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(ControlButton old) {
    super.didUpdateWidget(old);
    if (widget.armed && !old.armed) _pulse.repeat(reverse: true);
    if (!widget.armed && old.armed) _pulse.stop();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  void _set(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    final bg = active
        ? (_down
              ? Color.lerp(widget.activeColor, DashColors.ink, 0.2)!
              : widget.activeColor)
        : DashColors.slate.withValues(alpha: _down ? 0.95 : 0.6);

    return AnimatedOpacity(
      opacity: widget.enabled ? 1 : 0.35,
      duration: DashMotion.fast,
      child: IgnorePointer(
        ignoring: !widget.enabled,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _set(true),
          onTapUp: (_) => _set(false),
          onTapCancel: () => _set(false),
          onTap: () {
            HapticFeedback.lightImpact();
            widget.onTap();
          },
          onLongPress: widget.onLongPress,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedScale(
                scale: _down ? 0.92 : 1,
                duration: DashMotion.fast,
                child: AnimatedBuilder(
                  animation: _pulse,
                  builder: (context, child) => AnimatedContainer(
                    duration: DashMotion.fast,
                    width: widget.size,
                    height: widget.size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: bg,
                      border: widget.armed
                          ? Border.all(
                              color: DashColors.critical.withValues(
                                alpha: 0.4 + 0.6 * _pulse.value,
                              ),
                              width: 2.5,
                            )
                          : null,
                      boxShadow: active
                          ? [
                              BoxShadow(
                                color: widget.activeColor.withValues(
                                  alpha: 0.45,
                                ),
                                blurRadius: 14,
                              ),
                            ]
                          : null,
                    ),
                    child: child,
                  ),
                  child: Center(
                    child: IconTheme(
                      data: IconThemeData(
                        color: active ? DashColors.ink : DashColors.ash,
                      ),
                      child: widget.child,
                    ),
                  ),
                ),
              ),
              if (widget.caption != null) ...[
                const SizedBox(height: 2),
                // RESTART and LOCKING are wider than a key at the floor: a
                // caption may take half the gap on each side.
                SizedBox(
                  width: widget.size,
                  height: DashType.floor,
                  child: OverflowBox(
                    maxWidth: widget.size + ControlPanel.columnGap,
                    child: SizedBox(
                      width: widget.size + ControlPanel.columnGap,
                      child: Text(
                        widget.caption!,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        textAlign: TextAlign.center,
                        style: DashText.caption(
                          DashType.floor,
                          color: widget.captionColor ?? DashColors.ash,
                        ).copyWith(letterSpacing: 0.4),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Sun glyph for the brightness quick-adjust.
class SunIcon extends StatelessWidget {
  const SunIcon({super.key, required this.color, this.size = 30});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _SunPainter(color));
}

class _SunPainter extends CustomPainter {
  _SunPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width * 0.2;
    canvas.drawCircle(c, r, Paint()..color = color);
    final ray = Paint()
      ..color = color
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      final dx = math.cos(a), dy = math.sin(a);
      canvas.drawLine(
        Offset(c.dx + dx * r * 1.7, c.dy + dy * r * 1.7),
        Offset(c.dx + dx * r * 2.4, c.dy + dy * r * 2.4),
        ray,
      );
    }
  }

  @override
  bool shouldRepaint(_SunPainter old) => old.color != color;
}
