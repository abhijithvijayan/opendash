import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../screens/diagnostics/system_tab.dart' show diagSystemFocusProvider, SystemFocus;
import '../../screens/diagnostics/diagnostics_screen.dart';
import 'card_actions.dart';
import '../../state/crash_recovery.dart';
import '../../state/storage_wear_state.dart';
import '../../state/theme_state.dart';
import '../../theme/modal.dart';
import '../../theme/typography.dart';

/// Once per level, when the head unit's eMMC says its spare blocks are
/// running out (`storageWarningShownProvider`): what that means, that it
/// is wear and not OpenDash's to mend, and the way to the details.
class StorageWarningCard extends ConsumerWidget {
  const StorageWarningCard({super.key});

  static String title(int level) => level >= 3 ? 'Head unit storage is nearly worn out' : 'Head unit storage is wearing out';

  static String body(int level) =>
      '${level >= 3 ? 'Its storage chip has almost no spare blocks left' : 'Its storage chip has used 80% of its spare blocks'}. '
      'When they run out, the chip can turn read-only: the head unit may stop saving settings or starting up. '
      'This is wear from years of writing, mostly by the scooter\'s own software, and an app cannot repair it. '
      'A service centre can replace the head unit.';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref.watch(storageWarningShownProvider);
    if (level == null) return const SizedBox.shrink();
    final p = ref.watch(uiThemeProvider);
    final warning = ref.read(storageWarningProvider.notifier);

    return Positioned(
      left: 200,
      right: 200,
      top: 130,
      child: Container(
        key: const ValueKey('storage-warning'),
        padding: const EdgeInsets.all(28),
        decoration: DashModal.card(palette: p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title(level), key: const ValueKey('storage-warning-title'), style: DashText.value(30, color: p.bone)),
            const SizedBox(height: 10),
            Text(body(level), style: DashText.caption(20, color: p.bone)),
            const SizedBox(height: 20),
            CardActions(
              log: {'pre_eol': level},
              links: [
                (
                  id: 'storage-warning-details',
                  label: 'Details',
                  onTap: () {
                    warning.gotIt();
                    ref.read(diagSystemFocusProvider.notifier).set(SystemFocus.storage);
                    ref.read(diagTabProvider.notifier).set(DiagTab.system);
                    ref.read(diagnosticsOpenProvider.notifier).open();
                  },
                ),
              ],
              primary: (id: 'storage-warning-ok', label: 'Got it', onTap: warning.gotIt),
            ),
          ],
        ),
      ),
    );
  }
}
