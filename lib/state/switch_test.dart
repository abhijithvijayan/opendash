import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';

enum SwitchKind {
  horn('Horn'),
  frontBrake('Front brake'),
  rearBrake('Rear brake'),
  leftIndicator('Left indicator'),
  rightIndicator('Right indicator'),
  beam('Beam'),
  driveModeBtn('Mode button'),
  cruise('Cruise');

  const SwitchKind(this.label);
  final String label;

  bool on(LiveInputs i) => switch (this) {
        SwitchKind.horn => i.horn,
        SwitchKind.frontBrake => i.frontBrake,
        SwitchKind.rearBrake => i.rearBrake,
        SwitchKind.leftIndicator => i.leftIndicator,
        SwitchKind.rightIndicator => i.rightIndicator,
        SwitchKind.beam => i.beam,
        SwitchKind.driveModeBtn => i.driveModeBtn,
        SwitchKind.cruise => i.cruise,
      };
}

enum SwitchState { noSignal, pressed, worked, untried }

/// A handlebar switch as the test on the Live page shows it: held now,
/// seen working since the page opened, not tried yet, or nothing heard
/// from the switch clusters at all.
SwitchState switchState(SwitchKind k, LiveInputs? inputs, Set<SwitchKind> worked) {
  if (inputs == null) return SwitchState.noSignal;
  if (k.on(inputs)) return SwitchState.pressed;
  return worked.contains(k) ? SwitchState.worked : SwitchState.untried;
}

/// The switches seen pressed since the Live page last opened.
final switchTestProvider = NotifierProvider<SwitchTestNotifier, Set<SwitchKind>>(SwitchTestNotifier.new);

class SwitchTestNotifier extends Notifier<Set<SwitchKind>> {
  @override
  Set<SwitchKind> build() {
    ref.listen(vehicleProvider.select((v) => v.liveInputs), (_, inputs) {
      if (inputs == null) return;
      final pressed = {for (final k in SwitchKind.values) if (k.on(inputs)) k};
      if (!state.containsAll(pressed)) state = {...state, ...pressed};
    });
    return const {};
  }

  /// A fresh test; a switch held as it starts counts as pressed, so it is
  /// ticked once it is let go.
  void reset({LiveInputs? current}) =>
      state = current == null ? const {} : {for (final k in SwitchKind.values) if (k.on(current)) k};
}
