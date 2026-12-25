import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/analytics_logger.dart';
import '../../state/firmware_block_state.dart';
import '../../state/scooter_restart.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../settings/widgets.dart';

/// Diagnostics → Storage: stop Ola's data aggregator saving to the head
/// unit's storage ten times a second (`ServicesConfig.snapshots`), on by
/// default, with the firmware block or without (`firmware_block_state.dart`).
class CutWritesPanel extends ConsumerWidget {
  const CutWritesPanel({super.key});

  static const about = "Ola's data aggregator saves to the storage ten times a second, even while locked, for the recording it sends Ola "
      'around a fault. On stops that to slow the wear. Faults and location still reach Ola; a service centre will not have that recording.';

  static String line(FirmwareBlockView v) {
    if (v.snapshots == SnapshotWrites.absent) return "Ola's software on this scooter has no switch for this.";
    if (v.status == FirmwareBlockStatus.unavailable) return "This scooter's diagnostics service cannot do this.";
    if (v.status == FirmwareBlockStatus.unknown) return 'Checking…';
    if (v.snapshots == SnapshotWrites.applying) return 'Applying…';
    if (!v.cutWrites) {
      return v.snapshots == SnapshotWrites.onRestart
          ? "Off. Ola's ten saves a second come back when the head unit next restarts."
          : "Off. Ola's software saves as it was made to.";
    }
    return switch (v.snapshots) {
      SnapshotWrites.off => "On. Ola's ten saves a second are off.",
      SnapshotWrites.restart => "Set. Ola's ten saves a second stop when the head unit next restarts.",
      _ => const {FirmwareBlockStatus.waiting, FirmwareBlockStatus.blocked, FirmwareBlockStatus.off}.contains(v.status)
          ? 'Not set yet. OpenDash tries again at a stop or after a restart.'
          : "OpenDash could not change Ola's settings file.",
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(firmwareBlockProvider);
    final can = v.snapshots != SnapshotWrites.absent && v.status != FirmwareBlockStatus.unavailable;
    return Column(
      key: const ValueKey('cut-writes'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Reduce data aggregator writes', style: DashText.value(DashType.floor + 2)),
        const SizedBox(height: 8),
        if (can) ...[
          ChipRow<bool>(
            key: const ValueKey('cut-writes-switch'),
            options: const [true, false],
            value: v.cutWrites,
            label: (on) => on ? 'On' : 'Off',
            onSelected: (on) {
              if (on == v.cutWrites) return;
              uiTap('cut-writes-switch', {'on': on});
              ref.read(firmwareBlockProvider.notifier).setCutWrites(on, from: 'storage');
            },
          ),
          const SizedBox(height: 8),
        ],
        Text(about, style: DashText.caption(DashType.floor, color: DashColors.ash)),
        const SizedBox(height: 6),
        Text('First pointed out by iLagTooMuch.', style: DashText.caption(DashType.floor, color: DashColors.ash)),
        const SizedBox(height: 6),
        Text(line(v), key: const ValueKey('cut-writes-line'), style: DashText.caption(DashType.floor)),
        if (can && v.snapshots == (v.cutWrites ? SnapshotWrites.restart : SnapshotWrites.onRestart)) ...[
          const SizedBox(height: 8),
          PrimaryButton(
            'Restart now',
            key: const ValueKey('cut-writes-restart'),
            onTap: () {
              uiTap('cut-writes-restart');
              ref.read(scooterRestartProvider.notifier).request('storage');
            },
          ),
        ],
      ],
    );
  }
}
