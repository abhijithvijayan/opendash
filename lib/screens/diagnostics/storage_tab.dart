import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/diagnostics_methods.dart';
import '../../state/scooter_capabilities.dart';
import '../../services/analytics_logger.dart';
import '../../services/recovery_service.dart';
import '../../services/storage_wear.dart';
import '../../state/riding_lockout.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/widgets.dart';
import 'connections_tab.dart';
import 'battery_tab.dart';
import 'cut_writes_panel.dart';

/// The head unit's eMMC: its own wear estimates, what has been written
/// since boot, and on a tap which processes are writing now (two root
/// reads half a minute apart through the diagnostics service).
class StorageTab extends ConsumerStatefulWidget {
  const StorageTab({super.key});

  static const processRows = 12;

  /// Tests stand in for sysfs and the diagnostics service.
  static Future<StorageWear> Function() readWear = StorageWear.read;
  static Future<List<ProcessWrites>?> Function() readWriters = () => recoveryService.readHeadUnitWrites();

  @override
  ConsumerState<StorageTab> createState() => _StorageTabState();
}

class _StorageTabState extends ConsumerState<StorageTab> {
  StorageWear? _wear;
  List<ProcessWrites>? _writers;
  bool _reading = false;
  bool _readFailed = false;

  @override
  void initState() {
    super.initState();
    StorageTab.readWear().then((w) {
      if (mounted) setState(() => _wear = w);
    });
  }

  Future<void> _read() async {
    if (_reading || ref.read(ridingLockoutProvider)) return;
    uiTap('diag-storage-read');
    setState(() => _reading = true);
    final w = await StorageTab.readWriters();
    if (!mounted) return;
    setState(() {
      _reading = false;
      _writers = w ?? _writers;
      _readFailed = w == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final canRead = ref.watch(scooterCapabilitiesProvider.select((c) => c.diagnostics(DiagMethod.execute)));
    final w = _wear;
    final riding = ref.watch(ridingLockoutProvider);
    final rate = w?.dataGbPerDay;
    // Opaque: the whole section is one target, gaps between its rows too.
    return ColoredBox(
      key: const ValueKey('diag-storage'),
      color: const Color(0x00000000),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          Text('Storage', style: DashText.value(22)),
          const SizedBox(height: 12),
          _WearGauge(life: w?.life),
          const SizedBox(height: 8),
          Text(
            'The head unit\'s storage wears out with writing. Its own estimate, in tenths of its rated life.',
            style: DashText.caption(DashType.floor),
          ),
          const SizedBox(height: BatteryTab.gap),
          const CutWritesPanel(),
          const SizedBox(height: BatteryTab.gap),
          const SectionHeader('Head unit storage'),
          DiagLine('Chip', w == null ? '—' : [w.chip ?? '?', if (w.made != null) 'made ${w.made}'].join(' · '), ok: null),
          DiagLine('Wear (its own estimate)', w == null ? '—' : StorageWear.lifeText(w.life),
              ok: w?.life == null || w!.life == 0 ? null : !w.pastRatedLife && w.life! < 9,
              key: const ValueKey('diag-storage-life')),
          DiagLine('Spare blocks', w == null ? '—' : StorageWear.preEolText(w.preEol),
              ok: w?.preEol == null || w!.preEol == 0 ? null : !w.spareLow),
          DiagLine(
            'Written since the head unit started',
            w?.dataWrittenBytes == null
                ? '—'
                : '${_gb(w!.dataWrittenBytes!)} in ${_hours(w.uptimeSeconds)}${rate == null ? '' : ' · ${rate.toStringAsFixed(1)} GB a day'}',
            ok: null,
          ),
          DiagLine('Of which OpenDash, since it started', w?.ownWrittenBytes == null ? '—' : _mb(w!.ownWrittenBytes!), ok: null),
          const SizedBox(height: BatteryTab.gap),
          const SectionHeader('Writing now, per hour'),
          if (_writers != null)
            for (final p in _writers!.take(StorageTab.processRows))
              DiagLine(_label(p.name), _mb(p.bytesPerHour), ok: null, key: ValueKey('diag-storage-proc-${p.name}'))
          else if (!canRead)
            const DiagLine('Not on this scooter', "Its software doesn't offer this read", ok: null)
          else
            DiagLine(
              _readFailed ? 'Could not read' : 'Not read yet',
              _readFailed ? 'The diagnostics service did not answer' : 'Takes half a minute; parked only',
              ok: _readFailed ? false : null,
            ),
          const SizedBox(height: BatteryTab.gap),
          if (canRead)
          Opacity(
            opacity: riding || _reading ? 0.4 : 1,
            child: PrimaryButton(
              _reading ? 'Reading…' : riding ? 'Stop to find who writes' : 'Find who writes',
              key: const ValueKey('diag-storage-read'),
              onTap: _read,
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  static String _label(String name) => switch (name) {
        'in.abhijithvijayan.opendash' => 'OpenDash',
        // A reaped child's I/O is added to its parent: zygote's is the
        // apps that ended in the window.
        'zygote64' || 'zygote' => 'Apps that ended',
        _ => name,
      };

  static String _gb(int bytes) => '${(bytes / 1e9).toStringAsFixed(1)} GB';
  static String _mb(int bytes) => bytes >= 1e9 ? _gb(bytes) : '${bytes ~/ 1000000} MB';
  static String _hours(double? s) => s == null ? '—' : s < 7200 ? '${s ~/ 60} min' : '${(s / 3600).toStringAsFixed(0)} h';
}

/// The chip's own wear estimate as ten steps: 1 to 10 are tenths of its
/// rated life used, 11 is past it.
class _WearGauge extends StatelessWidget {
  const _WearGauge({required this.life});
  final int? life;

  @override
  Widget build(BuildContext context) {
    final v = life == null || life == 0 ? null : life!;
    Color fill(int i) {
      if (v == null || i >= v.clamp(0, 10)) return DashColors.slate;
      return v >= 10 ? DashColors.critical : (v >= 8 ? DashColors.warning : DashColors.eco);
    }

    return Column(
      key: const ValueKey('diag-storage-gauge'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (var i = 0; i < 10; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: Container(height: 20, decoration: BoxDecoration(color: fill(i), borderRadius: BorderRadius.circular(DashRadius.chip))),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Text(v == null ? 'Wear not reported by this chip' : StorageWear.lifeText(v), style: DashText.value(20)),
      ],
    );
  }
}
