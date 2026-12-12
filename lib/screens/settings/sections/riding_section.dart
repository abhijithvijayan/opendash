
import 'custom_ride_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/vehicle_data.dart';
import '../../../state/format_settings.dart';
import '../../../state/hill_hold_calibration.dart';
import '../../../state/riding_lockout.dart' show lockStateAllowed, parkForRidingSettings;
import '../../../state/riding_settings.dart';
import '../widgets.dart';
import '../../../theme/colors.dart';
import '../../../theme/tokens.dart';
import '../../../theme/typography.dart';
import '../../../state/apps_passcode.dart';
import '../../../state/backup_controls.dart';
import '../../../state/brake_by_wire.dart';
import '../../../state/scooter_capabilities.dart';
import '../../../state/settings_state.dart';
import '../../../providers/mock_provider.dart';
import '../../../services/analytics_logger.dart';

class RidingSection extends ConsumerWidget {
  const RidingSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(ridingSettingsProvider);
    final useMiles = ref.watch(useMilesProvider);
    final n = ref.read(ridingSettingsProvider.notifier);
    final scooter = ref.watch(scooterCapabilitiesProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ParkOnlyNote(),
        const ParkOnly(child: CustomRideCard()),
        const SectionHeader('Speed limit'),
        ToggleRow(
          key: const ValueKey('riding-speedLimit'),
          label: 'Speed limit warning',
          caption: 'A warning on the dash above your limit. It does not slow the scooter.',
          value: s.speedLimitEnabled,
          onChanged: n.setSpeedLimitEnabled,
        ),
        AnimatedSize(
          duration: DashMotion.fast,
          curve: DashMotion.valueCurve,
          alignment: Alignment.topLeft,
          child: !s.speedLimitEnabled
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(left: 16, bottom: 8),
                  child: SliderRow(
                    label: 'Speed limit',
                    value: s.speedLimit.toDouble(),
                    min: 30,
                    max: 120,
                    divisions: 90,
                    display: '${toDisplayDistance(s.speedLimit, useMiles)} ${speedUnit(useMiles)}',
                    onChanged: (x) => n.setSpeedLimit(x.round(), commit: false),
                    onChangeEnd: (x) => n.setSpeedLimit(x.round()),
                  ),
                ),
        ),
        SectionHeader('Braking', key: ValueKey('riding-group-${RidingFeature.hillHold.name}')),
        ParkOnly(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
        // REGEN_SETTINGS_UPDATE carries a mode, not a level; Off is a mode
        // of its own, so there is no separate regen on/off toggle.
        if (scooter.regenModes && ref.watch(brakeByWireProvider) == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Regenerative braking', style: DashText.caption(22, color: DashColors.bone)),
                const SizedBox(height: 4),
                Text('How much the motor slows the scooter when you let go of the throttle.', style: DashText.caption(20)),
                const SizedBox(height: 8),
                ChipRow<RegenMode>(
                  key: const ValueKey('riding-regenMode'),
                  options: regenOrder,
                  value: s.regenMode,
                  label: (m) => m.label,
                  onSelected: n.setRegenMode,
                ),
              ],
            ),
          ),
        if (scooter.brakeByWire) const BrakeByWireRow(),
        const FeatureRows([RidingFeature.hillHold]),
            ],
          ),
        ),
        SectionHeader('Riding aids', key: ValueKey('riding-group-${RidingFeature.adaptivePowerBoost.name}')),
        const ParkOnly(child: FeatureRows([RidingFeature.adaptivePowerBoost, RidingFeature.smartPark])),
        // OpenDash's own estimate: a stop is enough.
        const FeatureRows([RidingFeature.predictedRange]),
      ],
    );
  }
}

/// Whether the riding settings may be changed now: Park or on charge,
/// proven stopped (`refuseUnlessParkedForSettings`).
final ridingSettingsOpenProvider = Provider<bool>(
  (ref) => ref.watch(vehicleProvider.select((v) => lockStateAllowed(v) && v.provenStopped)),
);

/// Above the riding and safety settings while they cannot change: why, in
/// one line, before the rider finds the rows dimmed.
class ParkOnlyNote extends ConsumerWidget {
  const ParkOnlyNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(ridingSettingsOpenProvider)
      ? const SizedBox.shrink()
      : Padding(
          key: const ValueKey('riding-park-only'),
          padding: const EdgeInsets.only(top: 4, bottom: 12),
          child: Text(
            '$parkForRidingSettings. They change how the motor and brakes behave.',
            style: DashText.caption(20, color: DashColors.warning),
          ),
        );
}

/// [child] dimmed and untouchable out of Park; the setting's own check
/// refuses too, below it.
class ParkOnly extends ConsumerWidget {
  const ParkOnly({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(ridingSettingsOpenProvider);
    return IgnorePointer(
      ignoring: !open,
      child: Opacity(opacity: open ? 1 : 0.4, child: child),
    );
  }
}

/// Regen modes from none to the most, as the DIY card lists them; the
/// enum's order is the wire's.
const regenOrder = [RegenMode.off, RegenMode.highway, RegenMode.standard, RegenMode.city];

class SafetySection extends ConsumerWidget {
  const SafetySection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(ridingSettingsProvider);
    final n = ref.read(ridingSettingsProvider.notifier);
    final scooter = ref.watch(scooterCapabilitiesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ParkOnlyNote(),
        SectionHeader('Safety', key: ValueKey('riding-group-${RidingFeature.sideStandCutOff.name}')),
        const ParkOnly(child: FeatureRows([RidingFeature.sideStandCutOff, RidingFeature.motorCutOff, RidingFeature.fallDetection])),
        if (scooter.tpms) const TyrePressureRow(),
        SectionHeader('Security', key: ValueKey('riding-group-${RidingFeature.tamper.name}')),
        const ParkOnly(child: FeatureRows([RidingFeature.tamper])),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Alarm sound', style: DashText.caption(22, color: DashColors.bone)),
              const SizedBox(height: 8),
              ParkOnly(
                child: ChipRow<AlarmSound>(
                  key: const ValueKey('riding-alarmSound'),
                  options: AlarmSound.values,
                  value: s.alarmSound,
                  label: (a) => a.label,
                  onSelected: n.setAlarmSound,
                ),
              ),
            ],
          ),
        ),
        // Auto-lock on side-stand drop is hidden for the public beta:
        // the tested firmware did not act on its Lock_Now
        // (`RidingSettings.autoLockEnabled`).
        const ParkOnly(child: FeatureRows([RidingFeature.proximityUnlock, RidingFeature.vacationMode])),
        ToggleRow(
          key: const ValueKey('safety-apps-passcode'),
          label: 'Passcode to open apps',
          caption: 'For Files, Terminal and Android\'s own settings. Changing this asks for the passcode.',
          value: ref.watch(appsPasscodeProvider),
          onChanged: ref.read(appsPasscodeProvider.notifier).request,
        ),
        const SizedBox(height: 8),
        PrimaryButton(
          'Change passcode ›',
          key: const ValueKey('safety-change-passcode'),
          icon: Icon(Icons.lock_outline_rounded, size: 22, color: DashColors.bone),
          onTap: () {
            uiTap('settings-nav', {'section': 'passcode'});
            ref.read(changePasscodeOpenProvider.notifier).open();
          },
        ),
      ],
    );
  }
}

class LightsSection extends StatelessWidget {
  const LightsSection({super.key});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader('Lights', key: ValueKey('riding-group-${RidingFeature.smartHeadlight.name}')),
          const FeatureRows([RidingFeature.smartHeadlight, RidingFeature.autoHeadlight, RidingFeature.smartDrl, RidingFeature.takeMeHome]),
          SectionHeader('Indicators', key: ValueKey('riding-group-${RidingFeature.autoTurnOff.name}')),
          const FeatureRows([RidingFeature.autoTurnOff]),
        ],
      );
}

/// A toggle per feature, with what opens under it. A feature the scooter
/// reports as not available drops out.
class FeatureRows extends ConsumerWidget {
  const FeatureRows(this.features, {super.key});
  final List<RidingFeature> features;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(ridingSettingsProvider);
    final n = ref.read(ridingSettingsProvider.notifier);
    final scooter = ref.watch(scooterCapabilitiesProvider);
    final vacationBlocked = ref.watch(vehicleProvider.select((v) => v.vacationAllowed == false));

    Widget sub(RidingFeature f, Widget child) => AnimatedSize(
          duration: DashMotion.fast,
          curve: DashMotion.valueCurve,
          alignment: Alignment.topLeft,
          child: s.isOn(f)
              ? Padding(padding: const EdgeInsets.only(left: 16, bottom: 8), child: child)
              : const SizedBox.shrink(),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final f in features.where(scooter.feature)) ...[
          ToggleRow(
            key: ValueKey('riding-${f.name}'),
            label: f.label,
            caption: f == RidingFeature.sideStandCutOff && s.standBypassIgnored
                ? "This scooter ignored the bypass last time: the stand still stopped it. Try again if its software has changed."
                : f == RidingFeature.vacationMode && vacationBlocked
                    ? RidingSettingsNotifier.vacationChargerMessage
                    : f.caption,
            enabled: !(f == RidingFeature.vacationMode && vacationBlocked && !s.isOn(f)),
            value: s.isOn(f),
            onChanged: (on) => n.setFeature(f, on),
          ),
          if (f == RidingFeature.hillHold && scooter.sends('HILL_HOLD_CALIBRATION_REQ'))
            sub(f, _Calibration(onConfirmed: n.calibrateHillHold)),
          if (f == RidingFeature.tamper)
            sub(
              f,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Sensitivity', style: DashText.caption(22, color: DashColors.bone)),
                  const SizedBox(height: 8),
                  ChipRow<DetectionSensitivity>(
                    key: const ValueKey('riding-sensitivity'),
                    options: DetectionSensitivity.values,
                    value: s.detectionSensitivity,
                    label: (d) => d.label,
                    onSelected: n.setDetectionSensitivity,
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// What turning off one of [RidingSettings.confirmsOff] means, in plain words.
String offPromptBody(RidingFeature f) => switch (f) {
      RidingFeature.motorCutOff => 'If the throttle sticks, the motor keeps driving.',
      RidingFeature.fallDetection => 'If the scooter falls over, it will not raise an alert.',
      RidingFeature.tamper => 'If someone moves or tilts the scooter while it is locked, it will not raise an alert.',
      _ => '',
    };

/// On-screen stand-ins for broken handlebar switches, one switch each,
/// off until the rider needs one. The scooter's, not a rider's.
class BackupControlsGroup extends ConsumerWidget {
  const BackupControlsGroup({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(backupControlsProvider);
    final n = ref.read(backupControlsProvider.notifier);
    return Column(
      key: const ValueKey('riding-backup'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsDivider(),
        const SectionHeader('Backup controls'),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            'For a part of your scooter that has stopped working, until it is repaired.',
            style: DashText.caption(20),
          ),
        ),
        for (final c in BackupControl.values)
          ToggleRow(
            key: ValueKey('riding-backup-${c.name}'),
            label: c.label,
            caption: c.caption,
            value: on.contains(c),
            onChanged: (v) => n.set(c, v),
          ),
        ToggleRow(
          key: const ValueKey('riding-backup-handlebarCheck'),
          label: 'Handlebar lock check',
          caption: "Says when the handlebar didn't lock, with a key to try again. Turn it off if your handlebar lock is broken.",
          value: ref.watch(handlebarLockCheckProvider),
          onChanged: ref.read(handlebarLockCheckProvider.notifier).set,
        ),
      ],
    );
  }
}

/// Stock walks the rider through a few calibration screens and sends one
/// request at the end. Here: what to do first, one Calibrate, then the
/// scooter's answer (which stock only logs) where the button was.
class _Calibration extends ConsumerStatefulWidget {
  const _Calibration({required this.onConfirmed});
  final VoidCallback onConfirmed;

  @override
  ConsumerState<_Calibration> createState() => _CalibrationState();
}

class _CalibrationState extends ConsumerState<_Calibration> {
  var _open = false;

  static const _steps = [
    'Park on flat, level ground.',
    'Keep the scooter still and nobody on it until the answer comes.',
    'Tap Calibrate. It takes a few seconds.',
  ];

  @override
  Widget build(BuildContext context) {
    final phase = ref.watch(calibrationProvider);
    final n = ref.read(calibrationProvider.notifier);
    final (String? result, Color color) = switch (phase) {
      CalibrationPhase.waiting => ('Calibrating. Keep the scooter still…', DashColors.bone),
      CalibrationPhase.done => ('Calibrated. Hill hold uses the new reading.', DashColors.eco),
      CalibrationPhase.failed => ('The scooter could not calibrate. Check the ground is level and try again.', DashColors.warning),
      CalibrationPhase.noAnswer => ('The scooter did not answer. Try again in a moment.', DashColors.warning),
      CalibrationPhase.stopped => ('Stopped: the scooter changed state. Park and try again.', DashColors.warning),
      CalibrationPhase.idle => (null, DashColors.ash),
    };
    if (result != null) {
      return Column(
        key: const ValueKey('riding-calibration-result'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(result, style: DashText.caption(20, color: color)),
          if (phase != CalibrationPhase.waiting) ...[
            const SizedBox(height: 8),
            TextButtonLink('OK', key: const ValueKey('riding-calibration-ok'), onTap: () {
              n.dismiss();
              setState(() => _open = false);
            }),
          ],
        ],
      );
    }
    if (!_open) {
      return PrimaryButton(
        'Calibrate hill hold',
        key: const ValueKey('riding-hillHoldCalibrate'),
        onTap: () => setState(() => _open = true),
      );
    }
    return Column(
      key: const ValueKey('riding-calibration-steps'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, step) in _steps.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('${i + 1}. $step', style: DashText.caption(20, color: DashColors.bone)),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            PrimaryButton('Calibrate', key: const ValueKey('riding-calibration-go'), onTap: widget.onConfirmed),
            const SizedBox(width: 20),
            TextButtonLink('Cancel', key: const ValueKey('riding-calibration-cancel'), onTap: () => setState(() => _open = false)),
          ],
        ),
      ],
    );
  }
}

/// MoveOS 5's tyre pressure: the scooter's own estimate (low or not, from
/// how it rides; it has no pressure sensor, so there is no figure) and the
/// alert switch the stock dashboard keeps in the profile.
class TyrePressureRow extends ConsumerWidget {
  const TyrePressureRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (low, on) = ref.watch(vehicleProvider.select((v) => (v.tyrePressureLow, v.tpmsOn)));
    final (status, color) = switch (low) {
      true => ('Looks low', DashColors.warning),
      false => ('Looks fine', DashColors.eco),
      null => ('No estimate yet', DashColors.ash),
    };
    return Column(
      key: const ValueKey('riding-tyrePressure'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ToggleRow(
          key: const ValueKey('riding-tyrePressureAlerts'),
          label: 'Tyre pressure alerts',
          caption: 'A notice when the scooter thinks a tyre is low',
          value: on != false,
          onChanged: ref.read(vehicleProvider.notifier).setTyrePressureAlerts,
        ),
        Padding(
          padding: const EdgeInsets.only(left: 16, bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('Tyre pressure', style: DashText.caption(22, color: DashColors.bone)),
                  const SizedBox(width: 16),
                  Text(status, key: const ValueKey('riding-tyrePressure-status'), style: DashText.value(20, color: color)),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Estimated from the ride, with no pressure sensor: check with a gauge when it says low.',
                style: DashText.caption(20),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 7.1.30's brake-by-wire strength: in PARK only, and not while a regen
/// pick is waiting, as stock shows it. The scooter's own strength is what
/// is selected; a pick shows until it answers.
class BrakeByWireRow extends ConsumerWidget {
  const BrakeByWireRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (parked, strength, gains) =
        ref.watch(vehicleProvider.select((v) => (v.vehicleState == VehicleState.parked, v.bbwStrength, v.bbwGains)));
    final pending = ref.watch(brakeByWireProvider);
    final regenPending = ref.watch(ridingSettingsProvider.select((s) => s.regenPending != null));
    if (regenPending) return const SizedBox.shrink();
    if (ref.watch(brakeByWireFocusProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        Scrollable.ensureVisible(context, alignment: 0.05);
        ref.read(brakeByWireFocusProvider.notifier).done();
      });
    }
    final shown = pending ?? strength;
    return Padding(
      key: const ValueKey('riding-brakeByWire'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Brake by wire strength', style: DashText.caption(22, color: DashColors.bone)),
          const SizedBox(height: 4),
          Text(
            parked ? 'How much the motor helps when you brake.' : 'Change this in Park.',
            key: const ValueKey('riding-brakeByWire-note'),
            style: DashText.caption(20, color: parked ? null : DashColors.warning),
          ),
          const SizedBox(height: 8),
          // Shown, not hidden, out of Park: a row that vanished said nothing
          // about why.
          IgnorePointer(
            ignoring: !parked,
            child: Opacity(
              opacity: parked ? 1 : 0.4,
              child: ChipRow<int>(
                options: const [0, 1, 2, 3],
                value: shown ?? -1,
                label: (i) => brakeByWireLabels[i],
                onSelected: ref.read(brakeByWireProvider.notifier).select,
              ),
            ),
          ),
          if (shown != null && parked) ...[
            const SizedBox(height: 8),
            Text(brakeByWireDescription(shown, gains), style: DashText.caption(20)),
          ],
        ],
      ),
    );
  }
}
