import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/scooter_model.dart';
import '../providers/mock_provider.dart';
import '../providers/stock_profile.dart';
import '../providers/vehicle_provider.dart';
import 'diagnostics_absent.dart';
import 'tech_pack.dart';
import 'riding_settings.dart';

/// What the scooter in front of the app has: the one place a screen or a
/// sender asks. It joins the two things that decide it, which arrive
/// separately and mean different things:
///
/// - what the scooter's software can be told ([software]: the commands its
///   stock service has, read from that service);
/// - what the scooter says it is fitted with ([available]: the
///   `*_FEATURE_AVAILABLE` events).
///
/// Unknown counts as "has it" on both: the software is not known for the
/// first moments of a start and never in the mock, and the scooter sends
/// each availability flag only when it changes.
class ScooterCapabilities {
  const ScooterCapabilities({
    this.software,
    this.available = const {},
    this.vehicleType,
    this.diagnosticsAbsent = const {},
    this.techPack = TechPack.unread,
    this.tpmsConfig,
  });

  final StockIdentity? software;

  /// `VehicleData.featureAvailable`.
  final Map<String, bool> available;
  final int? vehicleType;

  /// `diagnostics_server` methods this software answered UNIMPLEMENTED.
  final Set<String> diagnosticsAbsent;

  /// `tech_pack_config.json` as this software's dashboard acts on it
  /// (`techPackProvider`); unread allows everything.
  final TechPack techPack;

  /// `som_application_config.json`'s tyre pressure switch; null undecided.
  final bool? tpmsConfig;

  /// 5.0.x hides the custom ride mode when the tech pack has DIY_MODE off
  /// (`SettingsInfoManager.sendCustomRideBasedOnProfile`, after the data
  /// has gone to the vehicle service, which it still does).
  bool get diyMode => techPack.allows('DIY_MODE');

  /// Whether the scooter's `diagnostics_server` has [method]
  /// ([DiagMethod]); unknown counts as yes, as for [sends].
  bool diagnostics(String method) => !diagnosticsAbsent.contains(method);

  /// Whether the scooter's software has the stock command [cmd] and acts
  /// on it (`StockProfile.ignores`).
  bool sends(String cmd) =>
      software == null || (software!.commands.contains(cmd) && !StockProfile.of(software).ignores(cmd));

  /// Whether the scooter says it is fitted with [key] (a
  /// `RidingFeature.name`, `hazard` or `regen`).
  bool fitted(String key) =>
      // This VCU reports the smart headlight as absent yet acts on its trigger (seen in a ride log).
      // TODO(smart-headlight-available): overridden on the strength of one ride log from one scooter.
      // Another scooter may really lack it; drop the override once the flag's meaning is read from the stock service.
      key == 'smartHeadlight' || (available[key] ?? true);

  /// A riding feature can be switched on: fitted, and its command exists.
  /// One with no command of its own (kept in the app) only has to be fitted.
  bool feature(RidingFeature f) {
    if (f == RidingFeature.smartPark) {
      final cmd = StockProfile.of(software).smartParkCommand;
      return fitted(f.name) && (software == null || (cmd != null && sends(cmd)));
    }
    final cmd = HhmisCmd.features[f];
    return fitted(f.name) && (cmd == null || sends(cmd));
  }

  bool get hazard => fitted('hazard') && sends(HhmisCmd.hazardToggle);

  /// Regen modes other than the default.
  bool get regenModes => fitted('regen') && sends(HhmisCmd.regenSettingsUpdate);

  /// Gen 3's brake-by-wire strength, a write to the motor controller:
  /// only on software known to have the command and whose profile knows
  /// its values, never while the software is unknown.
  bool get brakeByWire {
    final cmd = StockProfile.of(software).brakeByWireCommand;
    return software != null && cmd != null && StockProfile.of(software).brakeByWireLevels > 0 && sends(cmd);
  }

  /// The rider's own ride mode (DIY, My Mode): software whose profile has
  /// its command (MoveOS 5 and later) and lists it.
  bool get customRide {
    if (software == null) return true;
    final cmd = StockProfile.of(software).customRideCommand;
    return cmd != null && sends(cmd);
  }

  /// The drive modes offered, top to bottom: HYPER only where this
  /// software's dashboard shows it for this model ([StockProfile.showsHyper]).
  /// MoveOS 5's tyre pressure estimate and its alert switch.
  bool get tpms {
    final cmd = StockProfile.of(software).tpmsToggleCommand;
    return tpmsConfig != false && (software == null || (cmd != null && sends(cmd)));
  }

  bool get hyper => StockProfile.of(software).showsHyper(vehicleType);

  /// The rider answers a low-battery deration with "Got it" (MoveOS 5).
  bool get lowBatteryAck => HhmisCmd.derationAcks.values.any(sends);

  /// The rider's Emergency SOS runs after an accident (MoveOS 5); unknown
  /// software has none, so nothing is sent to the emergency contacts on a
  /// guess.
  bool get emergencySos => software != null && StockProfile.of(software).emergencySos;

  /// The software has the low-speed "park assist" vehicle state (MoveOS 5).
  bool get parkAssist => software?.states.contains('PARK_ASSIST') ?? false;

  /// Whether to set each paired phone's profile priority when Bluetooth is
  /// switched off and on, as the stock 4.6.14 dashboard does. The stock
  /// 5.0.2 dashboard makes no such call anywhere, so MoveOS 5 and later do
  /// not get it. (It used to follow the "checked" flag, which stopped
  /// meaning MoveOS 4 when 5.0.2 and later builds were trusted.)
  bool get setsBluetoothPriorities => StockProfile.of(software) is! MoveOs5Profile;

  @override
  bool operator ==(Object other) =>
      other is ScooterCapabilities &&
      identical(other.software, software) &&
      identical(other.available, available) &&
      identical(other.diagnosticsAbsent, diagnosticsAbsent) &&
      other.vehicleType == vehicleType;

  @override
  int get hashCode => Object.hash(software, available, diagnosticsAbsent, vehicleType);
}

final scooterCapabilitiesProvider = Provider<ScooterCapabilities>((ref) {
  final software = ref.watch(vehicleProvider.notifier).software;
  void changed() => ref.invalidateSelf();
  software.addListener(changed);
  ref.onDispose(() => software.removeListener(changed));
  final (available, type) = ref.watch(vehicleProvider.select((v) => (v.featureAvailable, v.vehicleType)));
  return ScooterCapabilities(
    software: software.value,
    available: available,
    vehicleType: type,
    diagnosticsAbsent: ref.watch(diagnosticsAbsentProvider),
    techPack: ref.watch(techPackProvider),
    tpmsConfig: ref.watch(somTpmsProvider),
  );
});
