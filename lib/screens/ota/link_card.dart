import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/analytics_logger.dart';
import '../../state/link_state.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/widgets.dart';

/// Settings → Updates → Over-the-air updates: lets OpenDash fetch its own
/// updates and catalogue over the scooter's own data when the normal path
/// cannot reach them, through the separate OpenDash Link engine app. On by
/// default; the rider can turn it off here. Scoped to OpenDash's update
/// traffic — not a general VPN.
class LinkCard extends ConsumerWidget {
  const LinkCard({super.key});

  /// [engine] is whether the OpenDash Link app is installed; null while that
  /// is still being asked.
  static String line(LinkState s, {bool? engine}) {
    if (!s.enabled) return 'Off. OpenDash updates only over the normal network.';
    if (engine == false) return 'On, but the OpenDash Link app is not on this scooter. Add it in Apps.';
    if (!s.hasConfig) return 'On. Waiting for its setup from the companion app.';
    return s.up
        ? 'On. The link is set up and used when the normal path cannot reach an update.'
        : 'On and set up. Used only when the normal path cannot reach an update.';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(linkStateProvider);
    final n = ref.read(linkStateProvider.notifier);
    final engine = ref.watch(linkEngineInstalledProvider).asData?.value;
    return Container(
      key: const ValueKey('link-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(DashSpace.cardPad),
      decoration: BoxDecoration(
        color: DashColors.inkLift,
        borderRadius: BorderRadius.circular(DashRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Over-the-air updates', style: DashText.title(24)),
          const SizedBox(height: 6),
          Text(
            'Fetch OpenDash updates over the scooter’s own data when Wi-Fi isn’t enough. Scoped to updates; shows Android’s VPN consent the first time.',
            style: DashText.caption(DashType.floor),
          ),
          const SizedBox(height: 16),
          ChipRow<bool>(
            key: const ValueKey('link-switch'),
            options: const [true, false],
            value: s.enabled,
            label: (on) => on ? 'On' : 'Off',
            onSelected: (on) {
              if (on == s.enabled) return;
              uiTap('link-switch', {'on': on});
              n.setEnabled(on);
            },
          ),
          const SizedBox(height: 8),
          Text(line(s, engine: engine), key: const ValueKey('link-line'), style: DashText.caption(DashType.floor)),
        ],
      ),
    );
  }
}
