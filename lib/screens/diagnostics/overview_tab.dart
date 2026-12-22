import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/battery_diagnostics.dart';
import '../../providers/battery_diagnostics_provider.dart';
import '../../providers/mock_provider.dart';
import '../../services/analytics_logger.dart';
import '../../services/diagnostics_methods.dart';
import '../../services/memory_stats.dart';
import '../../state/active_faults.dart';
import '../../state/battery_health_state.dart';
import '../../state/cell_verdict.dart';
import '../../state/diag_overview.dart';
import '../../state/dtc_state.dart';
import '../../state/riding_lockout.dart';
import '../../state/scooter_capabilities.dart';
import '../../state/storage_wear_state.dart';
import '../../state/switch_test.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/settings_look.dart';
import 'battery_tab.dart';
import 'cell_deviation_chart.dart';
import 'diagnostics_screen.dart' show diagTabProvider, DiagTab;
import 'system_tab.dart' show diagSystemFocusProvider, SystemFocus;

/// The first page: is the scooter fine? One line that answers, then a card
/// for each part with a word and a number; a card opens its page.
class OverviewTab extends ConsumerStatefulWidget {
  const OverviewTab({super.key});

  /// The links' health is read, not watched: look again this often.
  static const refresh = Duration(seconds: 2);

  @override
  ConsumerState<OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends ConsumerState<OverviewTab> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(OverviewTab.refresh, (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  LinkState _scooterLink() {
    final h = ref.read(vehicleProvider.notifier).health;
    if (h == null) return LinkState.mock;
    return h.connectedForMicros == null || h.stale ? LinkState.problem : LinkState.good;
  }

  LinkState _busLink(bool busReadable) {
    final g = ref.read(batteryDiagnosticsProvider.notifier).health;
    if (g == null) return LinkState.mock;
    if (!busReadable) return LinkState.good;
    return g.connected && g.receivingFrames ? LinkState.good : LinkState.attention;
  }

  void _open(DiagCardId id) {
    uiTap('diag-card', {'card': id.name});
    HapticFeedback.selectionClick();
    final tab = switch (id) {
      DiagCardId.battery => DiagTab.battery,
      DiagCardId.motor || DiagCardId.switches => DiagTab.liveData,
      DiagCardId.faults => DiagTab.faultCodes,
      DiagCardId.links || DiagCardId.headUnit => DiagTab.system,
    };
    if (id == DiagCardId.headUnit) ref.read(diagSystemFocusProvider.notifier).set(SystemFocus.memory);
    ref.read(diagTabProvider.notifier).set(tab);
  }

  void _check(bool riding) {
    uiTap('diag-overview-check');
    // Riding: the read itself refuses and says why.
    if (!riding) ref.read(diagTabProvider.notifier).set(DiagTab.faultCodes);
    ref.read(dtcReadProvider.notifier).read();
  }

  @override
  Widget build(BuildContext context) {
    final d = ref.watch(batteryDiagnosticsProvider);
    final health = ref.watch(batteryHealthProvider);
    final caps = ref.watch(scooterCapabilitiesProvider);
    final busReadable = caps.diagnostics(DiagMethod.init);
    final canRead = caps.diagnostics(DiagMethod.execute);
    final riding = ref.watch(ridingLockoutProvider);
    final v = ref.watch(vehicleProvider);
    final o = diagOverview(OverviewInputs(
      cells: cellVerdict(d, busReadable: busReadable, warning: health.cellWarning, snapshots: health.snapshots),
      vehicle: v,
      canFaults: [for (final f in ref.watch(activeFaultsProvider)) f.severity],
      scooterLink: _scooterLink(),
      busLink: _busLink(busReadable),
      availableMb: MemoryStats.instance.latest['system_mem_available_mb'] as int?,
      wear: ref.watch(storageWearProvider),
      switchesTried: ref.watch(switchTestProvider).length,
    ));
    final first = o.needLook.firstOrNull;
    final worst = o.worst;
    final partial = worst == DiagHealth.good && o.unread.isNotEmpty;
    final bandColor = switch (worst) {
      DiagHealth.problem => DashColors.critical,
      DiagHealth.attention => DashColors.warning,
      _ => partial ? DashColors.ash : DashColors.eco,
    };
    final radius = SettingsLook.of(context).radius ?? DashRadius.card;
    return SingleChildScrollView(
      key: const ValueKey('diag-overview'),
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.only(top: 4, bottom: 16),
      child: Column(
        children: [
          Container(
            key: const ValueKey('diag-overview-status'),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
            decoration: BoxDecoration(
              color: bandColor.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: bandColor.withValues(alpha: 0.5), width: 1.5),
            ),
            child: Row(
              children: [
                Icon(worst != DiagHealth.good ? Icons.warning_amber_rounded : partial ? Icons.info_outline_rounded : Icons.check_circle_outline_rounded, size: 44, color: bandColor),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(o.headline, style: DashText.value(30)),
                      const SizedBox(height: 4),
                      Text(o.subline, maxLines: 2, overflow: TextOverflow.ellipsis, style: DashText.caption(DashType.floor)),
                    ],
                  ),
                ),
                if (first != null) ...[
                  const SizedBox(width: 16),
                  GestureDetector(
                    key: const ValueKey('diag-overview-see'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _open(first.id),
                    child: Container(
                      height: DashTouch.control,
                      padding: const EdgeInsets.symmetric(horizontal: 26),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: DashColors.bone, borderRadius: BorderRadius.circular(DashTouch.control / 2)),
                      child: Text('See ${first.title.toLowerCase()}', style: DashText.value(20, color: DashColors.ink)),
                    ),
                  ),
                ] else if (canRead) ...[
                  const SizedBox(width: 16),
                  Opacity(
                    opacity: riding ? 0.45 : 1,
                    child: GestureDetector(
                      key: const ValueKey('diag-overview-check'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _check(riding),
                      child: Container(
                        height: DashTouch.control,
                        padding: const EdgeInsets.symmetric(horizontal: 26),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: DashColors.slate,
                          borderRadius: BorderRadius.circular(DashTouch.control / 2),
                        ),
                        child: Text(
                          riding ? 'Stop to check' : 'Check every module',
                          style: DashText.value(20, color: DashColors.bone),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: BatteryTab.gap),
          for (var r = 0; r < o.cards.length; r += 3) ...[
            if (r > 0) const SizedBox(height: BatteryTab.gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, c) in o.cards.skip(r).take(3).indexed) ...[
                    if (i > 0) const SizedBox(width: BatteryTab.gap),
                    Expanded(
                      child: _Card(
                        key: ValueKey('diag-card-${c.id.name}'),
                        card: c,
                        onTap: () => _open(c.id),
                        extra: c.id == DiagCardId.battery && d.cells.isNotEmpty
                            ? _MiniCells(cells: d.cells)
                            : c.heat != null
                                ? _HeatScale(key: const ValueKey('diag-motor-heat'), heat: c.heat!)
                                : null,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({super.key, required this.card, required this.onTap, this.extra});
  final DiagCard card;
  final VoidCallback onTap;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final c = card;
    final color = switch (c.health) {
      DiagHealth.good => DashColors.eco,
      DiagHealth.attention => DashColors.warning,
      DiagHealth.problem => DashColors.critical,
      DiagHealth.unknown => DashColors.ash,
    };
    final flagged = c.health == DiagHealth.attention || c.health == DiagHealth.problem;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 180),
        padding: const EdgeInsets.all(DashSpace.cardPad),
        decoration: BoxDecoration(
          color: DashColors.inkLift,
          borderRadius: BorderRadius.circular(SettingsLook.of(context).radius ?? DashRadius.card),
          border: Border.all(color: flagged ? color.withValues(alpha: 0.7) : DashColors.slate, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(c.title, style: DashText.value(22), maxLines: 1, overflow: TextOverflow.ellipsis)),
                Container(width: 10, height: 10, decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
                const SizedBox(width: 8),
                Text(c.state, style: DashText.caption(DashType.floor, color: flagged ? color : DashColors.ash)),
              ],
            ),
            const SizedBox(height: 10),
            Text(c.value, style: DashText.value(36), maxLines: 1, overflow: TextOverflow.ellipsis),
            if (extra != null) ...[const SizedBox(height: 10), extra!],
            const Spacer(),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: Text(c.detail, style: DashText.caption(DashType.floor), maxLines: 2, overflow: TextOverflow.ellipsis)),
                Icon(Icons.chevron_right_rounded, size: 28, color: DashColors.ash),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The cells at a glance: each a small bar against the average.
class _MiniCells extends StatelessWidget {
  const _MiniCells({required this.cells});
  final List<CellReading> cells;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 36,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (i, c) in cells.indexed) ...[
              if (i > 0) const SizedBox(width: 4),
              Expanded(
                child: FractionallySizedBox(
                  heightFactor: c.state == CellState.missing ? 0.1 : (0.6 + c.deviationMv.clamp(-60.0, 60.0) / 150).clamp(0.1, 1.0),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: c.state == CellState.missing ? DashColors.slate : CellDeviationChart.colorFor(c),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
}

/// How near the scooter's own limit the warmer part runs: cool, warm, hot,
/// with a mark where it stands.
class _HeatScale extends StatelessWidget {
  const _HeatScale({super.key, required this.heat});
  final double heat;

  @override
  // No LayoutBuilder: the card row sizes itself by its content's height.
  Widget build(BuildContext context) => SizedBox(
        height: 22,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 7,
              height: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  gradient: LinearGradient(colors: [DashColors.eco, DashColors.warning, DashColors.critical], stops: const [0, 0.75, 1]),
                ),
              ),
            ),
            Align(
              alignment: Alignment(heat.clamp(0.0, 1.0) * 2 - 1, 0),
              child: Container(width: 4, height: 22, decoration: BoxDecoration(color: DashColors.bone, borderRadius: BorderRadius.circular(2))),
            ),
          ],
        ),
      );
}
