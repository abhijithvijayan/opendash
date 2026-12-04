import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants.dart';
import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../services/analytics_logger.dart';
import '../../state/apps_state.dart';
import '../../state/crash_recovery.dart';
import '../../state/format_settings.dart';
import '../../state/passcode_state.dart';
import '../../state/settings_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/controls/control_panel.dart';
import 'emergency_sheet.dart';
import 'keypad.dart';
import 'lock_kit.dart';
import '../../state/theme_state.dart';
import '../../themes/aura/aura_parts.dart';
import '../../themes/panda/panda_parts.dart';
import '../../themes/engine/theme_api.dart' show LockStyle, levelColor;
import '../../state/active_theme.dart';

export '../../state/format_settings.dart' show formatDate;

/// "4 min 05 s", or "45 s" under a minute.
String formatLockoutCountdown(Duration d) {
  final s = d.inSeconds;
  return s < 60 ? '$s s' : '${s ~/ 60} min ${(s % 60).toString().padLeft(2, '0')} s';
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
  static const keypadRect = Rect.fromLTWH(960 - Keypad.width / 2, LockStyle.keypadTop, Keypad.width, Keypad.height);

  static Rect keypadRectFor(LockStyle style) => style.keypadRect;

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
      _countdown = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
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
          onTouch: rest == null ? null : ref.read(vehicleProvider.notifier).keypadBack,
        ),
      );
    }
    final pass = ref.watch(passcodeProvider);
    final notifier = ref.read(passcodeProvider.notifier);
    // The theme styles the keys and may draw the face beside them; the
    // passcode, its timing and its limits, Emergency and the way out are
    // core's.
    final skin = ref.watch(activeSkinProvider);
    final lockStyle = skin.host.lock;
    final keypadRect = LockedScreen.keypadRectFor(lockStyle);
    final faceRect = lockStyle.faceRect;
    final face = skin.buildLockFace(CoreLockKit(ref.watch(uiThemeProvider), faceRect.size));
    _syncCountdown(pass.lockedOut);

    final dotColor = switch (pass.lastResult) {
      PasscodeResult.success => DashColors.eco,
      PasscodeResult.failure => DashColors.critical,
      _ => lockStyle.accent?.of(DashColors.current) ?? DashColors.parked,
    };

    return Stack(
      children: [
        if (skin.id == 'aura')
          Positioned.fill(
            child: AuraBackgroundLayer(
              palette: ref.watch(uiThemeProvider),
              forLockScreen: true,
            ),
          ),
        if (skin.id == 'aura')
          Positioned(
            left: keypadRect.left - 24,
            top: 40,
            width: keypadRect.width + 48,
            height: keypadRect.bottom - 20,
            child: AuraGlassCard(
              palette: ref.watch(uiThemeProvider),
              forLockScreen: true,
              matchPalettePolarity: true,
              radius: 28,
              padding: EdgeInsets.zero,
              child: const SizedBox.expand(),
            ),
          ),
        if (skin.id == 'panda')
          Positioned.fill(
            child: PandaBackgroundLayer(
              palette: ref.watch(uiThemeProvider),
              forLockScreen: true,
            ),
          ),
        if (skin.id == 'panda')
          Positioned(
            left: keypadRect.left - 24,
            top: 40,
            width: keypadRect.width + 48,
            height: keypadRect.bottom - 20,
            child: AuraGlassCard(
              palette: ref.watch(uiThemeProvider),
              matchPalettePolarity: true,
              radius: 28,
              padding: EdgeInsets.zero,
              borderColor: const Color(0xFF4ADE80).withValues(alpha: 0.45),
              child: const SizedBox.expand(),
            ),
          ),
        if (face != null)
          Positioned.fromRect(rect: faceRect, child: KeyedSubtree(key: const ValueKey('lock-face'), child: face))
        else
          Positioned.fromRect(rect: faceRect, child: _ClassicLockFace(now: widget.now)),
        // Emergency is a safety action: a 112 px target whatever is drawn,
        // on every lock screen, under no theme's face.
        Positioned(
          left: lockStyle.faceLeft,
          top: LockStyle.faceBottom,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                key: const ValueKey('lock-emergency'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _emergency = true),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: DashTouch.critical),
                  child: SizedBox(
                    height: DashTouch.critical,
                    child: Center(widthFactor: 1, child: _EmergencyFace(lockStyle)),
                  ),
                ),
              ),
              _StockWayOut(lockStyle),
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
                    child: Text(
                      'Too many attempts. Try again in ${formatLockoutCountdown(pass.lockoutRemaining(DateTime.now()))}.',
                      style: DashText.value(22, color: DashColors.critical),
                    ),
                  )
                : PinDots(
                    filled: pass.enteredDigits.length,
                    shakeTrigger: pass.failures,
                    color: dotColor,
                    slanted: lockStyle.slantedSlots,
                  ),
          ),
        ),
        Positioned(left: keypadRect.center.dx - 200, width: 400, top: 52, height: 28, child: const _NotConnectedNote()),
        Positioned(
          left: keypadRect.center.dx - 200,
          width: 400,
          top: 132,
          height: 26,
          child: _WrongPinHint(
            failures: pass.failures,
            attemptsLeft: pass.attemptsRemaining,
            lockedOut: pass.lockedOut,
          ),
        ),
        Positioned(
          left: keypadRect.left,
          top: keypadRect.top,
          child: Keypad(
            style: lockStyle,
            enabled: !pass.lockedOut && pass.lastResult != PasscodeResult.success,
            onDigit: notifier.enterDigit,
            onDelete: notifier.deleteDigit,
          ),
        ),
        Positioned(
          left: 1168,
          top: 662,
          child: ControlButton(
            key: const ValueKey('lock-brightness'),
            size: DashTouch.min,
            active: false,
            activeColor: DashColors.warning,
            onTap: ref.read(brightnessProvider.notifier).cyclePreset,
            child: SunIcon(color: DashColors.ash, size: 28),
          ),
        ),
        Positioned(
          left: 24,
          bottom: 16,
          child: Text(
            'v$appVersion',
            key: const ValueKey('lock-version'),
            style: DashText.caption(18, color: DashColors.ash.withValues(alpha: 0.3)),
          ),
        ),
        if (_emergency)
          Positioned.fill(
            child: EmergencySheet(onClose: () => setState(() => _emergency = false)),
          ),
      ],
    );
  }
}

/// "Wrong passcode" under the dots for a moment after each failure, with
/// the remaining attempts once they run low.
class _WrongPinHint extends StatefulWidget {
  const _WrongPinHint({required this.failures, required this.attemptsLeft, required this.lockedOut});
  final int failures;
  final int attemptsLeft;
  final bool lockedOut;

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
    if (widget.failures != old.failures && widget.failures > 0 && !widget.lockedOut) {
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
    final text = n <= 3 ? 'Wrong passcode ($n ${n == 1 ? 'attempt' : 'attempts'} left)' : 'Wrong passcode';
    return AnimatedOpacity(
      opacity: _visible && !widget.lockedOut ? 1 : 0,
      duration: DashMotion.fast,
      child: Text(
        text,
        key: const ValueKey('wrong-pin-hint'),
        style: DashText.caption(18, color: DashColors.critical),
        textAlign: TextAlign.center,
      ),
    );
  }
}

/// "Stock Dashboard" beside Emergency, only while OpenDash cannot unlock
/// the scooter: the vehicle service is not connected, or the last passcode
/// got no answer. A rider once stood at this screen for the
/// length of an outage with the right passcode and no way anywhere else.
/// It is not there in normal use, so the scooter's finder is offered
/// nothing more than Emergency; and it is not inside the Emergency sheet,
/// which is the finder's.
class _StockWayOut extends ConsumerWidget {
  const _StockWayOut(this.style);
  final LockStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connected = ref.watch(vehicleProvider.select((v) => v.hhmisConnected));
    final missing = ref.watch(stockMissingProvider);
    return ValueListenableBuilder<bool>(
      valueListenable: ref.read(vehicleProvider.notifier).passcodeUnanswered,
      builder: (context, unanswered, _) {
        if (connected && !unanswered) return const SizedBox.shrink();
        // Removed or turned off on this scooter: why there is no way out.
        if (missing != null) {
          return Padding(
            padding: const EdgeInsets.only(left: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Text(StockMissing.text(missing), key: const ValueKey('lock-stock-missing'), style: DashText.caption(18)),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                key: const ValueKey('lock-stock'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  uiTap('lock-stock', {'connected': connected, 'unanswered': unanswered});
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
                    border: Border.all(color: DashColors.slate, width: style.filledButtons ? 2 : 1.5),
                    borderRadius: BorderRadius.circular(style.buttonRadius ?? DashRadius.button),
                  ),
                  alignment: Alignment.center,
                  child: Text(_lockLabel(style, 'Stock Dashboard'), style: _lockButtonText(style, DashColors.bone)),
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

String _lockLabel(LockStyle style, String label) => style.upperCase ? label.toUpperCase() : label;

TextStyle _lockButtonText(LockStyle style, Color color) => style.fontFamily == null
    ? DashText.value(20, color: color)
    : DashText.value(26, color: color)
        .copyWith(fontFamily: style.fontFamily, fontVariations: const [], fontWeight: FontWeight.w600, letterSpacing: 2);

/// What Emergency draws, in the theme's look; the target around it is core's.
class _EmergencyFace extends StatelessWidget {
  const _EmergencyFace(this.style);
  final LockStyle style;

  @override
  Widget build(BuildContext context) {
    final filled = style.filledButtons;
    return Container(
      height: style.emergencyHeight,
      padding: EdgeInsets.symmetric(horizontal: filled ? 28 : 24),
      decoration: BoxDecoration(
        color: filled ? DashColors.inkLift : null,
        border: Border.all(color: filled ? DashColors.critical : DashColors.critical.withValues(alpha: 0.8), width: filled ? 2 : 1.5),
        borderRadius: BorderRadius.circular(style.buttonRadius ?? DashRadius.button),
      ),
      alignment: Alignment.center,
      child: filled
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.emergency_rounded, size: 26, color: DashColors.critical),
                const SizedBox(width: 10),
                Text(_lockLabel(style, 'Emergency'), style: _lockButtonText(style, DashColors.critical)),
              ],
            )
          : Text(_lockLabel(style, 'Emergency'), style: _lockButtonText(style, DashColors.critical)),
    );
  }
}

/// Above the dots while the vehicle service is not connected: a passcode
/// cannot be checked then, and the screen should say so before six digits
/// are typed into it.
class _NotConnectedNote extends ConsumerWidget {
  const _NotConnectedNote();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(vehicleProvider.select((v) => v.hhmisConnected))) return const SizedBox.shrink();
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          "Can't reach the scooter. Still trying…",
          key: const ValueKey('lock-not-connected'),
          style: DashText.caption(18, color: DashColors.warning),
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
            opacity: widget.rest != null ? 1 : _hint ? 0.6 : 0,
            duration: const Duration(milliseconds: 300),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Fixed greys: the black does not follow the theme, so neither can the text.
                Text(
                  widget.rest == LockRest.chargeDone ? 'Charging finished · the scooter is resting' : 'The scooter is asleep',
                  style: DashText.caption(26, color: const Color(0xFFD9D9D9)),
                ),
                const SizedBox(height: 10),
                Text(
                  widget.onTouch == null ? 'Wake it, then enter your passcode' : 'Wake it, or touch to enter your passcode',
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
                  child: Text(v.time, key: const ValueKey('lock-time'), style: DashText.speed.copyWith(fontSize: 150, letterSpacing: -4)),
                ),
              ),
              const SizedBox(height: 10),
              // No date while the clock is unknown (the time reads --:--).
              Text(date ?? '', key: const ValueKey('lock-date'), style: DashText.caption(26)),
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
              Text(v.soc == null ? '—' : '${v.soc}', key: const ValueKey('lock-soc'), style: DashText.value(72, color: socColor)),
              Text('%', style: DashText.caption(30)),
              const SizedBox(width: 40),
              Text(v.range == null ? '—' : '${v.range}', key: const ValueKey('lock-range'), style: DashText.value(72, color: rangeColor)),
              const SizedBox(width: 8),
              Text(
                '${v.unit} ${v.limp ? 'limp' : 'range'}',
                key: const ValueKey('lock-range-caption'),
                style: DashText.caption(26, color: levelColor(v.rangeLevel, p, p.ash)),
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
                Text(v.charge!, style: DashText.caption(22, color: chargeColor)),
              ],
            ),
          ),
      ],
    );
  }
}
