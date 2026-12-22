import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import 'riding_lockout.dart';
import 'riding_settings.dart';
import 'toast_state.dart';

/// `BBWRange`, as the 7.1.30 dashboard names its four buttons.
const brakeByWireLabels = ['Off', 'Low', 'Medium', 'High'];

/// The line under each strength, with the range gains the scooter's
/// software gives (`SettingsInfoManager.set*BBWText`).
String brakeByWireDescription(int strength, ({int low, int medium, int high}) gains) => switch (strength) {
      1 => 'Light motor braking, up to ${gains.low}% more range',
      2 => 'Medium motor braking, up to ${gains.medium}% more range',
      3 => 'Strongest motor braking, up to ${gains.high}% more range',
      _ => 'No motor braking, no extra range',
    };

final brakeByWireProvider = NotifierProvider<BrakeByWire, int?>(BrakeByWire.new);

/// Gen 3's brake-by-wire strength picker. Its state is the strength sent
/// and not yet answered: stock shows the pick loading until HVSM answers,
/// and takes no other pick meanwhile.
class BrakeByWire extends Notifier<int?> {
  @override
  int? build() => null;

  /// Stock `ACTION_BBWSTRENGTH_SELECTED`. Not while a regen pick waits (stock
  /// hides the row then), nor off PARK, where stock does not show it.
  Future<void> select(int strength) async {
    final v = ref.read(vehicleProvider);
    if (state != null || strength == v.bbwStrength || ref.read(ridingSettingsProvider).regenPending != null) return;
    if (v.vehicleState != VehicleState.parked) return;
    uiTap('riding-brakeByWire', {'strength': strength});
    if (refuseUnlessParkedForSettings(ref, v, 'brake_by_wire')) return;
    logSettingsChange('riding.brakeByWire', v.bbwStrength, strength);
    state = strength;
    final ok = await ref.read(vehicleProvider.notifier).setBrakeByWire(strength);
    if (!ref.mounted) return;
    state = null;
    final toast = ref.read(toastProvider.notifier);
    switch (ok) {
      // `REGEN_*_PROFILE_SUCCESS` / `_FAILURE`, as `showBBWPopUp` picks them.
      case true:
        toast.show('Brake by wire set to ${brakeByWireLabels[strength]}', type: ToastType.success);
      case false:
        toast.show("Couldn't set brake by wire. Try again", type: ToastType.warning);
      case null:
        toast.show('Scooter did not confirm brake by wire', type: ToastType.warning);
    }
  }
}
