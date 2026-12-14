import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/analytics_logger.dart';
import '../../../services/diagnostics_methods.dart';
import '../../../state/access_state.dart';
import '../../../state/active_theme.dart';
import '../../../state/apps_state.dart';
import '../../../state/backup_controls.dart';
import '../../../state/firmware_state.dart';
import '../../../state/hints.dart';
import '../../../state/ota_state.dart';
import '../../../state/recovery_panel.dart';
import '../../../state/riding_lockout.dart';
import '../../../state/scooter_capabilities.dart';
import '../../../state/settings_state.dart';
import '../../../theme/colors.dart';
import '../../../theme/tokens.dart';
import '../../../theme/typography.dart';
import '../settings_look.dart';
import '../widgets.dart';
import 'about_section.dart';

/// What a rider reaches for when something is wrong or new: updates, the
/// fixes for a stuck screen and the way to My scooter's restart, the
/// gestures, Android's permissions, then About.
class HelpSection extends ConsumerWidget {
  const HelpSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final news = ref.watch(otaProvider.select((o) => o.bell)) ||
        ref.watch(firmwareProvider.select((f) => f.bell));
    final executeAvailable = ref.watch(scooterCapabilitiesProvider.select((c) => c.diagnostics(DiagMethod.execute)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Updates'),
        Row(
          children: [
            PrimaryButton(
              'Updates ›',
              key: const ValueKey('help-updates'),
              icon: Icon(Icons.system_update_alt_rounded, size: 22, color: DashColors.bone),
              onTap: () {
                uiTap('settings-nav', {'section': 'updates'});
                ref.read(otaScreenOpenProvider.notifier).open();
              },
            ),
            if (news) ...[
              const SizedBox(width: 16),
              Text('Something new', key: const ValueKey('help-updates-news'), style: DashText.caption(20, color: DashColors.eco)),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Text('OpenDash, OpenDash Helper and the scooter\'s own software.', style: DashText.caption(20, color: DashColors.ash)),
        if (executeAvailable) ...[
          const SettingsDivider(),
          const FixScreenPanel(),
          const SizedBox(height: 4),
          TextButtonLink(
            'Still stuck? Restart the scooter in My scooter ›',
            key: const ValueKey('help-restart-link'),
            color: DashColors.bone,
            onTap: () {
              uiTap('help-restart-link');
              ref.read(restartFocusProvider.notifier).open();
            },
          ),
        ],
        const SettingsDivider(),
        const _Gestures(),
        const SettingsDivider(),
        const _Permissions(),
        const SettingsDivider(),
        const AboutSection(),
      ],
    );
  }
}

/// Wake display and Restart stock dashboard: fixes for a stuck display, run
/// on the head unit itself.
class FixScreenPanel extends ConsumerWidget {
  const FixScreenPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final riding = ref.watch(ridingLockoutProvider);
    final panel = ref.read(recoveryPanelProvider.notifier);
    // Removed or turned off on this scooter: nothing to restart.
    final stockMissing = ref.watch(stockMissingProvider);
    final stockReason = stockMissing == null ? null : StockMissing.text(stockMissing);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Fix the screen'),
        Text(
          'For a dark or frozen display. Nothing here changes the scooter.',
          key: const ValueKey('recovery-note'),
          style: DashText.caption(20, color: DashColors.ash),
        ),
        const SizedBox(height: 12),
        RecoveryCard(
          id: 'wake',
          title: 'Wake display',
          caption: 'Wakes the screen and turns the screensaver off until the next restart.',
          action: 'Wake',
          enabled: !riding,
          onTap: panel.wakeDisplay,
        ),
        RecoveryCard(
          id: 'restart-stock',
          title: 'Restart stock dashboard',
          caption: stockReason ?? 'Stops the stock dashboard and starts it again, for when it comes up white or frozen.',
          action: 'Restart',
          enabled: !riding && stockReason == null,
          onTap: panel.askRestartStock,
        ),
      ],
    );
  }
}

/// Every swipe, tap and hold on the rider's theme, for a rider who would
/// rather read than wait for a tip.
class _Gestures extends ConsumerWidget {
  const _Gestures();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = gesturesFor(
      ref.watch(activeSkinProvider),
      beamKey: ref.watch(backupControlsProvider.select((b) => b.contains(BackupControl.highBeam))),
    );
    return FoldRow(
      id: 'gestures',
      label: 'Gestures & shortcuts',
      child: Column(
        key: const ValueKey('help-gestures'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, l) in lines.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(l, key: ValueKey('help-gesture-$i'), style: DashText.caption(20, color: DashColors.bone)),
            ),
        ],
      ),
    );
  }
}

/// What OpenDash has been allowed by Android, in one line, and the prompt
/// to allow the rest: the same one the Apps screen shows before an app opens.
class _Permissions extends ConsumerWidget {
  const _Permissions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final off = ref.watch(accessProvider).missing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Permissions'),
        PrimaryButton(
          'Permissions',
          key: const ValueKey('access-review'),
          onTap: () {
            uiTap('access-review');
            if (ref.read(ridingLockoutProvider)) return;
            ref.read(accessProvider.notifier).review();
          },
        ),
        const SizedBox(height: 6),
        Text(
          off.isEmpty ? 'Everything OpenDash needs from Android is allowed.' : 'Off: ${off.map((a) => a.label).join(', ')}. Tap to allow.',
          key: const ValueKey('access-status'),
          style: DashText.caption(20, color: off.isEmpty ? DashColors.ash : DashColors.warning),
        ),
      ],
    );
  }
}

class RecoveryCard extends StatelessWidget {
  const RecoveryCard({
    super.key,
    required this.id,
    required this.title,
    required this.caption,
    required this.action,
    required this.enabled,
    required this.onTap,
  });
  final String id;
  final String title;
  final String caption;
  final String action;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Opacity(
          opacity: enabled ? 1 : 0.4,
          child: Container(
            key: ValueKey('recovery-card-$id'),
            padding: const EdgeInsets.all(DashSpace.cardPad),
            decoration: BoxDecoration(
              color: DashColors.inkLift,
              borderRadius: BorderRadius.circular(SettingsLook.of(context).radius ?? DashRadius.card),
              border: Border.all(color: DashColors.slate, width: 1.5),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: DashText.caption(22, color: DashColors.bone)),
                      const SizedBox(height: 4),
                      Text(caption, style: DashText.caption(20)),
                    ],
                  ),
                ),
                const SizedBox(width: 20),
                IgnorePointer(
                  ignoring: !enabled,
                  child: PrimaryButton(action, key: ValueKey('recovery-$id'), onTap: onTap),
                ),
              ],
            ),
          ),
        ),
      );
}
