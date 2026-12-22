import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/prefs_service.dart';
import 'passcode_gate.dart';
import 'hill_hold_calibration.dart';
import 'riding_lockout.dart';
import 'toast_state.dart';
import '../services/analytics_logger.dart';
import 'package:flutter/foundation.dart';
import 'scooter_capabilities.dart';

enum RidingFeature {
  adaptivePowerBoost('Adaptive power boost', 'Adaptive power boost', true),
  hillHold('Hill hold assist', 'Hill hold', false),
  fallDetection('Fall detection', 'Fall detection', true),
  tamper('Tow/tamper detection', 'Tamper detection', true),
  proximityUnlock('Proximity unlock', 'Proximity unlock', false),
  smartHeadlight('Smart headlight', 'Smart headlight', true),
  smartDrl('Daytime running light', 'Daytime running light', true),
  autoHeadlight('Auto headlight', 'Auto headlight', true),
  autoTurnOff('Auto-cancel indicators', 'Auto-cancel indicators', true),
  motorCutOff('Motor cut-off', 'Motor cut-off', true),
  sideStandCutOff('Side stand sensor', 'Side stand sensor', true),
  vacationMode('Vacation mode', 'Vacation mode', false),
  predictedRange('True Range', 'True Range', true),
  takeMeHome('Take-me-home lights', 'Take-me-home lights', true),
  smartPark('Smart park', 'Smart park', false),
  autoBrightness('Auto brightness', 'Auto brightness', true);

  const RidingFeature(this.label, this.toastName, this._defaultOn);
  final String label;
  final String toastName;
  final bool _defaultOn;

  /// Tests: defaults to use in place of the shipped ones. The suite pins
  /// auto brightness off so brightness stays where a test puts it.
  @visibleForTesting
  static Map<RidingFeature, bool> debugDefaults = const {};

  bool get defaultOn => debugDefaults[this] ?? _defaultOn;

  /// One line under the toggle saying what the feature does.
  String? get caption => switch (this) {
        adaptivePowerBoost => 'A burst of extra power for overtaking. Off by itself on a fault.',
        hillHold => "Holds the brake on slopes so you don't roll back",
        fallDetection => 'Detects a fall and triggers an alert',
        tamper => 'Alerts if the scooter is moved or tilted while locked',
        proximityUnlock => 'Unlocks automatically when your phone is nearby',
        smartHeadlight => 'Sets the headlight for day or night at local sunrise and sunset',
        smartDrl => 'Keeps the daytime running light on for visibility',
        autoHeadlight => 'Turns the headlight on automatically when riding',
        autoTurnOff => 'Turns the indicators off by themselves after a while',
        motorCutOff => 'Cuts motor power if the throttle is stuck open',
        sideStandCutOff => "On: the scooter won't ride with the stand down. Turn off only if the stand sensor is broken.",
        vacationMode => 'Reduces battery drain during long periods of no use',
        predictedRange => 'Learns your riding style to show a more accurate range estimate',
        takeMeHome => 'Keeps the headlight on for a while after you park',
        smartPark => 'Hold the brake and press reverse to creep into a parking spot',
        autoBrightness => 'Sets screen brightness for day and night around sunrise and sunset',
      };
}

/// The two alarm sounds HHMIS has (`OLA_ALARM_ALERT1/2_ACTIVATE`); the
/// index is the ALARM_SOUND_ALERT value. There is no silent option.
enum AlarmSound {
  alert1('Alert 1'),
  alert2('Alert 2');

  const AlarmSound(this.label);
  final String label;
}

/// SAFETY_DETECTION_SENSITIVITY: the index is the wire value (0 sends
/// `Tow_Theft_Low_Sensitivity`, 1 `Tow_Theft_High_Sensitivity`).
enum DetectionSensitivity {
  low('Low'),
  high('High');

  const DetectionSensitivity(this.label);
  final String label;
}

class RidingSettings {
  RidingSettings({
    Map<RidingFeature, bool>? features,
    this.regenMode = RegenMode.standard,
    this.alarmSound = AlarmSound.alert1,
    this.detectionSensitivity = DetectionSensitivity.low,
    this.regenPending,
    this.hillHoldAcknowledged = false,
    this.hillHoldPrompt = false,
    this.vacationPrompt = false,
    this.offPrompt,
    this.speedLimitEnabled = true,
    this.speedLimit = 80,
    this.standBypassPrompt = false,
    this.standBypassIgnored = false,
    this.autoLockEnabled = false,
  }) : features = Map.unmodifiable(features ?? {for (final f in RidingFeature.values) f: f.defaultOn});

  final Map<RidingFeature, bool> features;
  final RegenMode regenMode;
  final AlarmSound alarmSound;
  final DetectionSensitivity detectionSensitivity;

  /// A regen mode sent and not yet echoed. [regenMode] only moves on the
  /// vehicle's `REGEN_SETTINGS_UPDATE`, and further picks wait for it.
  final RegenMode? regenPending;

  /// When true, the SafetyWatchdog fires Lock_Now at the end of a scenario-B
  /// countdown. Default **off** on this firmware: the VCU in a device test
  /// ignored unsolicited Lock_Now, leaving the modal to dismiss
  /// without the scooter actually locking. Flip on only once the echo-waiting
  /// modal pattern is in place (wait for `BOOL_VEHICLE_ESCL_STATUS = 3`
  /// before dismissing, fall through to "Lock failed" on timeout).
  /// Hidden from Settings for the public beta, and not restored at start.
  final bool autoLockEnabled;

  /// Rider has agreed to the hill hold disclaimer. The vehicle keeps it
  /// (`INT_PERSISTED_USER_HILLHOLD_CONDITIONACCEPTED`), so it is asked once.
  final bool hillHoldAcknowledged;

  /// Disclaimer is on screen awaiting "I understand".
  final bool hillHoldPrompt;

  final bool speedLimitEnabled;

  /// km/h, 30-120.
  final int speedLimit;

  /// The side stand bypass warning is on screen awaiting "Disable".
  final bool standBypassPrompt;

  /// This scooter refused over the stand while bypassed
  /// ([PrefsKeys.standBypassIgnored]).
  final bool standBypassIgnored;

  /// The vacation mode confirmation is on screen; nothing is sent before it.
  final bool vacationPrompt;

  /// A safety feature ([confirmsOff]) the rider is turning off, waiting for
  /// the confirmation that says what that means.
  final RidingFeature? offPrompt;

  /// Turned off with one tap, these leave the rider without a guard they
  /// may not know they had.
  static const confirmsOff = {RidingFeature.motorCutOff, RidingFeature.fallDetection, RidingFeature.tamper};

  bool isOn(RidingFeature f) => features[f] ?? f.defaultOn;

  /// Feature toggles live under `riding_<name>`; the knobs share one blob.
  factory RidingSettings.fromPrefs() {
    final features = {
      for (final f in RidingFeature.values) f: PrefsService.getBool(PrefsKeys.ridingFeature(f.name), _legacyDefault(f)),
    };
    // A sensor "off" that the rider did not choose came from the vehicle
    // mirror this build no longer applies (`hhmis_mapping.dart`): back on.
    if (features[RidingFeature.sideStandCutOff] == false && !PrefsService.getBool(PrefsKeys.standBypassConfirmed, false)) {
      features[RidingFeature.sideStandCutOff] = true;
    }
    final base = RidingSettings(features: features, standBypassIgnored: PrefsService.getBool(PrefsKeys.standBypassIgnored, false));
    final raw = PrefsService.getString(PrefsKeys.riding, '');
    if (raw.isEmpty) return base;
    final json = _decodeMap(raw);
    if (json == null) return base;
    final alarm = AlarmSound.values.cast<AlarmSound?>().firstWhere((a) => a!.name == json['alarmSound'], orElse: () => null);
    final sensitivity = DetectionSensitivity.values
        .cast<DetectionSensitivity?>()
        .firstWhere((d) => d!.name == json['detectionSensitivity'], orElse: () => null);
    final regen = json['regenMode'];
    final legacyRegen = json['regenLevel'];
    final limitOn = json['speedLimitEnabled'];
    final limit = json['speedLimit'];
    return base.copyWith(
      regenMode: RegenMode.values.cast<RegenMode?>().firstWhere((m) => m!.name == regen,
          orElse: () => legacyRegen is int ? RegenMode.fromWire(legacyRegen) : null),
      alarmSound: alarm,
      detectionSensitivity: sensitivity,
      speedLimitEnabled: limitOn is bool ? limitOn : null,
      speedLimit: limit is int ? limit.clamp(30, 120) : null,
      // Not read back while Settings does not offer it: a rider who
      // switched it on before it was hidden must not keep it on unseen.
    );
  }

  Map<String, Object> toJson() => {
        'regenMode': regenMode.name,
        'alarmSound': alarmSound.name,
        'detectionSensitivity': detectionSensitivity.name,
        'speedLimitEnabled': speedLimitEnabled,
        'speedLimit': speedLimit,
        'autoLockEnabled': autoLockEnabled,
      };

  /// Adaptive Power Boost was saved as `riding_apb` before it was named.
  static bool _legacyDefault(RidingFeature f) => f == RidingFeature.adaptivePowerBoost
      ? PrefsService.getBool(PrefsKeys.ridingFeature('apb'), f.defaultOn)
      : f.defaultOn;

  static Map<String, Object?>? _decodeMap(String raw) {
    try {
      final v = jsonDecode(raw);
      return v is Map ? v.cast<String, Object?>() : null;
    } on FormatException {
      return null;
    }
  }

  RidingSettings copyWith({
    Map<RidingFeature, bool>? features,
    RegenMode? regenMode,
    AlarmSound? alarmSound,
    DetectionSensitivity? detectionSensitivity,
    RegenMode? Function()? regenPending,
    bool? hillHoldAcknowledged,
    bool? hillHoldPrompt,
    bool? vacationPrompt,
    RidingFeature? Function()? offPrompt,
    bool? speedLimitEnabled,
    int? speedLimit,
    bool? standBypassPrompt,
    bool? standBypassIgnored,
    bool? autoLockEnabled,
  }) =>
      RidingSettings(
        features: features ?? this.features,
        regenMode: regenMode ?? this.regenMode,
        alarmSound: alarmSound ?? this.alarmSound,
        detectionSensitivity: detectionSensitivity ?? this.detectionSensitivity,
        regenPending: regenPending != null ? regenPending() : this.regenPending,
        hillHoldAcknowledged: hillHoldAcknowledged ?? this.hillHoldAcknowledged,
        hillHoldPrompt: hillHoldPrompt ?? this.hillHoldPrompt,
        vacationPrompt: vacationPrompt ?? this.vacationPrompt,
        offPrompt: offPrompt != null ? offPrompt() : this.offPrompt,
        speedLimitEnabled: speedLimitEnabled ?? this.speedLimitEnabled,
        speedLimit: speedLimit ?? this.speedLimit,
        standBypassPrompt: standBypassPrompt ?? this.standBypassPrompt,
        standBypassIgnored: standBypassIgnored ?? this.standBypassIgnored,
        autoLockEnabled: autoLockEnabled ?? this.autoLockEnabled,
      );
}

final ridingSettingsProvider =
    NotifierProvider<RidingSettingsNotifier, RidingSettings>(RidingSettingsNotifier.new);

class RidingSettingsNotifier extends Notifier<RidingSettings> {
  /// How long a regen pick waits for `REGEN_SETTINGS_UPDATE` before the
  /// selector unlocks again.
  static const regenEchoTimeout = Duration(seconds: 3);

  /// HHMIS plays the chosen alarm sound as a preview until told to stop;
  /// stock stops it on leaving the picker.
  static const alarmPreview = Duration(seconds: 4);

  /// Stock `SettingsInfoManager.onRidingFeatureToggleRequestCApp`: the phone
  /// app's `INT_RIDING_SETTING_CAPP_TOGGLE_REQUEST` values. 1-3 are regen
  /// (see [companionRegen]), 22/23 hazard on/off, 14-17 have no handler.
  static const companionToggles = {
    4: (RidingFeature.adaptivePowerBoost, true),
    5: (RidingFeature.adaptivePowerBoost, false),
    6: (RidingFeature.fallDetection, true),
    7: (RidingFeature.fallDetection, false),
    8: (RidingFeature.tamper, true),
    9: (RidingFeature.tamper, false),
    10: (RidingFeature.proximityUnlock, true),
    11: (RidingFeature.proximityUnlock, false),
    12: (RidingFeature.hillHold, true),
    13: (RidingFeature.hillHold, false),
    18: (RidingFeature.smartDrl, true),
    19: (RidingFeature.smartDrl, false),
    20: (RidingFeature.autoHeadlight, true),
    21: (RidingFeature.autoHeadlight, false),
    24: (RidingFeature.autoTurnOff, true),
    25: (RidingFeature.autoTurnOff, false),
    26: (RidingFeature.motorCutOff, true),
    27: (RidingFeature.motorCutOff, false),
  };
  static const companionRegen = {1: RegenMode.standard, 2: RegenMode.city, 3: RegenMode.highway};
  static const companionHazardOn = 22;
  static const companionHazardOff = 23;

  /// How long a feature toggle waits for HHMIS's `BOOL_*_TOGGLE_STAT`.
  /// The `*_PERSIST_*` keys are no answer: HHMIS sends them at profile
  /// load only, never after a toggle.
  static const featureAckTimeout = Duration(seconds: 3);

  /// Vacation's answer comes after stock's 200 ms hazard-off wait.
  static const vacationAckTimeout = Duration(milliseconds: 3200);

  static const vacationChargerMessage = 'Unplug the charger to use vacation mode';

  Timer? _regenTimer;
  Timer? _vacationTimer;
  bool _flatPassed = PrefsService.getBool(PrefsKeys.flatCheckPassed, false);
  Timer? _alarmPreviewTimer;
  final Map<RidingFeature, (Timer, bool)> _awaitingAck = {};

  @override
  RidingSettings build() {
    ref.onDispose(() {
      _regenTimer?.cancel();
      _alarmPreviewTimer?.cancel();
      _vacationTimer?.cancel();
      for (final (timer, _) in _awaitingAck.values) {
        timer.cancel();
      }
    });
    onRidingLockout(ref, () {
      if (state.standBypassPrompt || state.offPrompt != null) state = state.copyWith(standBypassPrompt: false, offPrompt: () => null);
    });
    // The prompts are drawn in Settings, which a lock closes: one left open
    // would be waiting, already answered "yes" to its passcode, when
    // Settings is next opened.
    onLock(ref, () {
      if (state.standBypassPrompt || state.hillHoldPrompt || state.vacationPrompt || state.offPrompt != null) {
        state = state.copyWith(standBypassPrompt: false, hillHoldPrompt: false, vacationPrompt: false, offPrompt: () => null);
      }
    });
    // HVSM replays the VCU's persisted regen mode on bind and echoes every
    // change (`REGEN_SETTINGS_UPDATE`). The vehicle wins over what prefs
    // remember; we mirror it into settings without sending it back, and it
    // is what answers a pending pick.
    ref.listen(vehicleProvider.select((v) => v.regenMode), (_, mode) {
      _regenTimer?.cancel();
      if (state.regenMode == mode && state.regenPending == null) return;
      state = state.copyWith(regenMode: mode, regenPending: () => null);
      _save();
    });
    // The settings HPMS keeps and HHMIS replays at profile load: vehicle
    // wins, nothing is sent back.
    ref.listen(vehicleProvider.select((v) => v.vehicleState), (prev, next) {
      if (prev != next) ref.read(calibrationProvider.notifier).vehicleStateChanged();
    });
    ref.listen(vehicleProvider.select((v) => v.hillHoldConsent), (_, ok) {
      if (ok != null && ok != state.hillHoldAcknowledged) state = state.copyWith(hillHoldAcknowledged: ok);
    });
    ref.listen(vehicleProvider.select((v) => v.alarmSoundIndex), (_, i) {
      if (i == null || i == state.alarmSound.index) return;
      logSettingsChange('riding.alarmSound.mirror', state.alarmSound, AlarmSound.values[i]);
      state = state.copyWith(alarmSound: AlarmSound.values[i]);
      _save();
    });
    ref.listen(vehicleProvider.select((v) => v.safetySensitivity), (_, i) {
      if (i == null || i == state.detectionSensitivity.index) return;
      logSettingsChange('riding.detectionSensitivity.mirror', state.detectionSensitivity, DetectionSensitivity.values[i]);
      state = state.copyWith(detectionSensitivity: DetectionSensitivity.values[i]);
      _save();
    });
    // Each `BOOL_*_PERSIST_TOGGLE_STAT` echo mirrors the vehicle's persisted
    // feature state; vehicle wins, no re-send. Features the vehicle hasn't
    // echoed are left to whatever prefs remember.
    ref.listen(vehicleProvider.select((v) => v.featureMirror), (_, mirror) {
      for (final entry in mirror.entries) {
        final feature = RidingFeature.values
            .where((f) => f.name == entry.key)
            .firstOrNull;
        if (feature == null) continue;
        if (state.isOn(feature) == entry.value) continue;
        logSettingsChange('riding.${feature.name}.mirror', state.isOn(feature), entry.value);
        state = state.copyWith(features: {...state.features, feature: entry.value});
        PrefsService.setBool(PrefsKeys.ridingFeature(feature.name), entry.value);
        if (feature == RidingFeature.sideStandCutOff) {
          entry.value ? PrefsService.remove(PrefsKeys.standBypassConfirmed) : PrefsService.setBool(PrefsKeys.standBypassConfirmed, true);
          _bypassFromMicros = entry.value ? null : AnalyticsLogger.instance.monoMicros;
        }
      }
    });
    var settings = RidingSettings.fromPrefs();
    // Switches the vehicle replayed before this was built (a rider who
    // unlocked is told apart after the replay): vehicle wins here too. The
    // stand sensor keeps its own path through the listener below.
    for (final f in RidingFeature.values) {
      if (f == RidingFeature.sideStandCutOff) continue;
      final on = ref.read(vehicleProvider).featureMirror[f.name];
      if (on != null && on != settings.isOn(f)) settings = settings.copyWith(features: {...settings.features, f: on});
    }
    final vehicle = ref.read(vehicleProvider.notifier);
    vehicle.syncFeatures(settings);
    vehicle.companionRequestHandler = _companionRequest;
    vehicle.featureAckHandler = _featureAck;
    vehicle.regenEchoHandler = _regenEcho;
    ref.listen(vehicleProvider.select((v) => v.hintStandToRide), (_, on) {
      if (on) _standRefused();
    });
    // Moving off with the stand down while bypassed: this scooter takes it.
    ref.listen(vehicleProvider.select((v) => v.sideStand && v.vehicleState.motorOn), (_, on) {
      if (!on || state.isOn(RidingFeature.sideStandCutOff) || !state.standBypassIgnored) return;
      logEvent('settings', 'stand_bypass_held', {});
      PrefsService.remove(PrefsKeys.standBypassIgnored);
      state = state.copyWith(standBypassIgnored: false);
    });
    // What HHMIS replayed before this provider was first read.
    final v = ref.read(vehicleProvider);
    final alarm = v.alarmSoundIndex, sensitivity = v.safetySensitivity;
    return settings.copyWith(
      // The mode too: the listener above hears only a change, so a mode
      // the scooter had already replayed was never taken, and Settings
      // showed what was saved here (Default on a new install) over a
      // scooter set to Off (a Gen 2 rider, 2026-12).
      regenMode: v.regenModeKnown ? v.regenMode : null,
      hillHoldAcknowledged: v.hillHoldConsent,
      alarmSound: alarm == null ? null : AlarmSound.values[alarm],
      detectionSensitivity: sensitivity == null ? null : DetectionSensitivity.values[sensitivity],
    );
  }

  bool _available(String feature) => ref.read(scooterCapabilitiesProvider).fitted(feature);

  void _save() => PrefsService.setString(PrefsKeys.riding, jsonEncode(state.toJson()));

  /// The rider's own changes wait for a standstill, whatever the screen
  /// that offers them does. Not what the scooter, the phone app or OpenDash
  /// itself sends through here ([_apply], [_regen]): those ride.
  bool _refused(String flow) =>
      refuseUnlessParkedForSettings(ref, ref.read(vehicleProvider), flow);

  /// Lights, the screen and OpenDash's own range estimate touch neither
  /// the motor nor the brakes: a stop is enough for those, as before.
  static const stopIsEnough = {
    RidingFeature.smartHeadlight,
    RidingFeature.smartDrl,
    RidingFeature.autoHeadlight,
    RidingFeature.autoTurnOff,
    RidingFeature.takeMeHome,
    RidingFeature.autoBrightness,
    RidingFeature.predictedRange,
  };

  bool _refusedFor(RidingFeature f, String flow) => stopIsEnough.contains(f)
      ? refuseUnlessStopped(ref, ref.read(vehicleProvider), flow, 'Stop to change riding settings')
      : _refused(flow);

  void setFeature(RidingFeature f, bool on) {
    if (_refusedFor(f, 'riding_feature')) return;
    if (f == RidingFeature.hillHold && on && !_levelForHillHold()) return;
    if (f == RidingFeature.hillHold && on && !state.hillHoldAcknowledged) {
      state = state.copyWith(hillHoldPrompt: true);
      return;
    }
    // Ignoring the stand sensor is safety-critical: passcode first, then a
    // warning the rider has to accept.
    if (f == RidingFeature.sideStandCutOff && !on && state.isOn(f)) {
      ref.read(passcodeGateProvider.notifier).request(
        purpose: 'Enter passcode to bypass the side stand sensor',
        onSuccess: () => state = state.copyWith(standBypassPrompt: true),
      );
      return;
    }
    if (on && !state.isOn(f) && _offLevel(f)) return;
    if (!on && state.isOn(f) && RidingSettings.confirmsOff.contains(f)) {
      state = state.copyWith(offPrompt: () => f);
      return;
    }
    // Stock's vacation toggle only opens a confirmation; see
    // [VehicleNotifier.enterVacationMode] for what follows it.
    if (f == RidingFeature.vacationMode && on && !state.isOn(f)) {
      if (ref.read(vehicleProvider).vacationAllowed == false) {
        ref.read(toastProvider.notifier).show(vacationChargerMessage, type: ToastType.warning);
        return;
      }
      state = state.copyWith(vacationPrompt: true);
      return;
    }
    _apply(f, on);
  }

  /// On only once HHMIS says the command went (`BOOL_VACATION_MODE_TOGGLE_STAT`).
  void confirmVacation() {
    state = state.copyWith(vacationPrompt: false);
    if (_refused('vacation_mode')) return;
    final vehicle = ref.read(vehicleProvider.notifier);
    if (!vehicle.acksFeature(RidingFeature.vacationMode)) {
      if (_apply(RidingFeature.vacationMode, true, send: false)) vehicle.enterVacationMode();
      return;
    }
    if (!_available(RidingFeature.vacationMode.name)) return;
    _vacationTimer?.cancel();
    _vacationTimer = Timer(vacationAckTimeout, () => _vacationUnconfirmed(null));
    vehicle.enterVacationMode();
  }

  void _vacationUnconfirmed(bool? ack) {
    _vacationTimer?.cancel();
    _vacationTimer = null;
    logEvent('settings', 'vacation_unconfirmed', {'ack': ack});
    ref.read(toastProvider.notifier).show('Scooter did not confirm ${RidingFeature.vacationMode.toastName}', type: ToastType.warning);
  }

  void dismissVacationPrompt() => state = state.copyWith(vacationPrompt: false);

  void confirmOff() {
    final f = state.offPrompt;
    state = state.copyWith(offPrompt: () => null);
    if (f == null || _refusedFor(f, 'riding_feature')) return;
    _apply(f, false);
  }

  void dismissOffPrompt() => state = state.copyWith(offPrompt: () => null);

  void confirmStandBypass() {
    state = state.copyWith(standBypassPrompt: false);
    if (_refused('stand_bypass')) return;
    if (_apply(RidingFeature.sideStandCutOff, false)) PrefsService.setBool(PrefsKeys.standBypassConfirmed, true);
  }

  void dismissStandBypassPrompt() => state = state.copyWith(standBypassPrompt: false);

  /// How long after the bypass a stand refusal still counts as the one in
  /// flight before it: the VCU answered a change within 1.6 s on 5.0.2.
  static const bypassSettle = Duration(seconds: 2);
  int? _bypassFromMicros;

  /// The VCU refused over the stand (59 / 160) while we say bypassed: it
  /// does not take the bypass (2026-11-27, Gen 1 on 4.6.14: `5B` on CAN,
  /// HHMIS's ack, and three refusals). The sensor goes back on, sent so
  /// the scooter stops replaying the bypass, and the rider is told.
  void _standRefused() {
    final from = _bypassFromMicros;
    if (from == null || state.isOn(RidingFeature.sideStandCutOff)) return;
    if (AnalyticsLogger.instance.monoMicros - from < bypassSettle.inMicroseconds) return;
    logEvent('settings', 'stand_bypass_ignored', {});
    PrefsService.setBool(PrefsKeys.standBypassIgnored, true);
    state = state.copyWith(standBypassIgnored: true);
    _apply(RidingFeature.sideStandCutOff, true);
    ref.read(toastProvider.notifier).show(standBypassIgnoredMessage, type: ToastType.warning, duration: const Duration(seconds: 6));
  }

  static const standBypassIgnoredMessage = 'Side stand bypass not allowed: sensor back on';

  /// Dev panel: sets a feature without the passcode gate or warning.
  void forceFeature(RidingFeature f, bool on) => _apply(f, on);

  /// False when the scooter lacks the feature and nothing was switched on.
  /// Stock `checkValidVehicleInclination`: until hill hold has been on
  /// once, the scooter must stand level (within 2 degrees) to switch it on.
  /// A tilt never heard does not refuse, as with the other level checks.
  bool _levelForHillHold() {
    if (_hillHoldOnOnce || state.isOn(RidingFeature.hillHold)) return true;
    final tilt = ref.read(vehicleProvider).inclinationDegrees;
    if (tilt == null || tilt.abs() <= 2) return true;
    logEvent('settings', 'hill_hold_not_level', {'tilt': tilt});
    ref.read(toastProvider.notifier).show('Park on level ground to turn on hill hold', type: ToastType.warning);
    return false;
  }

  late bool _hillHoldOnOnce = PrefsService.getBool(PrefsKeys.hillHoldOnOnce, false);

  /// No toast on success: the switch shows it. Only a refusal is said.
  bool _apply(RidingFeature f, bool on, {bool send = true}) {
    if (on && !_available(f.name)) return false;
    // "On once" also when it is switched off from on: a rider who had it
    // on under the stock dashboard (the scooter replays the switch as on)
    // turned it off here and was then refused it on the side stand, 9
    // degrees over, as if it had never been on (a Gen 2 rider, 2026-12).
    if (f == RidingFeature.hillHold && (on || state.isOn(f)) && !_hillHoldOnOnce) {
      _hillHoldOnOnce = true;
      PrefsService.setBool(PrefsKeys.hillHoldOnOnce, true);
    }
    logSettingsChange('riding.${f.name}', state.isOn(f), on);
    state = state.copyWith(features: {...state.features, f: on});
    PrefsService.setBool(PrefsKeys.ridingFeature(f.name), on);
    if (f == RidingFeature.sideStandCutOff) {
      if (on) PrefsService.remove(PrefsKeys.standBypassConfirmed);
      _bypassFromMicros = on ? null : AnalyticsLogger.instance.monoMicros;
    }
    final vehicle = ref.read(vehicleProvider.notifier);
    if (send) vehicle.setFeature(f, on);
    if (send && vehicle.acksFeature(f)) {
      _awaitingAck.remove(f)?.$1.cancel();
      _awaitingAck[f] = (Timer(featureAckTimeout, () => _unconfirmed(f, on, null)), on);
    }
    if (f == RidingFeature.autoHeadlight) vehicle.setAutoHeadlight(on);
    if (f == RidingFeature.smartHeadlight) vehicle.setSmartHeadlight(on);
    return true;
  }

  /// Stock `checkValidVehicleStateForAutoFallTamper` and its disclaimer
  /// texts: until one of these has been switched on once, the scooter has
  /// to stand level (incline within ±2°, gyro within ±5). A reading never
  /// heard does not refuse.
  static const flatChecked = {
    RidingFeature.fallDetection: 'fall detection',
    RidingFeature.tamper: 'tamper detection',
    RidingFeature.autoTurnOff: 'auto turn-off',
  };

  bool _offLevel(RidingFeature f) {
    final name = flatChecked[f];
    if (name == null || _flatPassed) return false;
    final v = ref.read(vehicleProvider);
    final incline = v.inclinationDegrees;
    final level = (incline == null || incline.abs() <= 2) && v.gyroSteady != false;
    if (level) return false;
    logEvent('settings', 'flat_check_refused', {'feature': f.name, 'incline': incline, 'gyro_steady': v.gyroSteady});
    ref.read(toastProvider.notifier).show('Park on level ground to turn on $name', type: ToastType.warning);
    return true;
  }

  void _featureAck(RidingFeature f, bool ok) {
    if (f == RidingFeature.vacationMode && _vacationTimer != null) {
      _vacationTimer!.cancel();
      _vacationTimer = null;
      ok ? _apply(f, true, send: false) : _vacationUnconfirmed(false);
      return;
    }
    final waiting = _awaitingAck.remove(f);
    if (waiting == null) return;
    waiting.$1.cancel();
    if (ok && waiting.$2 && flatChecked.containsKey(f) && !_flatPassed) {
      _flatPassed = true;
      PrefsService.setBool(PrefsKeys.flatCheckPassed, true);
    }
    if (!ok) _unconfirmed(f, waiting.$2, false);
    // Stock saves this one to the rider's profile itself, on the answer.
    if (ok && f == RidingFeature.autoTurnOff) ref.read(vehicleProvider.notifier).saveAutoTurnOffToProfile(waiting.$2);
  }

  /// Like the regen pick: a toggle the scooter did not take goes back to
  /// what it was. Nothing is sent; the vehicle never had the new value.
  void _unconfirmed(RidingFeature f, bool asked, bool? ack) {
    _awaitingAck.remove(f)?.$1.cancel();
    if (state.isOn(f) != asked) return;
    logEvent('settings', 'feature_unanswered', {'feature': f.name, 'asked': asked, 'ack': ack});
    state = state.copyWith(features: {...state.features, f: !asked});
    PrefsService.setBool(PrefsKeys.ridingFeature(f.name), !asked);
    if (f == RidingFeature.autoHeadlight) ref.read(vehicleProvider.notifier).setAutoHeadlight(!asked);
    ref.read(toastProvider.notifier).show('Scooter did not confirm ${f.toastName}', type: ToastType.warning);
  }

  void calibrateHillHold() {
    if (_refused('hill_hold_calibration')) return;
    if (ref.read(vehicleProvider.notifier).calibrateHillHold()) ref.read(calibrationProvider.notifier).asked();
  }

  /// Stock ACTION_HILLHOLDDISCLAIMERPOPUP_AGREE: HILL_HOLD_CONDITION_ACCEPTED
  /// first, then the toggle.
  void acknowledgeHillHold() {
    if (_refused('hill_hold')) return dismissHillHoldPrompt();
    state = state.copyWith(hillHoldAcknowledged: true, hillHoldPrompt: false);
    if (!_available(RidingFeature.hillHold.name)) return;
    ref.read(vehicleProvider.notifier).acceptHillHoldTerms();
    _apply(RidingFeature.hillHold, true);
  }

  void _companionRequest(int request) {
    final regen = companionRegen[request];
    if (regen != null) return _regen(regen);
    if (request == companionHazardOn || request == companionHazardOff) {
      final on = request == companionHazardOn;
      final vehicle = ref.read(vehicleProvider.notifier);
      if (vehicle.hazardOn != on && (!on || _available('hazard'))) vehicle.toggleHazard();
      return;
    }
    final toggle = companionToggles[request];
    if (toggle == null) return;
    final (feature, on) = toggle;
    // Like stock: straight to the toggle, and only when it changes something.
    if (state.isOn(feature) != on) _apply(feature, on);
  }

  void dismissHillHoldPrompt() => state = state.copyWith(hillHoldPrompt: false);

  void setAutoLockEnabled(bool on) {
    if (state.autoLockEnabled == on) return;
    state = state.copyWith(autoLockEnabled: on);
    _save();
  }

  /// Stock ACTION_REGEN_SELECT: a pick is dropped while the last one is
  /// unanswered or when it is already active, and the selector only moves
  /// on the vehicle's echo (the listener in [build]).
  void setRegenMode(RegenMode mode) {
    if (_refused('regen')) return;
    _regen(mode);
  }

  void _regen(RegenMode mode) {
    if (state.regenPending != null || mode == state.regenMode) return;
    if (mode != RegenMode.standard && !_available('regen')) return;
    logSettingsChange('riding.regenMode', state.regenMode, mode);
    final vehicle = ref.read(vehicleProvider.notifier);
    // The vehicle already reports this mode and prefs had drifted: an echo
    // of the same value would not be a change, so take it now.
    if (ref.read(vehicleProvider).regenMode == mode) {
      state = state.copyWith(regenMode: mode);
      _save();
      vehicle.sendRegenMode(mode);
      return;
    }
    state = state.copyWith(regenPending: () => mode);
    _regenTimer?.cancel();
    _regenTimer = Timer(regenEchoTimeout, () {
      if (state.regenPending == null) return;
      logEvent('settings', 'regen_unanswered', {'asked': mode.name});
      state = state.copyWith(regenPending: () => null);
      ref.read(toastProvider.notifier).show('Scooter did not confirm the regen mode', type: ToastType.warning);
    });
    vehicle.sendRegenMode(mode);
  }

  /// The vehicle's answer to the pick in flight, read as every stock
  /// dashboard reads it (4.6.14, 5.0.2, 5.0.4 and 7.1.30 alike): the mode
  /// asked for, or another new one, is taken (the listener in [build]); the
  /// mode already in use or a value that is no mode is a refusal. HHMIS
  /// answers a failed change with the mode it has saved, -1 when it has none
  /// (a rider's scooter on MoveOS 5, 2026-12-22: the motor controller refused the
  /// security key and nothing said so for 3 s).
  void _regenEcho(int echo) {
    final asked = state.regenPending;
    if (asked == null) return;
    final mode = RegenMode.fromWire(echo);
    if (mode != null && mode != state.regenMode) return;
    _regenTimer?.cancel();
    logEvent('settings', 'regen_refused', {'asked': asked.name, 'echo': echo});
    state = state.copyWith(regenPending: () => null);
    ref.read(toastProvider.notifier).show('The scooter refused the regen change', type: ToastType.warning);
  }

  void setAlarmSound(AlarmSound a) {
    if (_refused('alarm_sound')) return;
    logSettingsChange('riding.alarmSound', state.alarmSound, a);
    state = state.copyWith(alarmSound: a);
    _save();
    final vehicle = ref.read(vehicleProvider.notifier);
    vehicle.sendAlarmSound(a.index);
    _alarmPreviewTimer?.cancel();
    _alarmPreviewTimer = Timer(alarmPreview, vehicle.stopAlarmSound);
  }

  void setDetectionSensitivity(DetectionSensitivity d) {
    if (d == state.detectionSensitivity) return;
    if (_refused('detection_sensitivity')) return;
    logSettingsChange('riding.detectionSensitivity', state.detectionSensitivity, d);
    state = state.copyWith(detectionSensitivity: d);
    _save();
    ref.read(vehicleProvider.notifier).sendSafetySensitivity(d.index);
  }

  void setSpeedLimitEnabled(bool on) {
    logSettingsChange('riding.speedLimitEnabled', state.speedLimitEnabled, on);
    state = state.copyWith(speedLimitEnabled: on);
    _save();
  }

  int? _speedLimitDragFrom;

  /// [commit] false while the slider is being dragged: the value follows the
  /// finger, and it is logged and saved once, on release.
  void setSpeedLimit(int kmh, {bool commit = true}) {
    final limit = kmh.clamp(30, 120);
    if (!commit) {
      _speedLimitDragFrom ??= state.speedLimit;
      state = state.copyWith(speedLimit: limit);
      return;
    }
    final from = _speedLimitDragFrom ?? state.speedLimit;
    _speedLimitDragFrom = null;
    if (from != limit) logSettingsChange('riding.speedLimit', from, limit);
    state = state.copyWith(speedLimit: limit);
    _save();
  }
}
