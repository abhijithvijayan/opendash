import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/diagnostics_methods.dart';
import '../../state/scooter_capabilities.dart';
import '../../services/analytics_logger.dart';
import '../../services/head_unit_memory.dart';
import '../../services/memory_stats.dart';
import '../../services/recovery_service.dart';
import '../../state/memory_guard.dart';
import '../../state/riding_lockout.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/widgets.dart';
import 'battery_tab.dart';
import 'connections_tab.dart';

/// Where the head unit's memory is going. OpenDash's own (now, the most
/// since it started, and whose inside it), the head unit's headroom, the
/// last two hours of both, and on a tap every process on the head unit
/// (`dumpsys meminfo` through the diagnostics service).
///
/// 2026-11-30: OpenDash grew to 1 GB overnight and starved the head unit,
/// and part of the headroom that went was not in OpenDash's own count.
/// This page is where that can be seen without a log pull.
class MemoryTab extends ConsumerStatefulWidget {
  const MemoryTab({super.key});

  static const refresh = Duration(seconds: 5);

  /// Rows of the process list.
  static const processRows = 12;

  /// Tests stand in for the diagnostics service.
  static Future<HeadUnitMemory?> Function() readHeadUnit = () => recoveryService.readHeadUnitMemory();

  @override
  ConsumerState<MemoryTab> createState() => _MemoryTabState();
}

class _MemoryTabState extends ConsumerState<MemoryTab> {
  Timer? _timer;
  HeadUnitMemory? _headUnit;
  bool _reading = false;
  bool _readFailed = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(MemoryTab.refresh, (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    if (_reading || ref.read(ridingLockoutProvider)) return;
    uiTap('diag-memory-read');
    setState(() => _reading = true);
    final m = await MemoryTab.readHeadUnit();
    if (!mounted) return;
    setState(() {
      _reading = false;
      _headUnit = m ?? _headUnit;
      _readFailed = m == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final canRead = ref.watch(scooterCapabilitiesProvider.select((c) => c.diagnostics(DiagMethod.execute)));
    final stats = MemoryStats.instance;
    final l = stats.latest;
    final map = stats.map;
    final riding = ref.watch(ridingLockoutProvider);
    final rss = l['rss_mb'] as int?;
    final available = l['system_mem_available_mb'] as int?;
    final total = l['system_mem_total_mb'] as int?;
    final swap = l['swap_mb'] as int?;
    final notice = ref.watch(memoryGuardProvider);

    // Opaque: the whole section is one target, gaps between its rows too.
    return ColoredBox(
      key: const ValueKey('diag-memory'),
      color: const Color(0x00000000),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          Text('Memory', style: DashText.value(22)),
          const SizedBox(height: 12),
          _UseBar(rss: rss, ceiling: MemoryGuard.ceilingMb, restartsIn: notice?.secondsLeft),
          if (available != null) ...[
            const SizedBox(height: 14),
            _FreeBar(available: available, total: total),
          ],
          const SizedBox(height: 12),
          const SectionHeader('OpenDash'),
          DiagLine('In use now', rss == null ? '—' : '$rss MB${swap != null && swap > 0 ? ' · $swap MB more in swap' : ''}',
              ok: rss == null ? null : rss < MemoryGuard.pressureRssMb),
          DiagLine('Most since it started', stats.peakRssMb == 0 ? '—' : '${stats.peakRssMb} MB', ok: null),
          DiagLine('Whose', map.isEmpty ? 'Read every 5 min, not yet' : _owners(map, stats.mapAtMicros), ok: null),
          DiagLine('Threads · open files', '${l['threads'] ?? '—'} · ${l['fds'] ?? '—'}', ok: null),
          DiagLine(
            'Restarts itself',
            notice != null
                ? 'In ${notice.secondsLeft} s'
                : 'Past ${MemoryGuard.ceilingMb} MB for ${MemoryGuard.sustained.inMinutes} min, locked and stopped',
            ok: null,
          ),
          if (stats.lastRestartMb != null)
            DiagLine('Last restart', 'Before this start, at ${stats.lastRestartMb} MB', ok: false),
          const SizedBox(height: BatteryTab.gap),
          const SectionHeader('Head unit'),
          DiagLine(
            'Available',
            available == null ? '—' : '$available MB${total == null ? '' : ' of $total MB'}',
            ok: available == null ? null : available > MemoryGuard.pressureAvailableMb,
          ),
          DiagLine('Lowest so far', stats.lowestAvailableMb == null ? '—' : '${stats.lowestAvailableMb} MB', ok: null),
          DiagLine('Swap free', l['swap_free_mb'] == null ? '—' : '${l['swap_free_mb']} MB', ok: null),
          const SizedBox(height: 12),
          SizedBox(
            key: const ValueKey('diag-memory-chart'),
            height: 110,
            width: double.infinity,
            child: CustomPaint(painter: _MemoryChart(stats.samples, total: total)),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _Key(DashColors.bone, 'OpenDash'),
              const SizedBox(width: 28),
              _Key(DashColors.eco, 'Head unit available'),
              const SizedBox(width: 28),
              _Key(DashColors.warning, 'Restart limit'),
              const Spacer(),
              Text('Last ${_span(stats.samples)}', style: DashText.caption(DashType.floor, color: DashColors.ash)),
            ],
          ),
          const SizedBox(height: BatteryTab.gap),
          const SectionHeader('Everything on the head unit'),
          if (_headUnit != null) ...[
            DiagLine(
              'Total · free · used',
              '${_mb(_headUnit!.totalKb)} · ${_mb(_headUnit!.freeKb)} · ${_mb(_headUnit!.usedKb)}',
              ok: null,
            ),
            DiagLine('Not in any app (kernel, graphics)', _mb(_headUnit!.lostKb), ok: null),
            for (final p in _headUnit!.processes.take(MemoryTab.processRows))
              DiagLine(_label(p.name), '${p.mb} MB', ok: null, key: ValueKey('diag-memory-proc-${p.name}')),
          ] else if (!canRead)
            const DiagLine('Not on this scooter', "Its software doesn't offer this read", ok: null)
          else
            DiagLine(
              _readFailed ? 'Could not read' : 'Not read yet',
              _readFailed ? 'The diagnostics service did not answer' : 'Takes a few seconds; parked only',
              ok: _readFailed ? false : null,
            ),
          const SizedBox(height: BatteryTab.gap),
          if (canRead)
          Opacity(
            opacity: riding || _reading ? 0.4 : 1,
            child: PrimaryButton(
              _reading ? 'Reading…' : riding ? 'Stop to read every app' : "See every app's memory",
              key: const ValueKey('diag-memory-read'),
              onTap: _read,
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  static String _owners(Map<String, Object?> map, int? at) {
    String part(String key, String name) => map[key] is int && (map[key] as int) > 0 ? '$name ${map[key]}' : '';
    final parts = [
      part('anon_mb', 'Dart'),
      part('malloc_mb', 'native'),
      part('java_mb', 'Java'),
      part('gpu_mb', 'GPU'),
      part('file_mb', 'code+files'),
    ].where((p) => p.isNotEmpty).join(' · ');
    final age = at == null ? '' : ' (${(AnalyticsLogger.instance.monoMicros - at) ~/ 60000000} min ago)';
    return '$parts MB$age';
  }

  static String _label(String name) => name == 'in.abhijithvijayan.opendash' ? 'OpenDash' : name;

  static String _mb(int? kb) => kb == null ? '—' : '${kb ~/ 1024} MB';

  static String _span(List<MemorySample> s) {
    if (s.length < 2) return '—';
    final min = (s.last.atMicros - s.first.atMicros) ~/ 60000000;
    return min < 60 ? '$min min' : '${min ~/ 60} h ${min % 60} min';
  }
}

class _Key extends StatelessWidget {
  const _Key(this.color, this.label);
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 18, height: 3, color: color),
          const SizedBox(width: 8),
          Text(label, style: DashText.caption(DashType.floor, color: DashColors.ash)),
        ],
      );
}

/// OpenDash's memory and the head unit's headroom over the kept samples,
/// on one scale from 0 to the head unit's total, with the restart limit.
class _MemoryChart extends CustomPainter {
  _MemoryChart(this.samples, {required this.total});
  final List<MemorySample> samples;
  final int? total;

  @override
  void paint(Canvas canvas, Size size) {
    final top = (total ?? 0) > 0 ? total!.toDouble() : 3000.0;
    double y(num mb) => size.height - (mb / top).clamp(0.0, 1.0) * size.height;
    canvas.drawRect(Offset.zero & size, Paint()..color = DashColors.inkLift);
    final limit = Paint()
      ..color = DashColors.warning
      ..strokeWidth = 1.5;
    final ly = y(MemoryGuard.ceilingMb);
    for (var x = 0.0; x < size.width; x += 12) {
      canvas.drawLine(Offset(x, ly), Offset(x + 6, ly), limit);
    }
    if (samples.length < 2) return;
    final t0 = samples.first.atMicros;
    final span = (samples.last.atMicros - t0).clamp(1, 1 << 62);
    double x(int at) => (at - t0) / span * size.width;
    void line(Color color, num? Function(MemorySample s) value) {
      final path = Path();
      var started = false;
      for (final s in samples) {
        final v = value(s);
        if (v == null) continue;
        final p = Offset(x(s.atMicros), y(v));
        started ? path.lineTo(p.dx, p.dy) : path.moveTo(p.dx, p.dy);
        started = true;
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
    }

    line(DashColors.eco, (s) => s.availableMb);
    line(DashColors.bone, (s) => s.rssMb);
  }

  @override
  bool shouldRepaint(_MemoryChart old) => true;
}

/// OpenDash's memory against the line it restarts itself past.
class _UseBar extends StatelessWidget {
  const _UseBar({required this.rss, required this.ceiling, this.restartsIn});
  final int? rss;
  final int ceiling;
  final int? restartsIn;

  @override
  Widget build(BuildContext context) {
    final r = rss;
    // The bar reaches a little past the line, so the line stands inside it.
    final top = ceiling * 1.2;
    // Amber from where the guard starts watching, as the dot below is red.
    final over = r != null && r >= MemoryGuard.pressureRssMb;
    return Column(
      key: const ValueKey('diag-memory-bar'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('OpenDash uses', style: DashText.caption(DashType.floor)),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, c) => SizedBox(
            height: 28,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: 6,
                  height: 16,
                  child: DecoratedBox(decoration: BoxDecoration(color: DashColors.slate, borderRadius: BorderRadius.circular(DashRadius.chip))),
                ),
                if (r != null)
                  Positioned(
                    left: 0,
                    top: 6,
                    height: 16,
                    width: c.maxWidth * (r / top).clamp(0.0, 1.0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: over ? DashColors.warning : DashColors.bone, borderRadius: BorderRadius.circular(DashRadius.chip)),
                    ),
                  ),
                Positioned(left: c.maxWidth * ceiling / top - 2, top: 0, width: 4, height: 28, child: ColoredBox(color: DashColors.warning)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(r == null ? '—' : '$r MB', style: DashText.value(20)),
            const Spacer(),
            Text(
              restartsIn != null ? 'Restarts itself in $restartsIn s' : 'Restarts itself past $ceiling MB, parked',
              style: DashText.caption(DashType.floor, color: DashColors.warning),
            ),
          ],
        ),
      ],
    );
  }
}

/// How much of the head unit's memory is free.
class _FreeBar extends StatelessWidget {
  const _FreeBar({required this.available, required this.total});
  final int available;
  final int? total;

  @override
  Widget build(BuildContext context) {
    final t = total;
    final low = available <= MemoryGuard.pressureAvailableMb;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Head unit free', style: DashText.caption(DashType.floor)),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(DashRadius.chip),
          child: SizedBox(
            height: 16,
            child: LinearProgressIndicator(
              value: t == null || t <= 0 ? 0 : (available / t).clamp(0.0, 1.0),
              backgroundColor: DashColors.slate,
              color: low ? DashColors.warning : DashColors.eco,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(t == null ? '$available MB free' : '${(available / 1000).toStringAsFixed(1)} GB of ${(t / 1000).toStringAsFixed(1)} GB free',
            style: DashText.value(20)),
      ],
    );
  }
}
