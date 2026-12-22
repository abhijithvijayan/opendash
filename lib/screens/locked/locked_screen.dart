import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants.dart';
import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../services/analytics_logger.dart';
import '../../state/apps_state.dart';
import '../../state/ground.dart';
import '../../theme_pack/core_data.dart' show PackCore;
import '../../themes/engine/core_kit.dart'
    show BackgroundLayer, classicGlass, lockBrightnessRegion, lockEmergencyRegion, solidLockItem;
import '../../themes/engine/wallpaper_glass.dart'
    show GlassScope, SolidPill, WallpaperGlass, haloShadows;
import '../../state/backup_controls.dart';
import '../../state/crash_recovery.dart';
import '../../state/format_settings.dart';
import '../../state/passcode_state.dart';
import '../../state/settings_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/controls/control_panel.dart';
import '../../widgets/overlays/toast_overlay.dart';
import 'emergency_sheet.dart';
import 'keypad.dart';
import 'lock_kit.dart';
import '../../state/official_build.dart';
import '../../state/theme_state.dart';
import '../../themes/engine/theme_api.dart'
    show ImageBackground, LockStyle, levelColor;
import '../../state/active_theme.dart';

export '../../state/format_settings.dart' show formatDate;

/// "4 min 05 s", or "45 s" under a minute.
String formatLockoutCountdown(Duration d) {
  final s = d.inSeconds;
  return s < 60
      ? '$s s'
      : '${s ~/ 60} min ${(s % 60).toString().padLeft(2, '0')} s';
}

String formatCountdown(Duration d) {
  final s = d.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Passcode entry. Clock and battery on the left, PIN dots and keypad on
/// the right. Owns the full 768px: no status bar above it, so the top 88px
/// stay clear for an alert banner (unlock failed, battery low).
class LockedScreen extends ConsumerStatefulWidget {
  /// Where Classic's keypad sits on the design canvas; a theme's is
  /// [keypadRectFor] its style.
  static const keypadRect = Rect.fromLTWH(
    960 - Keypad.width / 2,
    LockStyle.keypadTop,
    Keypad.width,
    Keypad.height,
  );

  static Rect keypadRectFor(LockStyle style) => style.keypadRect;

  /// Where a message stands in for the heading: centred over the keypad,
  /// ending 24 px above the dots (drawn from y 98), clear of the face.
  static const messageTop = 16.0;
  static const messageHeight = 58.0;
  static const messageWidth = 500.0;
  static const capsuleHeight = 40.0;

  const LockedScreen({super.key, this.now});
  final DateTime? now;

  @override
  ConsumerState<LockedScreen> createState() => _LockedScreenState();
}

class _LockedScreenState extends ConsumerState<LockedScreen> {
  bool _emergency = false;
  Timer? _countdown;

  @override
  void dispose() {
    _countdown?.cancel();
    super.dispose();
  }

  void _syncCountdown(bool lockedOut) {
    if (lockedOut && _countdown == null) {
      _countdown = Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    } else if (!lockedOut && _countdown != null) {
      _countdown!.cancel();
      _countdown = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(vehicleProvider.select((v) => v.scooterAsleep))) {
      return ValueListenableBuilder<LockRest?>(
        valueListenable: ref.read(vehicleProvider.notifier).lockRest,
        builder: (context, rest, _) => AsleepLockView(
          rest: rest,
          onTouch: rest == null
              ? null
              : ref.read(vehicleProvider.notifier).keypadBack,
        ),
      );
    }
    final pass = ref.watch(passcodeProvider);
    final notifier = ref.read(passcodeProvider.notifier);
    final passcodeReady = ref.watch(
      vehicleProvider.select((v) => v.passcodeReady),
    );
    // The theme styles the keys and may draw the face beside them; the
    // passcode, its timing and its limits, Emergency and the way out are
    // core's.
    final skin = ref.watch(activeSkinProvider);
    final lockStyle = skin.host.lock;
    final keypadRect = LockedScreen.keypadRectFor(lockStyle);
    final faceRect = lockStyle.faceRect;
    final face = skin.buildLockFace(
      CoreLockKit(ref.watch(uiThemeProvider), faceRect.size),
    );
    _syncCountdown(pass.lockedOut);

    final message = ref.watch(messageSpotProvider) == MessageSpot.lock
        ? ref.watch(shownMessageProvider)
        : null;
    final handlebarFree =
        ref.watch(
          vehicleProvider.select((v) => v.handlebarFree && v.hhmisConnected),
        ) &&
        ref.watch(handlebarLockCheckProvider);

    final dotColor = switch (pass.lastResult) {
      PasscodeResult.success => DashColors.eco,
      PasscodeResult.failure => DashColors.critical,
      _ => lockStyle.accent?.of(DashColors.current) ?? DashColors.parked,
    };

    final ground = ref.watch(lockGroundProvider);
    final unofficial = ref.watch(unofficialBuildProvider).value ?? false;
    // A key is a control, not a word: its round shows where to press even
    // where its digit reads with no glass at all.
    final keypadGlass = ground is ImageBackground
        ? {
            for (final r in PackCore.lockRegions)
              if (r.id.startsWith('keypad-'))
                r.id: math.max(
                  _keyGlassLeast,
                  ground.scrims.where((s) => s.id == r.id).firstOrNull?.opacity ?? 0,
                ),
          }
        : const <String, double>{};
    final dots = ground is ImageBackground
        ? ground.scrims.where((s) => s.id == 'pin-dots').firstOrNull
        : null;
    final dotsBacking = dots == null || dots.halo ? 0.0 : dots.opacity;
    final dotsSolid = dots?.solid ?? false;
    final ink = ground is ImageBackground ? ground.ink : DashColors.ink;
    return GlassScope(
      child: DefaultTextStyle.merge(
      style: ground is ImageBackground
          ? TextStyle(shadows: haloShadows(ground.ink))
          : null,
      child: Stack(
      children: [
        if (ground != null)
          Positioned.fill(
            key: const ValueKey('lock-ground'),
            child: BackgroundLayer(ground),
          ),
        if (face != null)
          Positioned.fromRect(
            rect: faceRect,
            child: KeyedSubtree(key: const ValueKey('lock-face'), child: face),
          )
        else
          Positioned.fromRect(
            rect: faceRect,
            child: lockStyle.centred
                ? _BandLockFace(now: widget.now)
                : _ClassicLockFace(now: widget.now),
          ),
        // Emergency is a safety action: a 112 px target whatever is drawn,
        // on every lock screen, under no theme's face. It never moves: the
        // row's bottom is its bottom. Lock handlebar, when the handlebar is
        // free, stands beside it at its height, with the line saying why
        // above the key; with the keys in the middle, both stand right of
        // them, the way out under the handlebar.
        Positioned(
          left: lockStyle.emergencyRoom.left,
          right: 1280 - lockStyle.emergencyRoom.right,
          bottom: 768 - lockStyle.emergencyRoom.bottom,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              GestureDetector(
                key: const ValueKey('lock-emergency'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _emergency = true),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: DashTouch.critical,
                  ),
                  child: SizedBox(
                    height: DashTouch.critical,
                    child: Center(
                      widthFactor: 1,
                      child: _EmergencyFace(
                        lockStyle,
                        glass: ground is ImageBackground
                            ? (
                                tint: ground.ink,
                                strength: classicGlass(ground, lockEmergencyRegion),
                                solid: solidLockItem(ground, lockEmergencyRegion),
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
              if (!lockStyle.centred) ...[
                // Never wider than this: the handlebar line beside it keeps its room.
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: SizedBox(
                    height: DashTouch.critical,
                    child: Center(
                      widthFactor: 1,
                      child: _StockWayOut(lockStyle),
                    ),
                  ),
                ),
                Flexible(child: _handlebar(handlebarFree, lockStyle)),
              ],
            ],
          ),
        ),
        if (lockStyle.centred)
          Positioned.fromRect(
            rect: lockStyle.wayOutRoom,
            child: Column(
              key: const ValueKey('lock-way-out-room'),
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(child: _handlebar(handlebarFree, lockStyle, gap: 0)),
                const SizedBox(height: 16),
                SizedBox(
                  height: DashTouch.critical,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _StockWayOut(lockStyle, gap: 0),
                  ),
                ),
              ],
            ),
          ),
        Positioned(
          left: keypadRect.center.dx - 200,
          width: 400,
          top: 90,
          height: 40,
          child: Center(
            child: pass.lockedOut
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SolidPill(
                      key: const ValueKey('lockout-solid'),
                      on: dotsSolid,
                      color: ink,
                      child: Text(
                        'Too many attempts. Try again in ${formatLockoutCountdown(pass.lockoutRemaining(DateTime.now()))}.',
                        style: DashText.value(22, color: DashColors.critical),
                      ),
                    ),
                  )
                : PinDots(
                    filled: pass.enteredDigits.length,
                    shakeTrigger: pass.failures,
                    color: dotColor,
                    slanted: lockStyle.slantedSlots,
                    backing: dotsBacking,
                    solid: dotsSolid && pass.lastResult == PasscodeResult.failure,
                    halo: ground is ImageBackground ? ground.ink : null,
                  ),
          ),
        ),
        // A message (a toast, the touch notice) takes the heading's place for
        // its time, in the capsule it has in the status strip.
        Positioned(
          left: keypadRect.center.dx - 200,
          width: 400,
          top: 48,
          height: 36,
          child: MessageAway(
            away: message != null,
            child: _LockHeading(lockStyle, passcodeReady: passcodeReady),
          ),
        ),
        Positioned(
          left: keypadRect.center.dx - LockedScreen.messageWidth / 2,
          width: LockedScreen.messageWidth,
          top: LockedScreen.messageTop,
          height: LockedScreen.messageHeight,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: MessageCapsule(
              message: message,
              size: 22,
              floor: DashType.floor,
              height: LockedScreen.capsuleHeight,
              growth: CapsuleGrowth.up,
            ),
          ),
        ),
        Positioned(
          left: keypadRect.center.dx - 200,
          width: 400,
          top: 132,
          height: 26,
          child: _WrongPinHint(
            failures: pass.failures,
            attemptsLeft: pass.attemptsRemaining,
            lockedOut: pass.lockedOut,
            solid: solidLockItem(ground, 'pin-hint'),
            ink: ink,
          ),
        ),
        Positioned(
          left: keypadRect.left,
          top: keypadRect.top,
          child: Keypad(
            style: lockStyle,
            wallpaper: ground is ImageBackground,
            wallpaperGlassStrengths: keypadGlass,
            enabled:
                passcodeReady &&
                !pass.lockedOut &&
                pass.lastResult != PasscodeResult.success,
            onDigit: notifier.enterDigit,
            onDelete: notifier.deleteDigit,
            onClear: notifier.clearEntry,
          ),
        ),
        Positioned(
          left: 1168,
          top: 662,
          // Over a picture the key's round is its glass, as a pin key's is.
          child: WallpaperGlass(
            key: const ValueKey('lock-brightness-glass'),
            tint: ink,
            strength: ground is ImageBackground
                ? math.max(_keyGlassLeast, classicGlass(ground, lockBrightnessRegion))
                : 0,
            radius: DashTouch.min / 2,
            child: ControlButton(
              key: const ValueKey('lock-brightness'),
              size: DashTouch.min,
              active: false,
              activeColor: DashColors.warning,
              onTap: ref.read(brightnessProvider.notifier).cyclePreset,
              child: SunIcon(color: DashColors.ash, size: 28),
            ),
          ),
        ),
        Positioned(
          left: 24,
          // The centred face's band reaches the bottom left.
          top: lockStyle.centred ? 16 : null,
          bottom: lockStyle.centred ? null : 16,
          child: Text(
            unofficial ? 'v$appVersion · unofficial build' : 'v$appVersion',
            key: const ValueKey('lock-version'),
            // Over a picture at full strength, held by its halo alone: a
            // plate under a version number was more than it is worth. An
            // unofficial build says so at full strength too.
            style: DashText.caption(
              DashType.floor,
              color: ground is ImageBackground || unofficial
                  ? DashColors.ash
                  : DashColors.ash.withValues(alpha: 0.3),
            ),
          ),
        ),
        if (_emergency)
          Positioned.fill(
            child: EmergencySheet(
              onClose: () => setState(() => _emergency = false),
            ),
          ),
      ],
      ),
      ),
    );
  }
}

extension on _LockedScreenState {
  Widget _handlebar(bool free, LockStyle style, {double gap = 16}) => _fade(
    free
        ? Padding(
            key: const ValueKey('handlebar'),
            padding: EdgeInsets.only(left: gap),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _HandlebarKey.message,
                  key: const ValueKey('lock-handlebar'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: DashText.caption(
                    DashType.floor,
                    color: DashColors.warning,
                  ),
                ),
                _HandlebarKey(style),
              ],
            ),
          )
        : const SizedBox.shrink(key: ValueKey('no-handlebar')),
  );
}

/// "Wrong passcode" under the dots for a moment after each failure, with
/// the remaining attempts once they run low.
class _WrongPinHint extends StatefulWidget {
  const _WrongPinHint({
    required this.failures,
    required this.attemptsLeft,
    required this.lockedOut,
    this.solid = false,
    this.ink = const Color(0xFF000000),
  });
  final int failures;
  final int attemptsLeft;
  final bool lockedOut;
  final bool solid;
  final Color ink;

  static const showFor = Duration(milliseconds: 1500);

  @override
  State<_WrongPinHint> createState() => _WrongPinHintState();
}

class _WrongPinHintState extends State<_WrongPinHint> {
  Timer? _timer;
  bool _visible = false;

  @override
  void didUpdateWidget(_WrongPinHint old) {
    super.didUpdateWidget(old);
    if (widget.failures != old.failures &&
        widget.failures > 0 &&
        !widget.lockedOut) {
      _timer?.cancel();
      _visible = true;
      _timer = Timer(_WrongPinHint.showFor, () {
        _timer = null;
        if (mounted) setState(() => _visible = false);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.attemptsLeft;
    final text = n <= 3
        ? 'Wrong passcode ($n ${n == 1 ? 'attempt' : 'attempts'} left)'
        : 'Wrong passcode';
    return AnimatedOpacity(
      opacity: _visible && !widget.lockedOut ? 1 : 0,
      duration: DashMotion.fast,
      child: Center(
        child: SolidPill(
          key: const ValueKey('wrong-pin-hint-solid'),
          on: widget.solid,
          color: widget.ink,
          child: Text(
            text,
            key: const ValueKey('wrong-pin-hint'),
            style: DashText.caption(DashType.floor, color: DashColors.critical),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}

/// "Stock Dashboard" beside Emergency, only while OpenDash cannot unlock
/// the scooter: HHMIS is disconnected or not returning fresh data, or the
/// last passcode got no answer. A rider once stood at this screen for the
/// length of an outage with the right passcode and no way anywhere else.
/// It is not there in normal use, so the scooter's finder is offered
/// nothing more than Emergency; and it is not inside the Emergency sheet,
/// which is the finder's.
class _StockWayOut extends ConsumerWidget {
  const _StockWayOut(this.style, {this.gap = 16});
  final LockStyle style;
  final double gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connected = ref.watch(
      vehicleProvider.select((v) => v.hhmisConnected),
    );
    final passcodeReady = ref.watch(
      vehicleProvider.select((v) => v.passcodeReady),
    );
    final missing = ref.watch(stockMissingProvider);
    return ValueListenableBuilder<bool>(
      valueListenable: ref.read(vehicleProvider.notifier).passcodeUnanswered,
      builder: (context, unanswered, _) {
        if (passcodeReady && !unanswered) return const SizedBox.shrink();
        // Removed or turned off on this scooter: why there is no way out.
        if (missing != null) {
          return Padding(
            padding: EdgeInsets.only(left: gap),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(
                StockMissing.text(missing),
                key: const ValueKey('lock-stock-missing'),
                style: DashText.caption(DashType.floor),
              ),
            ),
          );
        }
        return Padding(
          padding: EdgeInsets.only(left: gap),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                key: const ValueKey('lock-stock'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  uiTap('lock-stock', {
                    'connected': connected,
                    'passcode_ready': passcodeReady,
                    'unanswered': unanswered,
                  });
                  ref.read(crashRecoveryProvider.notifier).launchStockApp();
                },
                // Drawn 56 tall beside Emergency; the target is the floor.
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: DashTouch.min),
                  child: Center(
                    widthFactor: 1,
                    child: Container(
                      height: 56,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      decoration: BoxDecoration(
                        color: style.filledButtons ? DashColors.inkLift : null,
                        border: Border.all(
                          color: DashColors.slate,
                          width: style.filledButtons ? 2 : 1.5,
                        ),
                        borderRadius: BorderRadius.circular(
                          style.buttonRadius ?? DashRadius.button,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        _lockLabel(style, 'Stock Dashboard'),
                        style: _lockButtonText(style, DashColors.bone),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

String _lockLabel(LockStyle style, String label) =>
    style.upperCase ? label.toUpperCase() : label;

TextStyle _lockButtonText(LockStyle style, Color color) =>
    style.fontFamily == null
    ? DashText.value(20, color: color)
    : DashText.value(26, color: color).copyWith(
        fontFamily: style.fontFamily,
        fontVariations: const [],
        fontWeight: FontWeight.w600,
        letterSpacing: 2,
      );

/// Fades what comes and goes beside Emergency (the handlebar line and its
/// key) in and out, with no layout moving for it.
Widget _fade(Widget child) => AnimatedSwitcher(
  duration: DashMotion.normal,
  reverseDuration: DashMotion.fast,
  switchInCurve: Curves.easeOutCubic,
  switchOutCurve: Curves.easeIn,
  layoutBuilder: (current, previous) =>
      Stack(alignment: Alignment.bottomLeft, children: [...previous, ?current]),
  child: child,
);

/// Locked, but the steering lock failed ([VehicleData.handlebarFree]): said
/// above Emergency rather than as a toast under the lock screen coming in,
/// with stock's Lock (CTA_LOCK) as Lock handlebar beside it, drawn at
/// Emergency's height. Core's, on every theme's lock.
class _HandlebarKey extends ConsumerWidget {
  const _HandlebarKey(this.style);
  final LockStyle style;

  static const message =
      "Locked, but the handlebar isn't. Turn it fully left, then tap Lock handlebar";

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GestureDetector(
      key: const ValueKey('lock-handlebar-key'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        uiTap('lock-handlebar');
        ref.read(vehicleProvider.notifier).lockHandlebar();
      },
      child: SizedBox(
        height: DashTouch.critical,
        child: Center(
          widthFactor: 1,
          child: Container(
            height: style.emergencyHeight,
            padding: EdgeInsets.symmetric(
              horizontal: style.filledButtons ? 28 : 24,
            ),
            decoration: BoxDecoration(
              color: style.filledButtons ? DashColors.inkLift : null,
              border: Border.all(
                color: DashColors.warning,
                width: style.filledButtons ? 2 : 1.5,
              ),
              borderRadius: BorderRadius.circular(
                style.buttonRadius ?? DashRadius.button,
              ),
            ),
            child: Center(
              widthFactor: 1,
              child: Text(
                _lockLabel(style, 'Lock handlebar'),
                style: _lockButtonText(style, DashColors.bone),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What Emergency draws, in the theme's look; the target around it is core's.
class _EmergencyFace extends StatelessWidget {
  const _EmergencyFace(this.style, {this.glass});
  final LockStyle style;

  /// Over a picture: the glass under the key, at least [minGlass], more
  /// where the check found the picture needs it.
  final ({Color tint, double strength, bool solid})? glass;

  /// A safety key keeps a body of its own over any picture.
  static const minGlass = 0.4;

  @override
  Widget build(BuildContext context) {
    final face = _face();
    final g = glass;
    if (g == null) return face;
    // Where no glass holds the red over this picture: the ink, solid.
    if (g.solid) {
      return DecoratedBox(
        key: const ValueKey('lock-emergency-solid'),
        decoration: BoxDecoration(
          color: g.tint.withValues(alpha: 1),
          borderRadius: BorderRadius.circular(
            style.buttonRadius ?? DashRadius.button,
          ),
        ),
        child: face,
      );
    }
    return WallpaperGlass(
      key: const ValueKey('lock-emergency-glass'),
      tint: g.tint,
      strength: g.strength < minGlass ? minGlass : g.strength,
      radius: style.buttonRadius ?? DashRadius.button,
      child: face,
    );
  }

  Widget _face() {
    final filled = style.filledButtons;
    return Container(
      height: style.emergencyHeight,
      padding: EdgeInsets.symmetric(horizontal: filled ? 28 : 24),
      decoration: BoxDecoration(
        color: filled ? DashColors.inkLift : null,
        border: Border.all(
          color: filled
              ? DashColors.critical
              : DashColors.critical.withValues(alpha: 0.8),
          width: filled ? 2 : 1.5,
        ),
        borderRadius: BorderRadius.circular(
          style.buttonRadius ?? DashRadius.button,
        ),
      ),
      alignment: Alignment.center,
      child: filled
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.emergency_rounded,
                  size: 26,
                  color: DashColors.critical,
                ),
                const SizedBox(width: 10),
                Text(
                  _lockLabel(style, 'Emergency'),
                  style: _lockButtonText(style, DashColors.critical),
                ),
              ],
            )
          : Text(
              _lockLabel(style, 'Emergency'),
              style: _lockButtonText(style, DashColors.critical),
            ),
    );
  }
}

/// Above the dots while HHMIS is disconnected or stale: a passcode cannot be
/// checked then, and the screen should say so before six digits are typed.
class _NotConnectedNote extends StatelessWidget {
  const _NotConnectedNote();

  @override
  Widget build(BuildContext context) {
    // The keypad is disabled until a fresh vehicle link arrives. Say how to
    // get one, so an idle screen is not mistaken for a keypad that is ready.
    return Center(
      child: Text(
        'Wake or connect the scooter',
        key: const ValueKey('lock-not-connected'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: DashText.caption(DashType.floor, color: DashColors.warning),
      ),
    );
  }
}

const _keyGlassLeast = 0.3;

/// What the keys are for, on every theme's lock (Classic's had no words,
/// Apex's only LOCKED): core's heading over the dots, in the theme's face.
/// While the scooter cannot be reached, that is said here instead.
class _LockHeading extends StatelessWidget {
  const _LockHeading(this.style, {required this.passcodeReady});
  final LockStyle style;
  final bool passcodeReady;

  @override
  Widget build(BuildContext context) {
    if (!passcodeReady) return const _NotConnectedNote();
    final text = style.upperCase ? 'ENTER PASSCODE' : 'Enter passcode';
    return Center(
      child: Text(
        text,
        key: const ValueKey('lock-heading'),
        maxLines: 1,
        style: DashText.caption(22, color: DashColors.ash).copyWith(
          fontFamily: style.fontFamily,
          letterSpacing: style.upperCase ? 2 : 0,
        ),
      ),
    );
  }
}

/// The lock screen while the scooter sleeps ([VehicleData.scooterAsleep]).
/// Black, as stock is: a PIN typed now would be answered "right" and unlock
/// nothing. A touch shows how to get out for a few seconds; with [rest] set
/// the display never went off and somebody may be standing at it, so it is
/// said outright, a charge that has just finished is named as the reason,
/// and a touch ([onTouch]) brings the keypad back: the rest is a reading of
/// the power flag, and the rider may always try the passcode.
class AsleepLockView extends StatefulWidget {
  const AsleepLockView({super.key, this.rest, this.onTouch});

  final LockRest? rest;
  final VoidCallback? onTouch;

  static const hintFor = Duration(seconds: 4);

  @override
  State<AsleepLockView> createState() => _AsleepLockViewState();
}

class _AsleepLockViewState extends State<AsleepLockView> {
  bool _hint = false;
  Timer? _hide;

  void _touch() {
    final onTouch = widget.onTouch;
    if (onTouch != null) return onTouch();
    if (!_hint) logEvent('ui', 'asleep_hint', {});
    setState(() => _hint = true);
    _hide?.cancel();
    _hide = Timer(AsleepLockView.hintFor, () {
      if (mounted) setState(() => _hint = false);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _touch(),
      child: ColoredBox(
        key: const ValueKey('lock-asleep'),
        color: const Color(0xFF000000),
        child: Center(
          child: AnimatedOpacity(
            opacity: widget.rest != null
                ? 1
                : _hint
                ? 0.6
                : 0,
            duration: const Duration(milliseconds: 300),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Fixed greys: the black does not follow the theme, so neither can the text.
                Text(
                  widget.rest == LockRest.chargeDone
                      ? 'Charging finished · the scooter is resting'
                      : 'The scooter is asleep',
                  style: DashText.caption(26, color: const Color(0xFFD9D9D9)),
                ),
                const SizedBox(height: 10),
                Text(
                  widget.onTouch == null
                      ? 'Wake it, then enter your passcode'
                      : 'Wake it, or touch to enter your passcode',
                  style: DashText.caption(20, color: const Color(0xFF8A8A8A)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Core's face in the centred layout's band: the time and date (or the
/// charger's line) on the left,
/// the battery and the range on the right, one line each, from the same
/// [LockView] as Classic's face.
class _BandLockFace extends ConsumerWidget {
  const _BandLockFace({this.now});
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(lockViewProvider);
    final p = ref.watch(uiThemeProvider);
    final date = now != null
        ? formatDate(now!, order: ref.watch(dateOrderProvider))
        : v.date;
    final socColor = v.socSeen ? p.ash : levelColor(v.level, p, p.bone);
    final rangeColor = levelColor(v.rangeLevel, p, v.rangeDim ? p.ash : p.bone);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          v.time,
          key: const ValueKey('lock-time'),
          style: DashText.value(56),
        ),
        const SizedBox(width: 24),
        // The charger's line takes the date's place while there is one.
        Flexible(
          child: v.charge != null
              ? Text(
                  v.charge!,
                  key: const ValueKey('lock-charge-status'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashText.caption(
                    24,
                    color: v.notCharging ? p.warning : p.charging,
                  ),
                )
              : Text(
                  date ?? '',
                  key: const ValueKey('lock-date'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashText.caption(24),
                ),
        ),
        const Spacer(),
        Text(
          v.soc == null ? '—' : '${v.soc}',
          key: const ValueKey('lock-soc'),
          style: DashText.value(48, color: socColor),
        ),
        if (v.tenth != null)
          Text(v.tenth!, style: DashText.value(48, color: socColor)),
        Text('%', style: DashText.caption(24)),
        const SizedBox(width: 32),
        Text(
          v.range == null ? '—' : '${v.range}',
          key: const ValueKey('lock-range'),
          style: DashText.value(48, color: rangeColor),
        ),
        const SizedBox(width: 8),
        Text(
          v.unit,
          key: const ValueKey('lock-range-caption'),
          style: DashText.caption(
            24,
            color: levelColor(v.rangeLevel, p, p.ash),
          ),
        ),
      ],
    );
  }
}

/// Classic's face: the time and date, then the battery and the range large
/// over ten segments (after Apex's face, in Classic's type and corners),
/// and the charger's line. Drawn from core's [LockView]: the last values
/// seen dimmed until live ones come, no date while the clock is not
/// trusted, never a name.
class _ClassicLockFace extends ConsumerWidget {
  const _ClassicLockFace({this.now});
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(lockViewProvider);
    final p = ref.watch(uiThemeProvider);
    final dateOrder = ref.watch(dateOrderProvider);
    final date = now != null ? formatDate(now!, order: dateOrder) : v.date;
    // No segment bar here: that is Apex's language; Classic keeps the
    // battery as a number, coloured only when it is low.
    final socColor = v.socSeen ? p.ash : levelColor(v.level, p, p.bone);
    final rangeColor = levelColor(v.rangeLevel, p, v.rangeDim ? p.ash : p.bone);
    final chargeColor = v.notCharging ? p.warning : p.charging;
    // Positions inside the face's room (LockStyle.faceRect: x 96, y 88).
    return Stack(
      children: [
        Positioned(
          left: 0,
          top: 42,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The face ends 96 px before the keys: a wide time ("12:59
              // AM") once ended 24 px from them.
              SizedBox(
                width: LockStyle().faceRect.width - 12,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    v.time,
                    key: const ValueKey('lock-time'),
                    style: DashText.speed.copyWith(
                      fontSize: 150,
                      letterSpacing: -4,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // No date while the clock is unknown (the time reads --:--).
              Text(
                date ?? '',
                key: const ValueKey('lock-date'),
                style: DashText.caption(26),
              ),
            ],
          ),
        ),
        Positioned(
          left: 0,
          top: 280,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                v.soc == null ? '—' : '${v.soc}',
                key: const ValueKey('lock-soc'),
                style: DashText.value(72, color: socColor),
              ),
              if (v.tenth != null)
                Text(v.tenth!, style: DashText.value(72, color: socColor)),
              Text('%', style: DashText.caption(30)),
              const SizedBox(width: 40),
              Text(
                v.range == null ? '—' : '${v.range}',
                key: const ValueKey('lock-range'),
                style: DashText.value(72, color: rangeColor),
              ),
              const SizedBox(width: 8),
              Text(
                '${v.unit} ${v.limp ? 'limp' : 'range'}',
                key: const ValueKey('lock-range-caption'),
                style: DashText.caption(
                  26,
                  color: levelColor(v.rangeLevel, p, p.ash),
                ),
              ),
            ],
          ),
        ),
        if (v.charge != null)
          Positioned(
            key: const ValueKey('lock-charge-status'),
            left: 0,
            top: 384,
            child: Row(
              children: [
                Icon(Icons.bolt_rounded, size: 24, color: chargeColor),
                const SizedBox(width: 6),
                Text(
                  v.charge!,
                  style: DashText.caption(22, color: chargeColor),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
