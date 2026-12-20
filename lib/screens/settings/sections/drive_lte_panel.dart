import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/analytics_logger.dart';
import '../../../state/drive_lte_state.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import '../widgets.dart';

/// Settings → Connectivity → Mobile data: keep mobile data on while riding
/// after Ola's software latched it off (`drive_lte_state.dart`), on by
/// default.
class DriveLtePanel extends ConsumerWidget {
  const DriveLtePanel({super.key});

  static const _dip = "Ola's software turned mobile data off for every ride after the scooter's 12 V supply dipped once.";

  /// Always under the title, whatever the state: what the switch is for.
  static const about = "After one dip in the scooter's 12 V supply, Ola's software turns mobile data off on every ride from then on, "
      'so maps and calls lose signal while you ride. On stops that. Off leaves it as Ola made it.';

  static String line(DriveLteView v) => switch (v.status) {
        DriveLteStatus.clear => v.on
            ? (v.held
                ? 'On. Mobile data stays on while riding, and a 12 V dip can no longer turn it off.'
                : 'On. Mobile data stays on while riding. If a 12 V dip turns it off for rides, OpenDash turns it back on when the scooter stops.')
            : 'Off. If a 12 V dip makes Ola\'s software turn mobile data off for rides, it stays off.',
        DriveLteStatus.waiting => '$_dip OpenDash turns it back on when the scooter stops.',
        DriveLteStatus.left => '$_dip Turn this on to keep mobile data while riding.',
        DriveLteStatus.unsafe => '$_dip Undoing it on this scooter would change other mobile settings too, so OpenDash leaves it.',
        DriveLteStatus.failed => '$_dip OpenDash could not turn it back on and tries again at the next stop.',
        DriveLteStatus.unavailable => 'This scooter\'s diagnostics service cannot do this.',
        DriveLteStatus.unknown => 'Checking…',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(driveLteProvider);
    final unavailable = v.status == DriveLteStatus.unavailable;
    final dipped = const {DriveLteStatus.waiting, DriveLteStatus.left, DriveLteStatus.unsafe, DriveLteStatus.failed}.contains(v.status);
    return Column(
      key: const ValueKey('drive-lte'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Keep mobile data while riding', style: DashText.value(DashType.floor + 2)),
        const SizedBox(height: 8),
        if (!unavailable)
          ChipRow<bool>(
            key: const ValueKey('drive-lte-switch'),
            options: const [true, false],
            value: v.on,
            label: (on) => on ? 'On' : 'Off',
            onSelected: (on) {
              if (on == v.on) return;
              uiTap('drive-lte-switch', {'on': on});
              ref.read(driveLteProvider.notifier).setOn(on, from: 'settings');
            },
          ),
        if (!unavailable) const SizedBox(height: 8),
        Text(about, key: const ValueKey('drive-lte-about'), style: DashText.caption(DashType.floor, color: DashColors.ash)),
        const SizedBox(height: 6),
        Text(line(v), key: const ValueKey('drive-lte-line'), style: DashText.caption(DashType.floor)),
        if (dipped) ...[
          const SizedBox(height: 6),
          Text('A dip in the 12 V supply can mean a weak auxiliary battery or converter: worth having it checked at a service.',
              style: DashText.caption(DashType.floor, color: DashColors.ash)),
        ],
        const SizedBox(height: 6),
        Text('Found by iLagTooMuch.', style: DashText.caption(DashType.floor, color: DashColors.ash)),
      ],
    );
  }
}
