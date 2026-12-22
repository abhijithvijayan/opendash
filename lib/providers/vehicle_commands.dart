import '../models/vehicle_data.dart';

/// What a `CommandFromVehicle` ordinal (HHMIS `INT_VEHICLE_COMMAND`) does to
/// the dashboard. Derived from stock HHMIC `VehicleInfoManager.
/// handleDerateEvents` and HHMIS `VehicleManager.setVehicleCommand`
/// (decompiled): stock shows one popup at a time, held until the
/// next command or 0, for 3 s, or counting down 5 / 10 / 30 s; HHMIS only
/// plays the chime.
enum CommandEffect {
  /// Performance reduced; sets `deratingActive` until a rerate or LOCK.
  derate,

  /// Performance restored; clears `deratingActive`.
  rerate,

  /// A fault only a restart clears (the VCU sends no clear ordinal).
  fault,

  /// Information only.
  info,
}

class VehicleCommand {
  const VehicleCommand(
    this.effect,
    this.title,
    this.body, {
    this.held = true,
    this.seconds,
    this.countsDown = true,
    AlertPriority? priority,
    this.action,
  }) : priority = priority ??
            (effect == CommandEffect.fault
                ? AlertPriority.critical
                : effect == CommandEffect.derate
                    ? AlertPriority.warning
                    : AlertPriority.info);
  final CommandEffect effect;
  final String title;
  final String body;

  /// Stock holds the popup until the next command; otherwise it times out
  /// after 3 s and is a toast here.
  final bool held;

  /// Stock's `DERATION_BASED_POPUP` with a timer: the notice closes by
  /// itself after this long. With [countsDown] the body ends "in" and the
  /// seconds left are appended, as stock's `NotificationTimer.onTick` does.
  final int? seconds;
  final bool countsDown;

  /// Follows the effect unless given: stock's red / orange icon on a
  /// refusal that is no fault and latches nothing.
  final AlertPriority priority;
  final AlertAction? action;

  VehicleNotice notice(int ordinal, {int? secondsLeft}) => VehicleNotice(
        ordinal,
        title,
        secondsLeft != null && countsDown ? '$body $secondsLeft s' : body,
        priority,
        action: action,
      );
}

/// `INT_HILL_HOLD_STATUS` 4 (stock `onHillHoldActive`: `HILL_HOLD_POPUP`,
/// "Deactivating Hillhold in", 3 s `GenericTimerPopUp`) and the
/// "Handlebar Unlocked" stock shows when the ESCL goes unlock-failed ->
/// unlocked (`showESCLUnlockPopup`). Neither is a `CommandFromVehicle`, so they take
/// ids no ordinal can have and share the one-notice-at-a-time slot.
const hillHoldNoticeId = -1;
const handlebarNoticeId = -2;
const hillHoldReleasing =
    VehicleCommand(CommandEffect.info, 'Hill hold', 'Releasing in', seconds: 3, priority: AlertPriority.warning);
const handlebarPrompt = VehicleCommand(
  CommandEffect.info,
  'Steering unlocked',
  '',
  seconds: 3,
  countsDown: false,
  priority: AlertPriority.info,
);

const _overheated = VehicleCommand(CommandEffect.derate, 'Overheated', 'Give it time to cool');
const _cantSwitch = VehicleCommand(CommandEffect.derate, 'Power reduced', 'Mode locked for now');
const _cantSwitchBrief = VehicleCommand(CommandEffect.derate, 'Power reduced', 'Mode locked for now', held: false);
const _hotToPark = VehicleCommand(CommandEffect.derate, 'Overheating', 'Switching to Park in', seconds: 10);
const _hotToNormal = VehicleCommand(CommandEffect.derate, 'Overheating', 'Switching to Normal in', seconds: 10);
const _toEco = VehicleCommand(CommandEffect.derate, 'Power reduced', 'Switching to Eco in', seconds: 10);
const _sensorToNormal = VehicleCommand(CommandEffect.derate, 'Battery sensor issue', 'Switching to Normal in', seconds: 10);
const _batteryToNormal = VehicleCommand(CommandEffect.derate, 'Battery issue', 'Switching to Normal in', seconds: 10);
const _batteryToPark = VehicleCommand(CommandEffect.fault, 'Battery issue', 'Switching to Park in', seconds: 10);
const _contactService = VehicleCommand(CommandEffect.fault, 'Scooter fault', 'Contact service');
// Stock `showRestartButtonPopUp` (RESTART_POPUP): the popup has a button.
const _restart =
    VehicleCommand(CommandEffect.fault, 'Scooter fault', 'Restart to clear it', action: AlertAction.restartScooter);
const _reconnectCharger = VehicleCommand(CommandEffect.info, 'Charging not started', 'Unplug and plug in again');
const _readyAgain = VehicleCommand(CommandEffect.rerate, 'Riding restored', '', held: false);
const _fullPerformance = VehicleCommand(CommandEffect.rerate, 'Full performance restored', '', held: false);
const _chargingSlowly = VehicleCommand(CommandEffect.info, 'Charging slowly', 'Contact service');
const _unableToCharge = VehicleCommand(CommandEffect.info, "Can't charge", 'Contact service');
const _cruiseUnavailable = VehicleCommand(CommandEffect.info, 'Power reduced', "Cruise can't turn on", held: false);
// MoveOS 5 `TP_*_NA` and the `UPGRADE_FOR_*` popups: the scooter refused
// because the rider's plan (MoveOS+) does not include it. The reason
// only, without stock's upgrade screen.
const _needsPlus = 'Needs MoveOS+';
const _fastChargingNotIncluded =
    VehicleCommand(CommandEffect.info, 'Fast charging not included', _needsPlus, seconds: 5, countsDown: false);
const _pmEdrive = 'PM e-drive incomplete';

/// Ordinals HHMIS forwards (the *_INPGRS states, the final SOC derates,
/// TYPE1/2/3 faults and 121-124 never reach the client).
const vehicleCommands = <int, VehicleCommand>{
  2: _contactService,
  3: _overheated,
  4: VehicleCommand(CommandEffect.derate, 'Battery empty', 'Charge to keep riding'),
  5: _cantSwitch,
  6: VehicleCommand(CommandEffect.derate, 'Battery low', 'Too low to switch modes'),
  7: VehicleCommand(CommandEffect.fault, 'Scooter fault', 'Switching to Park'),
  8: _readyAgain,
  9: _hotToPark,
  11: VehicleCommand(CommandEffect.derate, 'Battery empty', 'Parking in', seconds: 10),
  13: _hotToNormal,
  15: _fullPerformance,
  16: VehicleCommand(CommandEffect.derate, 'Battery nearly empty', 'Switching to Eco in', seconds: 10),
  32: VehicleCommand(CommandEffect.derate, 'Battery low', 'Switching to Normal in', seconds: 30),
  // GENERAL_LOW_BATTERY: the VCU's own threshold, held like stock's popup.
  34: VehicleCommand(CommandEffect.info, 'Battery low', 'Charge soon', priority: AlertPriority.warning),
  35: _hotToNormal,
  37: _hotToPark,
  39: _overheated,
  40: _cantSwitch,
  41: _readyAgain,
  43: _hotToPark,
  44: _hotToPark,
  45: _overheated,
  46: _overheated,
  47: _cantSwitchBrief,
  48: _cantSwitchBrief,
  49: _hotToNormal,
  50: _hotToNormal,
  51: _fullPerformance,
  52: _fullPerformance,
  53: _fullPerformance,
  54: _toEco,
  55: _toEco,
  56: _readyAgain,
  57: _readyAgain,
  58: VehicleCommand(CommandEffect.info, 'Too hot to charge', 'Charging will start soon'),
  63: _sensorToNormal,
  64: VehicleCommand(CommandEffect.fault, 'Battery issue', 'Contact service'),
  65: _sensorToNormal,
  66: _sensorToNormal,
  67: _batteryToPark,
  68: _sensorToNormal,
  69: _batteryToPark,
  70: _chargingSlowly,
  71: VehicleCommand(CommandEffect.derate, 'Scooter fault', 'Limited to Eco'),
  72: _restart,
  73: _contactService,
  74: VehicleCommand(CommandEffect.fault, 'Scooter fault', 'Switched to Park'),
  75: _restart,
  76: _contactService,
  77: VehicleCommand(CommandEffect.fault, 'Battery sensor issue', 'Contact service'),
  78: _chargingSlowly,
  79: _unableToCharge,
  80: _chargingSlowly,
  81: _unableToCharge,
  82: _chargingSlowly,
  83: _unableToCharge,
  84: VehicleCommand(CommandEffect.info, 'Battery cold', 'Charging slowly'),
  85: VehicleCommand(CommandEffect.derate, 'Battery cold', 'Limited to Normal'),
  86: VehicleCommand(CommandEffect.derate, 'Battery too cold', 'Switching to Park'),
  87: _chargingSlowly,
  88: VehicleCommand(CommandEffect.derate, 'Scooter fault', 'Mode locked for now'),
  91: _batteryToNormal,
  92: _batteryToNormal,
  93: VehicleCommand(CommandEffect.fault, 'Scooter fault', 'Switching to Park in', seconds: 10),
  94: _fullPerformance,
  95: _fullPerformance,
  96: _fullPerformance,
  97: _fullPerformance,
  98: _readyAgain,
  99: _cantSwitchBrief,
  100: _fullPerformance,
  101: _hotToNormal,
  102: VehicleCommand(CommandEffect.info, 'Charger hot', 'Charging slowly'),
  103: _cantSwitch,
  104: _cantSwitch,
  105: _cantSwitch,
  106: _contactService,
  107: VehicleCommand(CommandEffect.fault, 'Battery cutoff', 'Slowing to a stop'),
  108: _reconnectCharger,
  109: _reconnectCharger,
  113: VehicleCommand(CommandEffect.rerate, 'Normal mode available again', '', held: false),
  // The owner or a geofence took riding access away (red popups in stock).
  125: VehicleCommand(CommandEffect.info, 'Riding access withdrawn', 'Riding ends once you park',
      priority: AlertPriority.critical),
  131: VehicleCommand(CommandEffect.info, 'Hypercharger can be unplugged', '', held: false),
  132: VehicleCommand(CommandEffect.info, 'Hypercharger starting up', '', held: false),
  133: VehicleCommand(CommandEffect.info, 'Hypercharger fault', 'Unplug it now'),
  134: VehicleCommand(CommandEffect.info, 'Hill hold', 'May not hold fully'),
  138: VehicleCommand(CommandEffect.info, 'Access withdrawn', 'Ask the owner to restore it',
      priority: AlertPriority.critical),
  // CONFIG_MISMATCH / VERSION_MISMATCH: stock reuses MCU_GRADE2_CONTACT_CS (73).
  139: _contactService,
  140: _contactService,
  142: VehicleCommand(CommandEffect.info, 'No Sport right now', 'Scooter fault'),
  143: VehicleCommand(CommandEffect.info, 'No Sport right now', 'Battery too low'),
  144: VehicleCommand(CommandEffect.info, 'No Sport right now', 'Scooter too hot'),
  // Parental control. 146 is the S1 Pro wording; the S1 Air variants
  // (5, 8) say "sports mode" only.
  146: VehicleCommand(CommandEffect.info, 'Sport and Hyper blocked by the owner', '', held: false),
  // 4.6.14's 3 s red line; MoveOS 5 shows only the accident screen
  // (`StockProfile.screenOnlyCommands`).
  152: VehicleCommand(CommandEffect.info, 'Fall detected', 'Now in Park',
      held: false, priority: AlertPriority.critical),
  147: VehicleCommand(CommandEffect.info, 'Hyper blocked by the owner', '', held: false),
  154: VehicleCommand(CommandEffect.info, 'Battery low', 'Cruise off in', seconds: 5),
  155: VehicleCommand(CommandEffect.info, 'Battery low', "Cruise can't turn on"),
  157: VehicleCommand(CommandEffect.info, 'Battery too cold to charge', 'Starts once it warms up'),
  161: VehicleCommand(CommandEffect.info, 'Scooter fault', "Cruise can't turn on", held: false),
  162: VehicleCommand(CommandEffect.fault, 'Scooter fault', 'Stop somewhere safe, call service'),
  163: VehicleCommand(CommandEffect.fault, 'Scooter fault', 'Parked. Contact service'),
  164: VehicleCommand(CommandEffect.derate, 'Scooter fault', 'Mode locked for now'),
  165: VehicleCommand(CommandEffect.derate, 'Power reduced', "Cruise can't turn on"),
  166: VehicleCommand(CommandEffect.fault, 'Throttle issue', 'Contact service'),
  167: _cantSwitchBrief,
  168: _cruiseUnavailable,
  169: _toEco,
  171: _cantSwitchBrief,
  172: _cruiseUnavailable,
  173: _toEco,
  // `showTechPackHCpopup` / `showTechPackHillHoldpopup`, 5 s.
  176: _fastChargingNotIncluded,
  177: _fastChargingNotIncluded,
  178: VehicleCommand(CommandEffect.info, 'Hill hold not included', _needsPlus, seconds: 5, countsDown: false),
  // Delivery, service-mode and part-mismatch states; red in stock where
  // the scooter also refuses to drive.
  180: VehicleCommand(CommandEffect.info, 'Not delivered yet', 'Delivery range used up', priority: AlertPriority.critical),
  181: VehicleCommand(CommandEffect.info, 'Ready for delivery', 'Enter the OTP to finish',
      priority: AlertPriority.warning),
  182: VehicleCommand(CommandEffect.info, 'Service mode', 'Contact service', priority: AlertPriority.critical),
  183: VehicleCommand(CommandEffect.info, 'Service mode', 'Set for servicing',
      priority: AlertPriority.warning),
  184: VehicleCommand(CommandEffect.info, "Parts don't match", 'Contact service', priority: AlertPriority.critical),
  185: VehicleCommand(CommandEffect.info, 'Drive blocked', "Parts don't match", priority: AlertPriority.critical),
  // MoveOS 5 SOC_DERATION_DRIVE_TO_PARK / SOC_DERATION_UNLOCK: stock's
  // LowBatteryAlertPopup and TimeToChargePopup. The VCU waits for the
  // rider's acknowledgement (`HhmisCmd.derationAcks`); a rider reported
  // not being able to ride on near 20 % until it was given on the stock
  // dashboard.
  188: VehicleCommand(CommandEffect.info, 'Battery low', 'Confirm to ride on',
      priority: AlertPriority.warning, action: AlertAction.ackLowBattery),
  189: VehicleCommand(CommandEffect.info, 'Time to charge', 'Confirm to ride on',
      priority: AlertPriority.warning, action: AlertAction.ackLowBattery),
  // Gen 3 brake by wire (7.1.30). The park popup's button opens the
  // brake-by-wire setting, as stock's does.
  190: VehicleCommand(CommandEffect.info, 'Brake issue', 'Disabling brake by wire', priority: AlertPriority.warning),
  191: VehicleCommand(CommandEffect.info, 'Brake system issue', 'Switch brake by wire off',
      priority: AlertPriority.critical, action: AlertAction.openBrakeByWire),
  // ENABLE_RIDE_TO_REVERSE: stock's two texts ("… to enable Smart Park" /
  // "… Reverse") differ only in what the press would have started.
  187: VehicleCommand(CommandEffect.info, 'Press Reverse with the brake held', '', held: false),
  // PM_SCHEME_NOTIF_1..5, red and held in stock.
  194: VehicleCommand(CommandEffect.info, _pmEdrive, 'Complete it at an Ola store', priority: AlertPriority.critical),
  195: VehicleCommand(CommandEffect.info, _pmEdrive, 'Visit an Ola store soon', priority: AlertPriority.critical),
  196: VehicleCommand(CommandEffect.info, _pmEdrive, 'Capped at 19 km/h until completed',
      priority: AlertPriority.critical),
  197: VehicleCommand(CommandEffect.info, _pmEdrive, 'Last chance: visit an Ola store', priority: AlertPriority.critical),
  198: VehicleCommand(CommandEffect.info, _pmEdrive, 'Drive disabled. Visit an Ola store',
      priority: AlertPriority.critical),
  201: VehicleCommand(CommandEffect.info, "Can't change mode", 'Start the motor first'),
  202: VehicleCommand(CommandEffect.info, "Can't switch off", 'Stop, then hold the power button'),
  203: VehicleCommand(CommandEffect.info, 'Hyper not included', _needsPlus),
  204: VehicleCommand(CommandEffect.info, 'Sport not included', _needsPlus),
  205: VehicleCommand(CommandEffect.info, 'Eco not included', _needsPlus),
  206: VehicleCommand(CommandEffect.info, 'Reverse not included', _needsPlus),
  207: VehicleCommand(CommandEffect.info, 'Cruise not included', _needsPlus),
  211: VehicleCommand(CommandEffect.info, 'Service mode', 'Range used up. 0 km left'),
  212: VehicleCommand(CommandEffect.info, 'Pre-delivery', 'Range used up. 0 km left'),
  213: VehicleCommand(CommandEffect.info, 'Pre-delivery', 'Eco only'),
  214: VehicleCommand(CommandEffect.info, 'Pre-delivery', 'Eco and Normal only'),
  215: VehicleCommand(CommandEffect.info, 'Service mode', 'Eco only'),
  216: VehicleCommand(CommandEffect.info, 'Service mode', 'Eco and Normal only'),
};

/// Ordinals HHMIS forwards that have no popup of their own here, logged as
/// known so they don't count as unknown. They neither clear the current
/// notice nor open one.
const knownUnmappedCommands = <int>{
  // Charge complete. The vehicle repeats it on every wake of a full,
  // plugged-in scooter (five in 26 s seen once); the charge status
  // already drives the one banner and the "Charged. Safe to unplug" line.
  111,
  // SIDE_STAND_OPEN: stock's held "Your parking stand is open"; ours is the
  // side-stand banner, raised from BOOL_SIDE_STAND_ICON_STATUS 27-60 ms
  // after each 60 in a ride log.
  60,
  // PRNTCNTRL_ACS_RESET: not in stock's `handleDerateEvents` switch; shows
  // nothing. Once per unlock, just before a 0.
  148,
  // BBW_BREAKSENSOR_FAULT: forwarded by 7.1.30, no case in its dashboard.
  192,
  // TP_CHARGING_NA: forwarded by 5.0.2 and 5.0.4, no case in their
  // dashboards.
  208,
};
