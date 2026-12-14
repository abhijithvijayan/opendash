import '../models/scooter_model.dart';
import 'hhmis_mapping.dart' show accidentEmergencyWindowCommand, customRideModeName;

/// How one generation of the stock software says things, where it differs
/// from the one OpenDash was built on.
///
/// The rest of the app speaks 4.6.14: [VehicleData], the event mapping in
/// `hhmis_mapping.dart` and every screen. A generation that sends a value
/// in another unit or shape gets a subclass here, and [normalise] turns
/// what it sends into what 4.6.14 would have sent before anything reads
/// it. So nothing outside this file asks which software the scooter runs.
///
/// Not here: which commands and events exist and their numbers (read from
/// the scooter's own service, `StockIdentity`), and what the scooter is
/// fitted with (`ScooterCapabilities`, which asks [ignores]).
class StockProfile {
  const StockProfile();

  /// The profile for [software]; 4.6.14's while it is not known yet, and
  /// for a version that cannot be read.
  static StockProfile of(StockIdentity? software) {
    final major = int.tryParse((software?.version ?? '').split('.').first) ?? 0;
    if (major >= 7) return const Service7Profile();
    return major >= 5 ? const MoveOs5Profile() : const StockProfile();
  }

  /// For the log.
  String get name => 'moveOs4';

  /// The MoveOS a rider would name: a Gen 3's service 7.x is MoveOS 5.
  int get moveOs => 4;

  /// The `INT_BOOST_HYPER_CHARGE_STATUS` values, as this software sends
  /// them, at which its dashboard asks the profile service whether the
  /// session may be paid for: boost and hyper (4.6.14
  /// `BatteryInfoManager.setHyperChargeStatus`).
  Set<int> get paidChargerStates => const {1, 2};

  /// Whether leaving a paid-charger state clears the due status only at the
  /// fourth report in a row (4.6.14 `fl >= 3`) rather than at each one.
  bool get duesClearWaitsForZeros => true;

  /// Whether the dashboard acts on the hypercharge limit only at a full
  /// pack with the limit at 100 (5.0.x `triggerSetLimit`), rather than at
  /// whatever limit is set (4.6.14 and 7.1.30 `onBatterySocChanged`).
  bool get limitActsOnlyAtFull => false;

  /// Rewrites one batch of events from the stock service, in place, into
  /// what 4.6.14 sends.
  void normalise(Map<Object?, Object?> delta) {}

  /// A command this software still lists but does nothing with: a control
  /// that would send it is not offered.
  bool ignores(String cmd) => false;

  /// MoveOS 5's commands with no 4.6.14 counterpart, by stock name; null
  /// where the software has none. The custom mode's name
  /// (`setCustomRideModeName`), and the tyre pressure alert switch and the
  /// estimate handed back for the profile (`setTPMSToggleState` /
  /// `setTPMSValue`).
  String? get customRideNameCommand => null;

  /// The list this software's dashboard reads from `tech_pack_config.json`
  /// (`TechPackConfigManager`): 4.6.14 and 7.1.30 read `featureList` and
  /// only draw badges from it; 5.0.x reads `featureListV2` and hides the
  /// custom ride mode when DIY_MODE is disabled.
  static const techPackListV1 = 'featureList';
  static const techPackListV2 = 'featureListV2';
  String get techPackFeatureList => techPackListV1;

  /// Where this software's dashboard finds `som_application_config.json`
  /// (`COTAConfigurationManager.readSOMConfig`), data copy first.
  List<String> get somApplicationConfigPaths =>
      const ['/data/ola/config/som_application_config.json', '/vendor/etc/config/som_application_config.json'];

  /// Where this software's updater (HOTA) reads its download and install
  /// charge thresholds, data copy first (`OTAM_SERVICES_CONFIG_DATA_OLA` /
  /// `_VENDOR_ETC` in ota 4.6.5, 5.0.1 and 5.0.3). The firmware block
  /// edits the first (`firmware_block.dart`).
  List<String> get somServiceConfigPaths =>
      const ['/data/ola/config/som_service_config.json', '/vendor/etc/config/som_service_config.json'];

  /// Whether this software's dashboard puts regen back to Default when the
  /// scooter withdraws the levels (INT_TECH_PACH_REGEN not 1): 4.6.14 and
  /// 7.1.30 do; 5.0.x holds them available whatever it says.
  bool get obeysTechPackRegen => true;
  String? get tpmsToggleCommand => null;
  String? get tpmsValueCommand => null;

  /// The smart park switch. 5.0.x's service takes SMART_PARK_TOGGLE but its
  /// dashboard never sends it; 7.1.30's does (`ACTION_SMARTPARK_TOGGLE`).
  String? get smartParkCommand => null;

  /// Vehicle commands (app numbering) this software's dashboard answers
  /// with a screen of its own and no notice.
  Set<int> get screenOnlyCommands => const {};

  /// The command that carries the rider's custom ride mode, which the
  /// stock dashboard resends at every owner unlock; none before MoveOS 5.
  String? get customRideCommand => null;

  /// What this software's dashboard lets a rider of scooter model
  /// [vehicleType] (`INT_PROFILE_VEHICLE_TYPE`) set in the custom mode;
  /// null where it has no table for that model, or no custom mode.
  CustomRideLimits? customRideLimits(int? vehicleType) => null;

  /// Whether this software's dashboard tells the vehicle the rider's
  /// "start in this mode" choice. 5.0.2 writes a fixed 0 in its place.
  bool get customRideSendsDefault => false;

  /// Whether this software's dashboard runs the rider's Emergency SOS
  /// after an accident (HPMS `getEmergencySOSSetting`, a 10 s countdown,
  /// `sendSOSToContacts`). 4.6.14 has none.
  bool get emergencySos => false;

  /// Whether this software's dashboard shows HYPER for scooter model
  /// [vehicleType]. 4.6.14 and 5.0.x leave it to their Kanzi scene.
  bool showsHyper(int? vehicleType) => true;

  /// The command that sets Gen 3's brake-by-wire strength; none before
  /// service 7.
  String? get brakeByWireCommand => null;

  /// How many brake-by-wire strengths this software's dashboard offers
  /// (`REGEN_BBW_UPDATE` 0 to one less); 0 where it has none.
  int get brakeByWireLevels => 0;

  /// What Settings calls the version Android reports for the scooter's
  /// software (`_moveOs`).
  String get osVersionLabel => 'MoveOS';
}

/// The limits the stock dashboard holds the custom ride mode to. Nothing
/// under the dashboard checks a value: the service parses the four numbers
/// and the vehicle-state service writes them to the motor controller as
/// they come (`VehicleStateController.setCustomMode`, 7.1.12), so whatever
/// sends them has to keep to the dashboard's own rules.
class CustomRideLimits {
  const CustomRideLimits(this.topSpeedAtPower);

  /// The highest top speed the dashboard allows at each power setting.
  final Map<int, int> topSpeedAtPower;

  /// 30 to 100 in tens: the keys of every table, and what the vehicle-state
  /// service computes torque from (`(power - 30) / 10`).
  static const powers = [30, 40, 50, 60, 70, 80, 90, 100];

  /// `formulateRegenSettingData`: off, highway, default, city.
  static const regens = [0, 1, 2, 3];

  /// The three throttle curves the vehicle-state service has
  /// (`AppConstants.torquePercentage`, gentlest first; 2 is the default).
  /// It takes 3 to 9 too, and writes a curve of zeroes for them.
  static const throttles = [0, 1, 2];

  /// The dashboard shows top speed in fives, and the vehicle-state service
  /// has a motor limit for each multiple of five only: for anything else
  /// it falls back to one figure that on most models is no limit at all.
  static const speedStep = 5;

  /// Where every model's top-speed scale starts on the stock dashboard
  /// (`RangeConcept.MinimumValue` 40 on each `SlideVariant*` slider in the
  /// 5.0.2, 5.0.4 and 7.1.30 kzb; Java rounds anything under 50 down to a
  /// five). Under every cap in every table.
  static const minTopSpeed = 40;

  int maxTopSpeed(int power) => topSpeedAtPower[power] ?? minTopSpeed;

  /// The model's top speed at full power: the end of the stock dashboard's
  /// fixed top-speed scale for that model.
  int get highestTopSpeed => topSpeedAtPower.values.fold(minTopSpeed, (a, b) => b > a ? b : a);

  /// Whether the dashboard itself could have sent this pair.
  bool allows({required int power, required int topSpeed}) =>
      topSpeedAtPower.containsKey(power) &&
      topSpeed >= minTopSpeed &&
      topSpeed <= maxTopSpeed(power) &&
      topSpeed % speedStep == 0;
}

/// MoveOS 5 (service 5.0.2, read from its smali against 4.6.14).
class MoveOs5Profile extends StockProfile {
  const MoveOs5Profile();

  /// `Accident_Detected` and `ACCIDENT_EMERGENCY_WINDOW`, in the app's
  /// numbering of vehicle commands (`StockFixtures.APP_VEHICLE_COMMANDS`).
  static const accidentCommands = {152, accidentEmergencyWindowCommand};

  /// The drive-mode words 5.0.2 `VehicleManager.setDriveMode` sends for a
  /// stock mode or state.
  static const stockDriveModes = {'ECO', 'NORMAL', 'SPORT', 'HYPER', 'REVERSE', 'PARKED', 'SNA', 'EASY PARK'};

  /// `Constants.SC_ON`: the ordinary charger, which 4.6.14 sends as 0.
  static const slowChargerOn = 3;

  @override
  String get name => 'moveOs5';

  @override
  int get moveOs => 5;

  /// The ordinary charger too (5.0.2 `ChargingPaymentInfoManager.
  /// setChargingStatus`, 7.1.30 `BatteryInfoManager`).
  @override
  Set<int> get paidChargerStates => const {1, 2, slowChargerOn};

  @override
  bool get duesClearWaitsForZeros => false;

  @override
  bool get limitActsOnlyAtFull => true;

  @override
  bool get emergencySos => true;

  @override
  void normalise(Map<Object?, Object?> delta) {
    // Whole rpm, where 4.6.14 `VehicleManager.setMotorRpm` sends hundreds
    // (`div-int/lit8 0x64`, gone in 5.0.2). A MoveOS 5
    // scooter at 0 km/h sent 17: read as hundreds it showed 1,700 rpm and
    // put a stopped scooter past the speed check's tolerance.
    final rpm = delta['INT_VEHICLE_MOTOR_RPM'];
    if (rpm is num) delta['INT_VEHICLE_MOTOR_RPM'] = rpm ~/ 100;

    // 5.0.2 no longer sends `BOOL_ACCIDENT_SEVERITY_STAT` (its
    // `onAccidentSeverityStatus` only logs); an accident arrives only as a
    // vehicle command. Raised as the key 4.6.14 sends, and lowered by any
    // other command, so a later accident counts as a new one.
    final command = delta['INT_VEHICLE_COMMAND'];
    if (command is int) delta['BOOL_ACCIDENT_SEVERITY_STAT'] = accidentCommands.contains(command);

    final charger = delta['INT_BOOST_HYPER_CHARGE_STATUS'];
    if (charger == slowChargerOn) delta['INT_BOOST_HYPER_CHARGE_STATUS'] = 0;

    // The custom ride mode's drive mode is the name the rider gave it
    // (`VehicleManager.setDriveMode`, `DriveModes.CUSTOM`). Any word that
    // is not a stock mode is that name; the name itself comes in its own
    // event, so it goes no further than this.
    final mode = delta['STR_VEHICLE_DRIVE_MODE'];
    if (mode is String && !stockDriveModes.contains(mode.toUpperCase())) {
      delta['STR_VEHICLE_DRIVE_MODE'] = customRideModeName;
    }

    // 5.0.2 and 5.0.4 `TechPackInfoManager` hold regen available (1)
    // whatever the service reports; 4.6.14 and 7.1.30 obey it.
    if (!obeysTechPackRegen && delta.containsKey('INT_TECH_PACH_REGEN')) {
      delta['INT_TECH_PACH_REGEN'] = 1;
    }

    // The service sets the power-boost light only from the VCU's drive
    // mode and leaves it at a stop; the 5.0.2 dashboard clears it at speed
    // 0 and on PARK.
    if (delta['INT_VEHICLE_SPEED'] == 0 || delta['STR_VEHICLE_DRIVE_MODE'] == 'PARKED') {
      delta['BOOL_VEHICLE_ADAPTIVE_POWER_BOOST_STATUS'] = false;
    }
  }

  @override
  bool get obeysTechPackRegen => false;

  /// `handleAccidentScreen` only; 4.6.14 also shows a 3 s line for 152.
  @override
  Set<int> get screenOnlyCommands => accidentCommands;

  @override
  String? get customRideCommand => 'CUSTOM_RIDE_DATA';

  // `SettingsInfoManager` 5.0.2, the four `powerSpeedTable…` maps and
  // `updateRangeTableBasedOnVariant`: S1 (1, 2), S1 Pro (3), S1 Air (5),
  // S1 Pro Gen 2 (6). Any other model gets no table there, and no editor
  // here. They are the dashboard's numbers, per model, and cannot be read
  // from the scooter: `research/audits/cross-generation.md`.
  static const _s1 = CustomRideLimits({100: 95, 90: 85, 80: 80, 70: 75, 60: 70, 50: 65, 40: 60, 30: 50});
  static const _s1Air = CustomRideLimits({100: 90, 90: 85, 80: 80, 70: 75, 60: 70, 50: 65, 40: 60, 30: 50});
  static const _s1Pro = CustomRideLimits({100: 115, 90: 110, 80: 100, 70: 90, 60: 80, 50: 70, 40: 65, 30: 60});
  static const _s1ProGen2 = CustomRideLimits({100: 120, 90: 110, 80: 100, 70: 90, 60: 80, 50: 70, 40: 65, 30: 60});

  @override
  CustomRideLimits? customRideLimits(int? vehicleType) => switch (vehicleType) {
        1 || 2 => _s1,
        3 => _s1Pro,
        5 => _s1Air,
        6 => _s1ProGen2,
        _ => null,
      };

  /// 5.0.2 dropped the handler, the echo and the profile push of the power
  /// boost toggle (`IClientServiceInterfaceBuilder` case 47 is gone).
  @override
  bool ignores(String cmd) => cmd == 'ADAPTIVE_POWERBOOST_TOGGLE';

  @override
  String? get customRideNameCommand => 'CUSTOM_RIDE_MODE_NAME';

  @override
  String get techPackFeatureList => StockProfile.techPackListV2;

  @override
  String? get tpmsToggleCommand => 'TPMS_TOGGLE';

  @override
  String? get tpmsValueCommand => 'TPMS_VALUE';
}

/// Service 7.x, MoveOS 5 as an S1 Pro Gen 3 runs it (7.1.30, read
/// from its smali against 5.0.2). Everything [MoveOs5Profile]
/// rewrites is the same there; two things are not.
class Service7Profile extends MoveOs5Profile {
  const Service7Profile();

  @override
  String get name => 'service7';

  /// `BBWRange` OFF, LOW, MEDIUM, HIGH: what HVSM `setBrakeByWireData`
  /// writes to the motor controller, which checks nothing itself.
  @override
  int get brakeByWireLevels => 4;

  @override
  String? get brakeByWireCommand => 'REGEN_BBW_UPDATE';

  @override
  bool get obeysTechPackRegen => true;

  @override
  bool get limitActsOnlyAtFull => false;

  @override
  void normalise(Map<Object?, Object?> delta) {
    super.normalise(delta);
    // 4.6.14 and 5.0.2 `SettingsServerConnection.setChimeVolume` /
    // `setMotorVolume` halve the 0-14 they are sent and echo 0-7; 7.1.30
    // keeps it whole (chime 14 becomes 15) and echoes that. What goes out
    // stays 0-14: the 7.1.30 dashboard sends its slider's 0-14 as 5.0.2's
    // does (`SettingsInfoManager` cases 2, 10, 16), and the service's
    // 14 -> 15 is there for it.
    for (final key in const ['_chimeVolume', '_motorVolume']) {
      final level = delta[key];
      if (level is int) delta[key] = (level / 2).round().clamp(0, 7);
    }
  }

  // `SettingsInfoManager` 7.1.30: the S1 and S1 Air tables are 5.0.2's;
  // the two Pro tables end 60, 50 where 5.0.2 has 65, 60; Gen 3 is new
  // (24 uses the S1 Pro table, 25 and 26 their own).
  static const _s1Pro = CustomRideLimits({100: 115, 90: 110, 80: 100, 70: 90, 60: 80, 50: 70, 40: 60, 30: 50});
  static const _s1ProGen2 = CustomRideLimits({100: 120, 90: 110, 80: 100, 70: 90, 60: 80, 50: 70, 40: 60, 30: 50});
  static const _s1ProGen3 = CustomRideLimits({100: 125, 90: 110, 80: 100, 70: 90, 60: 80, 50: 70, 40: 60, 30: 50});

  @override
  CustomRideLimits? customRideLimits(int? vehicleType) => switch (vehicleType) {
        3 || 24 => _s1Pro,
        6 => _s1ProGen2,
        25 || 26 => _s1ProGen3,
        _ => super.customRideLimits(vehicleType),
      };

  /// 7.1.30 `HMIServerConnectionSingle.onCustomRideModeUpdate` writes the
  /// rider's choice; 5.0.2 writes a literal 0.
  @override
  bool get customRideSendsDefault => true;

  /// 7.1.30 `VehicleInfoManager.onVehicleTypeRecieved` shows HYPER only
  /// for these models, once the model is known.
  @override
  bool showsHyper(int? vehicleType) => vehicleType == null || const {3, 6, 25, 26}.contains(vehicleType);

  /// A Gen 3 sold as MoveOS 5 reports 7.1.16 or 7.1.7 there (logs read
  /// 2026-11-29): its own build number, not a MoveOS version.
  @override
  String get osVersionLabel => 'Software';

  /// 7.1.30 handles the power boost toggle again, as 4.6.14 did
  /// (`IClientServiceInterfaceBuilder` case 49, `BOOL_APB_TOGGLE_STAT`).
  @override
  bool ignores(String cmd) => false;

  @override
  String? get smartParkCommand => 'SMART_PARK_TOGGLE';

  @override
  List<String> get somApplicationConfigPaths =>
      const ['/data/vendor/ola/config/som_application_config.json', '/vendor/etc/ola/config/som_application_config.json'];

  /// ota 7.1.9 (Gen 3): under /data/vendor, and the /data copy does not
  /// exist until Ola writes one.
  @override
  List<String> get somServiceConfigPaths =>
      const ['/data/vendor/ola/config/som_service_config.json', '/vendor/etc/ola/config/som_service_config.json'];

  // 7.1.30's tech-pack classes are 4.6.14's.
  @override
  String get techPackFeatureList => StockProfile.techPackListV1;
}
