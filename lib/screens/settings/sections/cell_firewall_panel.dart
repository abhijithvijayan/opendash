import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/analytics_logger.dart';
import '../../../state/cell_firewall_state.dart';
import '../../../state/passcode_gate.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import '../widgets.dart';

/// Settings → Connectivity → Mobile data: the cellular firewall
/// (`cell_firewall_state.dart`), on by default, changed behind the passcode.
class CellFirewallPanel extends ConsumerStatefulWidget {
  const CellFirewallPanel({super.key});

  static String line(CellFirewallView f) => switch (f.status) {
        CellFirewallStatus.applied => 'On. Nothing can connect to the scooter over mobile data. Wi-Fi, and the scooter\'s own connections out, keep working.',
        CellFirewallStatus.off => 'Off. Anyone who knows the scooter\'s mobile address can try to connect to it.',
        CellFirewallStatus.applying => f.on ? 'Turning on…' : 'Turning off…',
        CellFirewallStatus.unavailable => 'This scooter\'s diagnostics service cannot do this.',
        CellFirewallStatus.unreachable => 'This scooter\'s diagnostics service cannot do this right now. OpenDash tries again every minute.',
        CellFirewallStatus.failed => 'That did not take. OpenDash tries again every minute.',
        CellFirewallStatus.unknown => 'Checking…',
      };

  @override
  ConsumerState<CellFirewallPanel> createState() => _CellFirewallPanelState();
}

class _CellFirewallPanelState extends ConsumerState<CellFirewallPanel> {
  late final CellFirewallNotifier _notifier;

  @override
  void initState() {
    super.initState();
    _notifier = ref.read(cellFirewallProvider.notifier);
    _notifier.watch(true);
  }

  @override
  void dispose() {
    _notifier.watch(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(cellFirewallProvider);
    final unavailable = f.status == CellFirewallStatus.unavailable;
    return Column(
      key: const ValueKey('cell-firewall'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Block incoming connections over mobile data', style: DashText.value(DashType.floor + 2)),
        const SizedBox(height: 8),
        if (!unavailable)
          ChipRow<bool>(
            key: const ValueKey('cell-firewall-switch'),
            options: const [true, false],
            value: f.on,
            label: (on) => on ? 'On' : 'Off',
            onSelected: (on) {
              if (on == f.on) return;
              uiTap('cell-firewall-switch', {'on': on});
              ref.read(passcodeGateProvider.notifier).request(
                    purpose: on ? 'Enter passcode to block connections over mobile data' : 'Enter passcode to allow connections over mobile data',
                    onSuccess: () => _notifier.setOn(on, from: 'settings'),
                  );
            },
          ),
        if (!unavailable) const SizedBox(height: 8),
        Text(CellFirewallPanel.line(f), key: const ValueKey('cell-firewall-line'), style: DashText.caption(DashType.floor)),
        const SizedBox(height: 6),
        Text('Turn it off only to reach the scooter over the mobile network, for example for a project, and back on after.',
            style: DashText.caption(DashType.floor, color: DashColors.ash)),
      ],
    );
  }
}
