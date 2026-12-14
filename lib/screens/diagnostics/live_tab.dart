import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../state/format_settings.dart';
import '../../state/switch_test.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/settings_look.dart';
import '../settings/widgets.dart';
import 'battery_tab.dart';

/// A readout the unit settings convert: its value is stored in km, km/h
/// or degC.
enum _Measure { speed, distance, temperature }

class _Readout {
  const _Readout(this.label, this.unit, this.read, {this.boolean = false, this.decimals = 0, this.shown, this.measure});
  final String label;
  final String unit;
  final Object Function(VehicleData v) read;
  final bool boolean;
  final int decimals;
  final _Measure? measure;

  /// Null: always on the page.
  final bool Function(VehicleData v)? shown;
}

/// Readouts in scannable groups; the flat grid of seventeen was not.
final readoutGroups = <(String, List<_Readout>)>[
  ('Moving', [
    _Readout('Speed', 'km/h', (v) => v.speed, measure: _Measure.speed),
    _Readout('RPM', 'rpm', (v) => v.rpm * VehicleData.rpmUnit),
    _Readout('Power', 'kW', (v) => v.power, decimals: 1),
    _Readout('Torque', 'Nm', (v) => v.torque),
  ]),
  ('Battery', [
    _Readout('Battery SoC', '%', (v) => v.socKnown ? v.batterySoc : '—'),
    _Readout('Battery Temp', '°C', (v) => v.batteryTempKnown ? v.batteryTemp : '—', measure: _Measure.temperature),
    _Readout('Regen Range', 'km', (v) => v.regenRangeKm, decimals: 1, measure: _Measure.distance),
    _Readout('Range', 'km', (v) => v.rangeKnown ? v.range : '—', measure: _Measure.distance),
  ]),
  ('Scooter', [
    _Readout('Drive Mode', '', (v) => v.driveMode.label),
    _Readout('Vehicle State', '', (v) => v.vehicleState.name),
    _Readout('Lock State', '', (v) => lockStateLabel(v.lockState)),
    _Readout('Motor Temp', '°C', (v) => v.motorTempKnown ? v.motorTemp : '—', measure: _Measure.temperature),
    _Readout('Incline', '°', (v) => v.inclinationDegrees ?? '—'),
  ]),
  ('Lights', [
    _Readout('Turn Left', '', (v) => v.turnLeft, boolean: true),
    _Readout('Turn Right', '', (v) => v.turnRight, boolean: true),
    _Readout('High Beam', '', (v) => v.highBeam, boolean: true),
    _Readout('Side Stand', '', (v) => v.sideStand, boolean: true),
    _Readout('Trunk Open', '', (v) => v.trunkOpen, boolean: true),
  ]),
  // Off the bus (0x113/0x15B, 0x223/0x224): a stuck throttle shows here.
  // '—' until the frames arrive.
  ('Electrical', [
    _Readout('Throttle', 'V', (v) => v.liveInputs?.throttleV ?? '—', decimals: 2),
    _Readout('MCU Voltage', 'V', (v) => v.liveInputs?.mcuVoltage ?? '—', decimals: 1),
    _Readout('Motor Current', 'A', (v) => v.liveInputs?.motorCurrent ?? '—'),
    _Readout('MCU DC Current', 'A', (v) => v.liveInputs?.mcuDcCurrent ?? '—', decimals: 1),
    // Null until it has once read other than 0: on Gen 1 it never does.
    _Readout('Motor Freq.', 'Hz', (v) => v.liveInputs?.motorFrequency ?? '—',
        shown: (v) => v.liveInputs?.motorFrequency != null),
  ]),
];

/// HHMIS's lock state as the model keeps it: 4 locked, 0 not.
String lockStateLabel(int s) => switch (s) {
      4 => 'Locked',
      0 => 'Unlocked',
      _ => 'State $s',
    };

/// What the scooter says now: the handlebar switches to test by hand on
/// the left, every readout in small groups on the right.
class LiveTab extends ConsumerStatefulWidget {
  const LiveTab({super.key});

  static const panelWidth = 520.0;

  @override
  ConsumerState<LiveTab> createState() => _LiveTabState();
}

class _LiveTabState extends ConsumerState<LiveTab> {
  @override
  void initState() {
    super.initState();
    // A fresh test each time the page opens.
    Future.microtask(() {
      if (mounted) ref.read(switchTestProvider.notifier).reset(current: ref.read(vehicleProvider).liveInputs);
    });
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(vehicleProvider);
    final useMiles = ref.watch(useMilesProvider);
    final useF = ref.watch(useFahrenheitProvider);
    final worked = ref.watch(switchTestProvider);
    return SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: LiveTab.panelWidth, child: _SwitchPanel(inputs: v.liveInputs, worked: worked)),
          const SizedBox(width: BatteryTab.gap * 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (title, items) in readoutGroups)
                  if (items.any((r) => r.shown?.call(v) ?? true)) ...[
                    SectionHeader(title),
                    if (title == 'Lights')
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [for (final r in items) _LightChip(key: ValueKey('diag-${r.label}'), label: r.label, on: r.read(v) == true)],
                      )
                    else
                      for (final r in items)
                        if (r.shown?.call(v) ?? true)
                          _ReadoutRow(key: ValueKey('diag-${r.label}'), readout: r, data: v, useMiles: useMiles, useFahrenheit: useF),
                    const SizedBox(height: BatteryTab.gap),
                  ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SwitchPanel extends StatelessWidget {
  const _SwitchPanel({required this.inputs, required this.worked});
  final LiveInputs? inputs;
  final Set<SwitchKind> worked;

  @override
  Widget build(BuildContext context) {
    final tried = SwitchKind.values.where((k) => switchState(k, inputs, worked) != SwitchState.untried && inputs != null).length;
    return Container(
      key: const ValueKey('diag-switch-test'),
      padding: const EdgeInsets.all(DashSpace.cardPad),
      decoration: BoxDecoration(
        color: DashColors.inkLift,
        borderRadius: BorderRadius.circular(SettingsLook.of(context).radius ?? DashRadius.card),
        border: Border.all(color: DashColors.slate, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Test your switches', style: DashText.value(22))),
              Text(inputs == null ? 'No signal yet' : '$tried of ${SwitchKind.values.length} tried',
                  key: const ValueKey('diag-switch-tried'), style: DashText.caption(DashType.floor)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Press each switch on the handlebar. Its key lights while you hold it and stays ticked once it has worked.',
            style: DashText.caption(DashType.floor),
          ),
          const SizedBox(height: 14),
          for (var r = 0; r < SwitchKind.values.length; r += 2) ...[
            if (r > 0) const SizedBox(height: 12),
            Row(
              children: [
                for (final (i, k) in SwitchKind.values.skip(r).take(2).indexed) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(child: _SwitchKey(key: ValueKey('diag-switch-${k.name}'), kind: k, state: switchState(k, inputs, worked))),
                ],
              ],
            ),
          ],
          const SizedBox(height: 14),
          Text(
            inputs == null
                ? 'Nothing has come from the handlebar switches since OpenDash started. With the scooter awake, every key here answers to its switch.'
                : 'A switch that never lights when pressed is the one to check: its wiring or the switch itself.',
            style: DashText.caption(DashType.floor),
          ),
        ],
      ),
    );
  }
}

class _SwitchKey extends StatelessWidget {
  const _SwitchKey({super.key, required this.kind, required this.state});
  final SwitchKind kind;
  final SwitchState state;

  @override
  Widget build(BuildContext context) {
    final (fill, border, word, wordColor) = switch (state) {
      SwitchState.pressed => (DashColors.eco.withValues(alpha: 0.18), DashColors.eco, 'Pressed', DashColors.eco),
      SwitchState.worked => (DashColors.ink, DashColors.eco.withValues(alpha: 0.5), 'Worked', DashColors.eco),
      SwitchState.untried => (DashColors.ink, DashColors.slate, 'Press it', DashColors.ash),
      SwitchState.noSignal => (Colors.transparent, DashColors.slate, 'No signal', DashColors.ash),
    };
    return AnimatedContainer(
      duration: DashMotion.fast,
      height: 80,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(DashRadius.card),
        border: Border.all(color: border, width: 2),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(kind.label, style: DashText.value(21), maxLines: 1, overflow: TextOverflow.ellipsis),
          Row(
            children: [
              if (state == SwitchState.worked) ...[Icon(Icons.check_rounded, size: 20, color: wordColor), const SizedBox(width: 4)],
              Text(word, style: DashText.caption(DashType.floor, color: wordColor)),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReadoutRow extends StatelessWidget {
  const _ReadoutRow({
    super.key,
    required this.readout,
    required this.data,
    required this.useMiles,
    required this.useFahrenheit,
  });
  final _Readout readout;
  final VehicleData data;
  final bool useMiles;
  final bool useFahrenheit;

  @override
  Widget build(BuildContext context) {
    final read = readout.read(data);
    final raw = read is num
        ? switch (readout.measure) {
            _Measure.speed || _Measure.distance => toDisplayDistanceD(read.toDouble(), useMiles),
            _Measure.temperature => toDisplayTemp(read.round(), useFahrenheit),
            null => read,
          }
        : read;
    final unit = switch (readout.measure) {
      _Measure.speed => speedUnit(useMiles),
      _Measure.distance => distanceUnit(useMiles),
      _Measure.temperature => tempUnit(useFahrenheit),
      null => readout.unit,
    };
    // The value as it is, not eased toward it: this page is for reading
    // what the scooter says now.
    final Widget value = readout.boolean && raw is bool
        ? Text(raw ? 'ON' : 'OFF', style: DashText.value(22, color: raw ? DashColors.eco : DashColors.ash))
        : Text(raw is num ? raw.toStringAsFixed(readout.decimals) : '$raw', style: DashText.value(22));
    return Container(
      height: 44,
      decoration: BoxDecoration(border: Border(top: BorderSide(color: DashColors.slate))),
      child: Row(
        children: [
          Expanded(child: Text(readout.label, style: DashText.caption(DashType.floor))),
          value,
          if (unit.isNotEmpty) ...[
            const SizedBox(width: 6),
            SizedBox(width: 52, child: Text(unit, style: DashText.caption(DashType.floor))),
          ] else
            const SizedBox(width: 58),
        ],
      ),
    );
  }
}

/// A light or the stand as a word: lit when on, quiet when off.
class _LightChip extends StatelessWidget {
  const _LightChip({super.key, required this.label, required this.on});
  final String label;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final text = switch (label) {
      'Turn Left' => on ? 'Left on' : 'Left off',
      'Turn Right' => on ? 'Right on' : 'Right off',
      'High Beam' => on ? 'High beam on' : 'High beam off',
      'Side Stand' => on ? 'Stand down' : 'Stand up',
      'Trunk Open' => on ? 'Trunk open' : 'Trunk shut',
      _ => '$label ${on ? 'on' : 'off'}',
    };
    final color = label == 'High Beam' ? DashColors.normal : (label == 'Side Stand' || label == 'Trunk Open' ? DashColors.warning : DashColors.eco);
    return AnimatedContainer(
      duration: DashMotion.fast,
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: on ? color.withValues(alpha: 0.16) : null,
        borderRadius: BorderRadius.circular(DashRadius.button),
        border: Border.all(color: on ? color : DashColors.slate, width: 1.5),
      ),
      child: Text(text, style: DashText.caption(DashType.floor, color: on ? DashColors.bone : DashColors.ash)),
    );
  }
}
