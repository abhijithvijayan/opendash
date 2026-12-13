import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../state/crash_recovery.dart';
import '../../state/fault_history_state.dart';
import '../../state/format_settings.dart';
import '../../state/overlay_state.dart';
import '../../state/riding_lockout.dart';
import '../../state/view_keep.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../widgets/overlays/alert_overlay.dart';
import '../../widgets/overlays/call_overlay.dart';
import '../../widgets/status_bar/overlay_toolbar.dart';
import '../../widgets/status_bar/status_bar.dart';
import '../settings/settings_look.dart';
import '../settings/widgets.dart';
import '../../theme/tokens.dart';
import 'battery_tab.dart';
import 'cells_page.dart';
import 'overview_tab.dart';
import 'system_tab.dart';
import '../../services/diagnostics_methods.dart';
import '../../state/scooter_capabilities.dart';
import '../../services/analytics_logger.dart';
import '../../services/fault_catalog.dart';
import '../../services/uds_dtc.dart';
import '../../state/active_faults.dart';
import '../../state/dtc_state.dart';

enum DiagTab {
  overview('Overview'),
  battery('Battery'),
  liveData('Live data'),
  faultCodes('Faults'),
  system('System');

  const DiagTab(this.label);
  final String label;
}

final diagTabProvider = NotifierProvider<DiagTabNotifier, DiagTab>(DiagTabNotifier.new);

class DiagTabNotifier extends Notifier<DiagTab> {
  @override
  DiagTab build() => DiagTab.overview;
  void set(DiagTab t) => state = t;
}

/// The Cells page over the Battery page. Back to Battery whenever the page
/// changes or Diagnostics closes, so it never greets a rider who did not
/// ask for it.
final diagCellsOpenProvider = NotifierProvider<DiagCellsNotifier, bool>(DiagCellsNotifier.new);

class DiagCellsNotifier extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(diagTabProvider, (_, _) => close());
    ref.listen(diagnosticsOpenProvider, (_, _) => close());
    return false;
  }

  void open() {
    uiTap('diag-open-cells');
    state = true;
  }

  void close() => state = false;
}

/// Battery deep-dive, live readouts and fault codes. Closes on the riding
/// lockout like every other overlay.
class DiagnosticsScreen extends ConsumerWidget {
  const DiagnosticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(diagnosticsOpenProvider);
    final tab = ref.watch(diagTabProvider);
    final shift = ref.watch(alertBannerShiftProvider) + ref.watch(callBarShiftProvider);
    return AnimatedPositioned(
      duration: DashMotion.normal,
      curve: Curves.easeOutCubic,
      left: open ? 0 : 1280,
      top: shift,
      width: 1280,
      height: 768 - shift,
      child: ViewKeep(id: 'diagnostics', reset: (open, tab), child: open ? const _Body() : const SizedBox.shrink()),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(diagTabProvider);
    final cellsOpen = ref.watch(diagCellsOpenProvider);
    // While riding the full status bar is back, so the body drops under it
    // and carries its own back arrow: the toolbar is not there to close it.
    final toolbar = ref.watch(overlayToolbarVisibleProvider);
    final inset = toolbar ? 0.0 : StatusBar.height - OverlayToolbar.height;
    return ColoredBox(
      key: const ValueKey('diag-body'),
      color: DashColors.ink,
      child: Stack(
        children: [
          // Each tab's padding is its share of the gap, so the labels stand
          // one gap apart and the first lines up with the page under it.
          Positioned(
            left: toolbar ? DashSpace.gutter - _Tab.pad : DashSpace.gutter,
            top: DashSpace.overlayTop + inset,
            child: Row(
              children: [
                if (!toolbar)
                  BackArrow(key: const ValueKey('diag-back'), onTap: ref.read(diagnosticsOpenProvider.notifier).close),
                for (final t in DiagTab.values)
                  _Tab(
                    key: ValueKey('diag-tab-${t.name}'),
                    label: t.label,
                    active: tab == t,
                    onTap: () {
                      uiTap('diag-tab', {'tab': t.name});
                      ref.read(diagTabProvider.notifier).set(t);
                    },
                  ),
              ],
            ),
          ),
          // Keyed: the back arrow joins the tab row when a ride starts, and
          // without a key the page was built again, back at the top.
          Positioned(
            key: const ValueKey('diag-page'),
            left: DashSpace.gutter,
            right: DashSpace.gutter,
            // Under the tab row's whole touch height, not its text: at 56 the
            // page began 4 px under the underline, and a scrolled page was cut
            // off against it (seen in Apex, true of every theme).
            top: DashSpace.overlayTop + DashTouch.control + 8 + inset,
            bottom: DashSpace.bodyBottom,
            child: AnimatedSwitcher(
              duration: DashMotion.fast,
              switchInCurve: Curves.linear,
              switchOutCurve: Curves.linear,
              transitionBuilder: DashMotion.fadeThrough,
              // The default centres a page shorter than the space: Fault
              // codes and Connections began 85 px lower than Battery.
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [...previous, ?current],
              ),
              child: KeyedSubtree(
                key: PageStorageKey('diag-${tab.name}${cellsOpen ? '-cells' : ''}'),
                child: switch (tab) {
                  DiagTab.overview => const OverviewTab(key: ValueKey('overview')),
                  DiagTab.battery => cellsOpen ? const CellsPage(key: ValueKey('cells')) : const BatteryTab(key: ValueKey('battery')),
                  DiagTab.liveData => const _LiveData(key: ValueKey('live')),
                  DiagTab.faultCodes => const _FaultCodes(key: ValueKey('faults')),
                  DiagTab.system => const SystemTab(key: ValueKey('system')),
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({super.key, required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  /// Touch room on each side of the label: half the 32 px between labels,
  /// and enough to make the shortest ("Battery", 63 px) an 80 px target.
  static const pad = 16.0;

  @override
  Widget build(BuildContext context) {
    final s = SettingsLook.of(context);
    final on = s.fontFamily == null ? DashColors.bone : s.accentColor;
    return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: DashTouch.min, minHeight: DashTouch.control),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: pad),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(s.cased(label), style: s.label(DashText.value(20, color: active ? on : DashColors.ash), 22)),
                  ),
                  AnimatedContainer(
                    duration: DashMotion.fast,
                    height: 2,
                    width: active ? 48 : 0,
                    color: s.accentColor,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
  }
}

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
  ('Powertrain', [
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
  ('Vehicle', [
    _Readout('Drive Mode', '', (v) => v.driveMode.label),
    _Readout('Vehicle State', '', (v) => v.vehicleState.name),
    _Readout('Lock State', '', (v) => lockStateLabel(v.lockState)),
    _Readout('Motor Temp', '°C', (v) => v.motorTempKnown ? v.motorTemp : '—', measure: _Measure.temperature),
    _Readout('Incline', '°', (v) => v.inclinationDegrees ?? '—'),
  ]),
  ('Indicators', [
    _Readout('Turn Left', '', (v) => v.turnLeft, boolean: true),
    _Readout('Turn Right', '', (v) => v.turnRight, boolean: true),
    _Readout('High Beam', '', (v) => v.highBeam, boolean: true),
    _Readout('Side Stand', '', (v) => v.sideStand, boolean: true),
    _Readout('Trunk Open', '', (v) => v.trunkOpen, boolean: true),
  ]),
  // Live rider inputs off CAN (0x113/0x15B): a stuck throttle or a brake that
  // never registers shows here. '—' until the frames arrive.
  ('Rider inputs', [
    _Readout('Throttle', 'V', (v) => v.liveInputs?.throttleV ?? '—', decimals: 2),
    _Readout('MCU Voltage', 'V', (v) => v.liveInputs?.mcuVoltage ?? '—', decimals: 1),
    _Readout('Front Brake', '', (v) => v.liveInputs?.frontBrake ?? '—', boolean: true),
    _Readout('Rear Brake', '', (v) => v.liveInputs?.rearBrake ?? '—', boolean: true),
  ]),
  // Motor-electrical telemetry (0x223/0x224).
  ('Motor electrical', [
    _Readout('Motor Current', 'A', (v) => v.liveInputs?.motorCurrent ?? '—'),
    _Readout('MCU DC Current', 'A', (v) => v.liveInputs?.mcuDcCurrent ?? '—', decimals: 1),
    // Null until it has once read other than 0: on Gen 1 it never does.
    _Readout('Motor Freq.', 'Hz', (v) => v.liveInputs?.motorFrequency ?? '—',
        shown: (v) => v.liveInputs?.motorFrequency != null),
  ]),
  // Handlebar switch clusters (0x6AC left / 0x6AD right): press a button and
  // watch it register — the way to spot a dead switch cluster.
  ('Handlebar switches', [
    _Readout('Beam', '', (v) => v.liveInputs?.beam ?? '—', boolean: true),
    _Readout('Left Ind.', '', (v) => v.liveInputs?.leftIndicator ?? '—', boolean: true),
    _Readout('Right Ind.', '', (v) => v.liveInputs?.rightIndicator ?? '—', boolean: true),
    _Readout('Horn', '', (v) => v.liveInputs?.horn ?? '—', boolean: true),
    _Readout('Cruise', '', (v) => v.liveInputs?.cruise ?? '—', boolean: true),
    _Readout('Mode Btn', '', (v) => v.liveInputs?.driveModeBtn ?? '—', boolean: true),
  ]),
];

/// HHMIS's lock state as the model keeps it: 4 locked, 0 not.
String lockStateLabel(int s) => switch (s) {
      4 => 'Locked',
      0 => 'Unlocked',
      _ => 'State $s',
    };

class _LiveData extends ConsumerWidget {
  const _LiveData({super.key});

  static const columns = 4;
  static const spacing = BatteryTab.gap;

  /// The Battery tab's tile height, so a readout is one size on every tab.
  static const cardHeight = 72.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(vehicleProvider);
    final useMiles = ref.watch(useMilesProvider);
    final useF = ref.watch(useFahrenheitProvider);
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (title, items) in readoutGroups) ...[
                SectionHeader(title),
                Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final r in items)
                      if (r.shown?.call(v) ?? true)
                      SizedBox(
                        width: w,
                        height: cardHeight,
                        child: _ReadoutCard(key: ValueKey('diag-${r.label}'), readout: r, data: v, useMiles: useMiles, useFahrenheit: useF),
                      ),
                  ],
                ),
                const SizedBox(height: BatteryTab.gap),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ReadoutCard extends StatelessWidget {
  const _ReadoutCard({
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
    Widget value;
    if (readout.boolean && raw is bool) {
      value = Text(raw ? 'ON' : 'OFF', style: DashText.value(28, color: raw ? DashColors.eco : DashColors.ash));
    } else if (raw is num) {
      // The value as it is, not eased toward it: this page is for reading
      // what the scooter says now.
      value = Text(raw.toStringAsFixed(readout.decimals), style: DashText.value(28));
    } else {
      value = Text('$raw', style: DashText.value(22));
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      decoration: BoxDecoration(color: DashColors.inkLift, borderRadius: BorderRadius.circular(DashRadius.card)),
      child: Stack(
        children: [
          Positioned(left: 0, top: 0, child: Text(readout.label, style: DashText.caption(DashType.floor))),
          Positioned(right: 0, top: 0, child: Text(unit, style: DashText.caption(DashType.floor))),
          Align(alignment: Alignment.bottomCenter, child: value),
        ],
      ),
    );
  }
}

Color faultColor(FaultSeverity s) => switch (s) {
      FaultSeverity.critical || FaultSeverity.error => DashColors.critical,
      FaultSeverity.warning => DashColors.warning,
      FaultSeverity.info => DashColors.ash,
    };

String faultSeverityLabel(FaultSeverity s) => switch (s) {
      FaultSeverity.critical => 'Critical',
      FaultSeverity.error => 'Error',
      FaultSeverity.warning => 'Warning',
      FaultSeverity.info => 'Info',
    };

class _FaultCodes extends ConsumerWidget {
  const _FaultCodes({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(vehicleProvider.select((v) => v.faultActive));
    final code = ref.watch(vehicleProvider.select((v) => v.faultCode));
    final history = ref.watch(faultHistoryProvider);
    final faults = ref.watch(activeFaultsProvider);
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 72,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(color: DashColors.inkLift, borderRadius: BorderRadius.circular(DashRadius.card)),
            child: Row(
              children: active
                  ? [
                      Icon(Icons.error_rounded, size: 26, color: DashColors.critical),
                      const SizedBox(width: 14),
                      // No invented code when the vehicle gave none.
                      Text(code.isEmpty ? 'Fault' : code, key: const ValueKey('diag-active-fault'), style: DashText.value(20)),
                      const SizedBox(width: 12),
                      Text(code.isEmpty ? 'Active' : FaultHistoryNotifier.titleFor(code), style: DashText.caption(DashType.floor)),
                      const Spacer(),
                      _Badge('Active', DashColors.critical),
                    ]
                  : [
                      Icon(Icons.check_circle_rounded, size: 26, color: DashColors.eco),
                      const SizedBox(width: 14),
                      Text('No active faults', style: DashText.value(18)),
                    ],
            ),
          ),
          const SizedBox(height: BatteryTab.gap),
          _EcuFaultRead(),
          if (faults.isNotEmpty) ...[
            const SizedBox(height: BatteryTab.gap),
            SectionHeader('Live status bits · CAN (${faults.length})'),
            for (final f in faults)
              SizedBox(
                key: ValueKey('diag-canfault-${f.def.frame}-${f.def.bit}'),
                height: 46,
                child: Row(
                  children: [
                    Container(width: 4, height: 26, color: faultColor(f.severity)),
                    const SizedBox(width: 12),
                    SizedBox(width: 72, child: Text(f.component, style: DashText.caption(DashType.floor, color: DashColors.ash))),
                    Expanded(child: Text(f.title, style: DashText.caption(DashType.floor, color: DashColors.bone))),
                    _Badge(faultSeverityLabel(f.severity), faultColor(f.severity)),
                  ],
                ),
              ),
          ],
          // A paragraph of its own: the gap and a header's 12.
          const SizedBox(height: BatteryTab.gap * 2),
          Text(
            'Read only. The list is what this dashboard has seen, not the vehicle\'s own fault memory.',
            style: DashText.caption(DashType.floor, color: DashColors.ash),
          ),
          const SizedBox(height: BatteryTab.gap),
          const SectionHeader('History'),
          if (history.isEmpty)
            Text(
              'No faults seen since OpenDash was installed.',
              key: const ValueKey('diag-fault-history-empty'),
              style: DashText.caption(DashType.floor),
            ),
          for (final r in history)
            SizedBox(
              key: ValueKey('diag-fault-${r.raisedAt}'),
              height: 64,
              child: Row(
                children: [
                  SizedBox(width: 72, child: Text(r.code.isEmpty ? '—' : r.code, style: DashText.value(18))),
                  Expanded(child: Text(r.title, style: DashText.caption(DashType.floor, color: DashColors.bone))),
                  Text(_faultDate(r.raisedAt), style: DashText.caption(DashType.floor)),
                  const SizedBox(width: 20),
                  r.cleared ? _Badge('Cleared', DashColors.eco) : _Badge('Active', DashColors.critical),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _faultDate(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

/// The authoritative fault read — queries each ECU over UDS on demand and
/// lists its real trouble codes (active vs stored), like Ola's own app.
class _EcuFaultRead extends ConsumerWidget {
  const _EcuFaultRead();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dtc = ref.watch(dtcReadProvider);
    final riding = ref.watch(ridingLockoutProvider);
    final canRead = ref.watch(scooterCapabilitiesProvider.select((c) => c.diagnostics(DiagMethod.execute)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const SectionHeader('ECU faults'),
            const Spacer(),
            if (!canRead)
              Text("Not on this scooter's software", key: const ValueKey('diag-read-faults-absent'), style: DashText.caption(20, color: DashColors.ash))
            else
            GestureDetector(
              key: const ValueKey('diag-read-faults'),
              // Still tappable while riding: the notifier refuses and says why.
              onTap: dtc.loading ? null : () => ref.read(dtcReadProvider.notifier).read(),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(color: DashColors.inkLift, borderRadius: BorderRadius.circular(DashRadius.card)),
                child: Text(
                  dtc.loading ? 'Reading…' : riding ? 'Stop to read' : 'Read live',
                  style: DashText.value(18, color: riding ? DashColors.ash : DashColors.bone),
                ),
              ),
            ),
          ],
        ),
        if (dtc.error != null)
          Text('Read failed: ${dtc.error}', style: DashText.caption(DashType.floor, color: DashColors.critical)),
        for (final ecu in DtcEcu.values)
          if (dtc.results[ecu] case final r?) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 2),
              child: Row(
                children: [
                  Text(ecu.name.toUpperCase(), style: DashText.caption(DashType.floor, color: DashColors.ash)),
                  const SizedBox(width: 10),
                  if (!r.responded)
                    Text('no response — power on to read', style: DashText.caption(DashType.floor, color: DashColors.ash))
                  else if (r.dtcs.isEmpty)
                    Text('clean', style: DashText.caption(DashType.floor, color: DashColors.eco)),
                ],
              ),
            ),
            for (final d in r.dtcs)
              SizedBox(
                height: 40,
                child: Row(
                  children: [
                    SizedBox(width: 76, child: Text(d.code, style: DashText.value(18))),
                    Expanded(child: Text(d.description, style: DashText.caption(DashType.floor, color: DashColors.bone))),
                    _Badge(d.active ? 'Active' : 'Stored', d.active ? DashColors.critical : DashColors.ash),
                  ],
                ),
              ),
          ],
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(border: Border.all(color: color, width: 1.5), borderRadius: BorderRadius.circular(DashRadius.chip)),
        child: Text(text, style: DashText.caption(DashType.floor, color: color)),
      );
}
