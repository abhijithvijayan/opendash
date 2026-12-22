import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/analytics_logger.dart';
import '../../state/access_state.dart';
import '../../state/helper_status.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/widgets.dart';

/// What the helper card says, and what its one button does.
enum HelperRow {
  notInstalled('Not installed', 'Install'),
  update('Update available', 'Update'),
  off('Off in Accessibility', 'Turn on'),
  starting('Installed, starting', null),
  on('On', null);

  const HelperRow(this.headline, this.action);
  final String headline;
  final String? action;

  static HelperRow of(HelperStatus s) => s.installed < 0
      ? notInstalled
      : s.needsInstall
          ? update
          : !s.a11y
              ? off
              : !s.connected
                  ? starting
                  : on;
}

/// Settings → Updates → OpenDash Helper: always here on a build that
/// carries it, whatever the rider said to its prompt. The button runs the
/// prompt's own steps: Android's confirmation to install or update, then
/// the command service for the accessibility switch.
class HelperCard extends ConsumerWidget {
  const HelperCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(helperStatusProvider);
    final row = HelperRow.of(status);
    final color = switch (row) {
      HelperRow.on => DashColors.eco,
      HelperRow.starting => DashColors.bone,
      _ => DashColors.warning,
    };
    final version = status.installed > 0 ? 'Installed: build ${status.installed}' : null;
    return Container(
      key: const ValueKey('helper-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(DashSpace.cardPad),
      decoration: BoxDecoration(color: DashColors.inkLift, borderRadius: BorderRadius.circular(DashRadius.card)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('OpenDash Helper', style: DashText.title(24)),
          const SizedBox(height: 6),
          Text(
            'A small app that comes with OpenDash: Dashboard and Back over every app, and it reopens the dashboard if it stops.',
            style: DashText.caption(DashType.floor),
          ),
          const SizedBox(height: 14),
          Text(row.headline, key: const ValueKey('helper-status'), style: DashText.title(20, color: color)),
          if (version != null || row == HelperRow.update) ...[
            const SizedBox(height: 4),
            Text(
              [?version, if (row == HelperRow.update) 'this OpenDash carries build ${status.bundled}'].join(' · '),
              key: const ValueKey('helper-version'),
              style: DashText.caption(DashType.floor),
            ),
          ],
          if (row.action != null) ...[
            const SizedBox(height: 14),
            PrimaryButton(
              row.action!,
              key: const ValueKey('helper-action'),
              onTap: () {
                uiTap('helper-action', {'row': row.name});
                ref.read(accessProvider.notifier).setUpHelper(retry: row.action!);
              },
            ),
          ],
        ],
      ),
    );
  }
}
