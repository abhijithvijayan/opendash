import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/vehicle_data.dart' show VehicleState;
import '../../providers/mock_provider.dart';
import '../../services/diagnostics_methods.dart';
import '../../services/fault_catalog.dart';
import '../../services/uds_dtc.dart';
import '../../state/active_faults.dart';
import '../../state/dtc_state.dart';
import '../../state/fault_history_state.dart';
import '../../state/riding_lockout.dart';
import '../../state/scooter_capabilities.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/settings_look.dart';
import '../settings/widgets.dart';
import 'battery_tab.dart';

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

String ecuName(DtcEcu e) => switch (e) {
      DtcEcu.bms => 'Battery',
      DtcEcu.mcu => 'Motor controller',
      DtcEcu.vcu => 'Vehicle controller',
    };

/// Faults: what is active now, the one real check (every module asked for
/// its own codes), what the bus says right now, and what this dashboard
/// has seen. Reading only: nothing here clears a code.
class FaultsTab extends ConsumerWidget {
  const FaultsTab({super.key});

  static const gap = BatteryTab.gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(vehicleProvider.select((v) => v.faultActive));
    final code = ref.watch(vehicleProvider.select((v) => v.faultCode));
    final history = ref.watch(faultHistoryProvider);
    final faults = ref.watch(activeFaultsProvider);
    final dtc = ref.watch(dtcReadProvider);
    final riding = ref.watch(ridingLockoutProvider);
    // READY or moving: every module is awake, so one that does not answer
    // is not asleep.
    final awake = ref.watch(vehicleProvider.select((v) => v.vehicleState == VehicleState.ready || v.vehicleState == VehicleState.riding));
    final canRead = ref.watch(scooterCapabilitiesProvider.select((c) => c.diagnostics(DiagMethod.execute)));
    final stored = dtc.all.length;
    return SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.only(top: 4, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Box(
            key: const ValueKey('diag-fault-status'),
            border: active ? DashColors.critical.withValues(alpha: 0.6) : null,
            fill: active ? DashColors.critical.withValues(alpha: 0.08) : null,
            child: Row(
              children: [
                Icon(active ? Icons.error_rounded : Icons.check_circle_rounded, size: 36, color: active ? DashColors.critical : DashColors.eco),
                const SizedBox(width: 18),
                Expanded(
                  child: active
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                // No invented code when the vehicle gave none.
                                Text(code.isEmpty ? 'Fault' : code, key: const ValueKey('diag-active-fault'), style: DashText.value(28)),
                                const SizedBox(width: 14),
                                Flexible(child: Text(code.isEmpty ? 'Active now' : FaultHistoryNotifier.titleFor(code), style: DashText.value(22))),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text('Active now. The scooter clears it once the cause is gone.', style: DashText.caption(DashType.floor)),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('No fault active now', style: DashText.value(26)),
                            const SizedBox(height: 4),
                            Text(
                              !dtc.ran
                                  ? 'Check every module to read the codes they keep.'
                                  : stored == 0
                                      ? 'Every module that answered keeps no codes.'
                                      : '$stored ${stored == 1 ? 'code' : 'codes'} kept from before, below.',
                              style: DashText.caption(DashType.floor),
                            ),
                          ],
                        ),
                ),
                const SizedBox(width: 16),
                if (!canRead)
                  Text("Not on this scooter's software", key: const ValueKey('diag-read-faults-absent'), style: DashText.caption(DashType.floor))
                else
                  Opacity(
                    opacity: riding || dtc.loading ? 0.45 : 1,
                    child: _Button(
                      key: const ValueKey('diag-read-faults'),
                      label: dtc.loading
                          ? 'Checking…'
                          : riding
                              ? 'Stop to check'
                              : 'Check every module',
                      // Still tappable while riding: the notifier refuses and says why.
                      onTap: dtc.loading ? null : () => ref.read(dtcReadProvider.notifier).read(),
                    ),
                  ),
              ],
            ),
          ),
          if (dtc.error != null) ...[
            const SizedBox(height: 8),
            Text('The check did not finish: ${dtc.error}', style: DashText.caption(DashType.floor, color: DashColors.critical)),
          ],
          const SizedBox(height: gap),
          Opacity(
            // Riding: the last check stays for reference, not as news.
            opacity: riding && dtc.ran ? 0.55 : 1,
            child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, ecu) in DtcEcu.values.indexed) ...[
                if (i > 0) const SizedBox(width: gap),
                Expanded(child: _EcuCard(key: ValueKey('diag-ecu-${ecu.name}'), ecu: ecu, result: dtc.results[ecu], ran: dtc.ran, awake: awake)),
              ],
            ],
          ),
          ),
          if (riding && dtc.ran) ...[
            const SizedBox(height: 8),
            Text('The last check, kept for reference. Check again once stopped.', style: DashText.caption(DashType.floor)),
          ],
          if (faults.isNotEmpty) ...[
            const SizedBox(height: gap),
            SectionHeader('Live status bits · CAN (${faults.length})'),
            for (final f in faults)
              SizedBox(
                key: ValueKey('diag-canfault-${f.def.frame}-${f.def.bit}'),
                height: 46,
                child: Row(
                  children: [
                    Container(width: 4, height: 26, color: faultColor(f.severity)),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 96,
                      child: Text(f.component, maxLines: 1, softWrap: false, overflow: TextOverflow.fade, style: DashText.caption(DashType.floor, color: DashColors.ash)),
                    ),
                    Expanded(child: Text(f.title, style: DashText.caption(DashType.floor, color: DashColors.bone))),
                    _Badge(faultSeverityLabel(f.severity), faultColor(f.severity)),
                  ],
                ),
              ),
          ],
          const SizedBox(height: gap),
          _Box(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Seen on this dashboard', style: DashText.value(22))),
                    Text('since OpenDash was installed', style: DashText.caption(DashType.floor)),
                  ],
                ),
                const SizedBox(height: 8),
                if (history.isEmpty)
                  Text(
                    'No faults seen since OpenDash was installed.',
                    key: const ValueKey('diag-fault-history-empty'),
                    style: DashText.caption(DashType.floor),
                  ),
                for (final r in history)
                  Container(
                    key: ValueKey('diag-fault-${r.raisedAt}'),
                    height: 56,
                    decoration: BoxDecoration(border: Border(top: BorderSide(color: DashColors.slate))),
                    child: Row(
                      children: [
                        SizedBox(width: 84, child: Text(r.code.isEmpty ? '—' : r.code, style: DashText.value(20))),
                        Expanded(
                          child: Text(
                            FaultHistoryNotifier.lineFor(r),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: DashText.caption(DashType.floor, color: DashColors.bone),
                          ),
                        ),
                        Text(_faultDate(r.raisedAt), style: DashText.caption(DashType.floor)),
                        const SizedBox(width: 20),
                        r.cleared ? _Badge('Cleared', DashColors.eco) : _Badge('Active', DashColors.critical),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: gap),
          Text(
            'Reading only: nothing here clears a code. The modules keep their own codes until a service clears them, and the list above is what this dashboard has seen.',
            style: DashText.caption(DashType.floor),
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

class _EcuCard extends StatelessWidget {
  const _EcuCard({super.key, required this.ecu, required this.result, required this.ran, required this.awake});
  final DtcEcu ecu;
  final EcuFaultResult? result;
  final bool ran;

  /// The scooter was powered on when this was shown.
  final bool awake;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final n = r?.dtcs.length ?? 0;
    final active = r?.dtcs.any((d) => d.active) ?? false;
    final (word, color) = r == null
        ? (ran ? 'Not read' : 'Not checked yet', DashColors.ash)
        : !r.responded
            ? ('No answer', DashColors.ash)
            : n == 0
                ? ('Clean', DashColors.eco)
                : ('$n ${n == 1 ? 'code' : 'codes'} ${active ? 'active' : 'stored'}', active ? DashColors.critical : DashColors.warning);
    return _Box(
      border: n > 0 ? color.withValues(alpha: 0.6) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(ecuName(ecu), style: DashText.value(22))),
              Text(ecu.name.toUpperCase(), style: DashText.caption(DashType.floor)),
            ],
          ),
          const SizedBox(height: 6),
          Text(word, style: DashText.value(24, color: color)),
          if (r != null && !r.responded) ...[
            const SizedBox(height: 4),
            // A Gen 3 answered nothing while READY and was told to power
            // on (issue #17).
            Text(
              awake
                  ? 'It did not answer with the scooter on. Reading modules may not work on this scooter yet.'
                  : 'Asleep or off: power the scooter on and check again.',
              key: ValueKey('diag-ecu-silent-${ecu.name}'),
              style: DashText.caption(DashType.floor),
            ),
          ],
          for (final d in r?.dtcs ?? const <Dtc>[]) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.only(top: 10),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: DashColors.slate))),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 76, child: Text(d.code, style: DashText.value(20))),
                  Expanded(child: Text(d.description, style: DashText.caption(DashType.floor, color: DashColors.bone))),
                  const SizedBox(width: 8),
                  _Badge(d.active ? 'Active' : 'Stored', d.active ? DashColors.critical : DashColors.ash),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({super.key, required this.child, this.border, this.fill});
  final Widget child;
  final Color? border;
  final Color? fill;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(DashSpace.cardPad),
        decoration: BoxDecoration(
          color: fill ?? DashColors.inkLift,
          borderRadius: BorderRadius.circular(SettingsLook.of(context).radius ?? DashRadius.card),
          border: Border.all(color: border ?? DashColors.slate, width: 1.5),
        ),
        child: child,
      );
}

class _Button extends StatelessWidget {
  const _Button({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        child: Container(
          height: DashTouch.control,
          padding: const EdgeInsets.symmetric(horizontal: 28),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: DashColors.bone, borderRadius: BorderRadius.circular(DashTouch.control / 2)),
          child: Text(label, style: DashText.value(20, color: DashColors.ink)),
        ),
      );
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
