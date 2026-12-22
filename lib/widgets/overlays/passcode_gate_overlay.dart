import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../screens/locked/keypad.dart';
import '../../screens/locked/locked_screen.dart' show formatCountdown;
import '../../screens/settings/widgets.dart' show PrimaryButton;
import '../../state/active_theme.dart';
import '../../state/passcode_gate.dart';
import '../../theme/colors.dart';
import '../../theme/modal.dart';
import '../../theme/typography.dart';
import '../../themes/engine/theme_api.dart' show LockStyle;

/// The lock screen's keypad, in the theme's look and the lock screen's place,
/// over a backdrop that hides the screen it opened from, for actions that
/// need the rider's passcode before they go ahead. The keys are full size
/// (`DashTouch.critical`), as on the lock screen: the gate used to draw them
/// at 0.85, 95 px.
class PasscodeGateOverlay extends ConsumerStatefulWidget {
  const PasscodeGateOverlay({super.key, this.lockStyle});

  /// The standalone recovery shell has no active theme. It passes core's
  /// default keypad look instead of reading the unavailable Classic pack.
  final LockStyle? lockStyle;

  @override
  ConsumerState<PasscodeGateOverlay> createState() => _PasscodeGateOverlayState();
}

class _PasscodeGateOverlayState extends ConsumerState<PasscodeGateOverlay> {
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
    final gate = ref.watch(passcodeGateProvider);
    _syncCountdown(gate.open && gate.lockedOut);
    if (!gate.open) return const SizedBox.shrink();
    final n = ref.read(passcodeGateProvider.notifier);
    final LockStyle style =
        widget.lockStyle ?? ref.watch(activeSkinProvider).host.lock;
    final keys = style.keypadRect;

    // The purpose already asks for the passcode ("Enter passcode to open
    // Android Settings"); a second "Enter your passcode" under it said it
    // again. The line is kept, empty, so the title does not move when a
    // wrong passcode fills it.
    final hint = gate.lockedOut
        ? 'Try again in ${formatCountdown(gate.lockoutRemaining(DateTime.now()))}'
        : gate.failed
            ? 'Wrong passcode'
            : '';
    final hintColor = gate.lockedOut || gate.failed ? DashColors.critical : DashColors.ash;
    final dots = gate.failed ? DashColors.critical : style.accent?.of(DashColors.current) ?? DashColors.parked;

    return Positioned.fill(
      key: const ValueKey('passcode-gate'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: ColoredBox(
          color: DashModal.scrim(),
          child: Stack(
            children: [
              Positioned(
                left: style.faceLeft,
                right: 1280 - keys.left + LockStyle.keypadClearance / 2,
                top: 0,
                bottom: 0,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(gate.purpose, key: const ValueKey('gate-purpose'), style: DashText.title(36)),
                    const SizedBox(height: 12),
                    Text(hint, key: const ValueKey('gate-hint'), style: DashText.caption(24, color: hintColor)),
                    const SizedBox(height: 40),
                    PrimaryButton(
                      'Cancel',
                      key: const ValueKey('gate-cancel'),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        n.cancel();
                      },
                    ),
                  ],
                ),
              ),
              Positioned(
                left: keys.center.dx - 200,
                width: 400,
                top: keys.top - 70,
                height: 40,
                child: Center(
                  child: PinDots(
                    filled: gate.enteredDigits.length,
                    shakeTrigger: gate.failures,
                    color: dots,
                    slanted: style.slantedSlots,
                  ),
                ),
              ),
              Positioned(
                left: keys.left,
                top: keys.top,
                child: Keypad(style: style, enabled: !gate.lockedOut, onDigit: n.enterDigit, onDelete: n.deleteDigit, onClear: n.clearEntry),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
