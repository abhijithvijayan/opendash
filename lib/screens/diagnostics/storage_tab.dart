import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/diagnostics_methods.dart';
import '../../state/scooter_capabilities.dart';
import '../../services/analytics_logger.dart';
import '../../services/recovery_service.dart';
import '../../services/storage_wear.dart';
import '../../state/riding_lockout.dart';
import '../settings/widgets.dart';
import 'connections_tab.dart';
import 'battery_tab.dart';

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
              _reading ? 'Reading…' : 'Read every app',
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
