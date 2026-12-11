import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/gallery_state.dart' show galleryDotProvider;
import '../../state/theme_offer.dart';

import '../../state/crash_recovery.dart';
import '../../state/firmware_state.dart';
import '../../state/ota_shield_state.dart';
import '../../state/ota_state.dart';
import '../../state/recovery_panel.dart';
import '../../state/rider_state.dart';
import '../../state/riding_settings.dart';
import '../../state/settings_state.dart';
import '../../state/view_keep.dart';
import '../../theme/colors.dart';
import '../../widgets/overlays/alert_overlay.dart';
import '../../widgets/overlays/call_overlay.dart';
import '../../theme/tokens.dart';
import 'change_passcode_screen.dart';
import 'sections/general_section.dart';
import 'sections/help_section.dart';
import 'sections/connectivity_section.dart';
import 'sections/developer_section.dart';
import 'sections/display_section.dart';
import 'sections/riding_section.dart';
import 'sections/sound_section.dart';
import 'sections/vehicle_info_section.dart';
import 'widgets.dart';
import '../../services/analytics_logger.dart';

/// Full-screen settings overlay: sidebar on the left, scrolling content on
/// the right. Slides in from the right under the overlay toolbar, which
/// carries the title and the back arrow.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static const sidebarWidth = 320.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(settingsScreenOpenProvider);
    final section = ref.watch(settingsSectionProvider);
    final shift = ref.watch(alertBannerShiftProvider) + ref.watch(callBarShiftProvider);
    return AnimatedPositioned(
      duration: DashMotion.normal,
      curve: Curves.easeOutCubic,
      left: open ? 0 : 1280,
      top: shift,
      width: 1280,
      height: 768 - shift,
      child: ViewKeep(id: 'settings', reset: (open, section), child: open ? const _Body() : const SizedBox.shrink()),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final section = ref.watch(settingsSectionProvider);
    final prompt = ref.watch(ridingSettingsProvider.select((s) => s.hillHoldPrompt));
    final standPrompt = ref.watch(ridingSettingsProvider.select((s) => s.standBypassPrompt));
    final vacationPrompt = ref.watch(ridingSettingsProvider.select((s) => s.vacationPrompt));
    final offPrompt = ref.watch(ridingSettingsProvider.select((s) => s.offPrompt));
    final riding = ref.read(ridingSettingsProvider.notifier);
    final updateAvailable = ref.watch(otaProvider.select((o) => o.bell));
    final firmwareNews = ref.watch(firmwareProvider.select((f) => f.bell));
    final shieldAlert = ref.watch(otaShieldAlertProvider.select((a) => a.bell));
    final themeDot = ref.watch(themeDotProvider);
    // New gallery themes: until More themes has been looked at.
    final galleryDot = ref.watch(galleryDotProvider);
    // The theme list is on the Display page: open, it has been seen.
    if (themeDot && section == SettingsSection.display) {
      Future.microtask(() {
        if (context.mounted) ref.read(themeDotProvider.notifier).seen();
      });
    }

    Widget item(SettingsSection s) => SettingsRailItem(
          key: ValueKey('section-${s.name}'),
          label: s.label,
          active: s == section,
          // A theme offered and put off: here until it is looked at.
          badge: (s == SettingsSection.display && (themeDot || galleryDot)) || (s == SettingsSection.help && (updateAvailable || firmwareNews || shieldAlert)),
          badgeKey: s == SettingsSection.display ? 'display-badge' : 'updates-badge',
          onTap: () {
            uiTap('settings-nav', {'section': s.name});
            ref.read(changePasscodeOpenProvider.notifier).close();
            ref.read(settingsSectionProvider.notifier).set(s);
          },
        );

    return ColoredBox(
      key: const ValueKey('settings-body'),
      color: DashColors.ink,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: DashSpace.overlayTop,
            bottom: 0,
            width: SettingsScreen.sidebarWidth,
            // Scrolls so the list never overflows when an alert banner
            // shortens the screen.
            child: SingleChildScrollView(
              key: const PageStorageKey('settings-rail'),
              physics: const ClampingScrollPhysics(),
              child: Column(
                children: [
                  for (final s in SettingsSection.values)
                    if (s != SettingsSection.developer) item(s),
                  Padding(
                    padding: EdgeInsets.fromLTRB(DashSpace.gutter, 6, 24, 6),
                    child: Divider(color: DashColors.slate, height: 1, thickness: 1),
                  ),
                  // Opens a screen of its own, so the › tells it from the
                  // entries that swap the pane.
                  SettingsRailItem(
                    key: const ValueKey('section-diagnostics'),
                    label: 'Diagnostics ›',
                    active: false,
                    onTap: () {
                      uiTap('settings-nav', {'section': 'diagnostics'});
                      ref.read(diagnosticsOpenProvider.notifier).open();
                    },
                  ),
                  item(SettingsSection.developer),
                ],
              ),
            ),
          ),
          Positioned(
            left: SettingsScreen.sidebarWidth,
            top: DashSpace.overlayTop,
            bottom: 24,
            child: VerticalDivider(color: DashColors.slate, width: 1, thickness: 1),
          ),
          Positioned(
            left: SettingsScreen.sidebarWidth,
            top: DashSpace.overlayTop,
            right: 0,
            bottom: 0,
            // One key for every section: the bucket is renewed at a switch.
            child: ClipRect(
              key: const PageStorageKey('settings-section'),
              child: Stack(
                children: [
                  AnimatedSwitcher(
                    duration: DashMotion.fast,
                    switchInCurve: Curves.linear,
                    switchOutCurve: Curves.linear,
                    transitionBuilder: DashMotion.fadeThrough,
                    child: SingleChildScrollView(
                      key: ValueKey(section),
                      padding: const EdgeInsets.fromLTRB(48, 16, 72, 48),
                      child: switch (section) {
                        SettingsSection.riding => const RidingSection(),
                        SettingsSection.safety => const SafetySection(),
                        SettingsSection.lights => const LightsSection(),
                        SettingsSection.display => const DisplaySection(),
                        SettingsSection.sound => const SoundSection(),
                        SettingsSection.connectivity => const ConnectivitySection(),
                        SettingsSection.general => const GeneralSection(),
                        SettingsSection.myScooter => const MyScooterSection(),
                        SettingsSection.help => const HelpSection(),
                        SettingsSection.developer => const DeveloperSection(),
                      },
                    ),
                  ),
                  const ChangePasscodeScreen(),
                ],
              ),
            ),
          ),
          if (prompt)
            Positioned.fill(
              child: ConfirmCard(
                title: 'Hill hold assist',
                titleColor: DashColors.warning,
                body: 'Hill hold may not prevent rollback on steep grades. Always use the brakes.',
                primaryLabel: 'I understand',
                onPrimary: riding.acknowledgeHillHold,
                secondaryLabel: 'Cancel',
                onSecondary: riding.dismissHillHoldPrompt,
              ),
            ),
          if (standPrompt)
            Positioned.fill(
              child: ConfirmCard(
                key: const ValueKey('stand-bypass-prompt'),
                title: 'Disable side stand sensor?',
                titleColor: DashColors.warning,
                body: 'Disabling the side stand sensor means the scooter will not auto-park when the stand is deployed. You must park manually. Continue?',
                primaryLabel: 'Disable',
                primaryColor: DashColors.warning,
                onPrimary: riding.confirmStandBypass,
                secondaryLabel: 'Cancel',
                onSecondary: riding.dismissStandBypassPrompt,
              ),
            ),
          if (ref.watch(recoveryPanelProvider) case final ask?)
            Positioned.fill(
              child: switch (ask) {
                RecoveryAsk.restart => ConfirmCard(
                    key: const ValueKey('recovery-restart-stock-confirm'),
                    width: 520,
                    title: 'Restart stock dashboard?',
                    body: 'Stops the original stock dashboard, starts it again and leaves it in front.\n\n'
                        'To return to OpenDash: tap "← OpenDash" at the top of the screen. '
                        'If it is not there, open stock Settings → Reboot Scooter.',
                    primaryLabel: 'Restart stock',
                    onPrimary: ref.read(recoveryPanelProvider.notifier).confirm,
                    secondaryLabel: ConfirmCard.cancelLabel,
                    onSecondary: ref.read(recoveryPanelProvider.notifier).cancel,
                  ),
                RecoveryAsk.stop => ConfirmCard(
                    key: const ValueKey('recovery-stop-stock-confirm'),
                    width: 520,
                    title: 'Stop stock dashboard?',
                    body: 'Closes the stock dashboard if it is still running behind OpenDash. OpenDash stays on screen.',
                    primaryLabel: 'Stop it',
                    onPrimary: ref.read(recoveryPanelProvider.notifier).confirm,
                    secondaryLabel: ConfirmCard.cancelLabel,
                    onSecondary: ref.read(recoveryPanelProvider.notifier).cancel,
                  ),
                RecoveryAsk.open => ConfirmCard(
                    key: const ValueKey('recovery-open-stock-confirm'),
                    width: 520,
                    title: 'Open stock dashboard?',
                    body: 'Puts the stock dashboard in front of OpenDash.\n\n'
                        'To return to OpenDash: tap "← OpenDash" at the top of the screen. '
                        'If it is not there, open stock Settings → Reboot Scooter.',
                    primaryLabel: 'Open it',
                    onPrimary: ref.read(recoveryPanelProvider.notifier).confirm,
                    secondaryLabel: ConfirmCard.cancelLabel,
                    onSecondary: ref.read(recoveryPanelProvider.notifier).cancel,
                  ),
              },
            ),
          if (offPrompt != null)
            Positioned.fill(
              child: ConfirmCard(
                key: const ValueKey('feature-off-prompt'),
                title: 'Turn off ${offPrompt.label.toLowerCase()}?',
                titleColor: DashColors.warning,
                body: offPromptBody(offPrompt),
                primaryLabel: 'Turn off',
                width: 520,
                primaryColor: DashColors.warning,
                onPrimary: riding.confirmOff,
                secondaryLabel: 'Keep it on',
                onSecondary: riding.dismissOffPrompt,
                onDismiss: riding.dismissOffPrompt,
              ),
            ),
          if (ref.watch(riderResetPromptProvider))
            Positioned.fill(
              child: ConfirmCard(
                key: const ValueKey('rider-reset-confirm'),
                width: 520,
                title: 'Reset your dashboard settings?',
                body: 'Your theme, brightness, sounds, units, shortcut key and tips go back to how OpenDash came, '
                    'and the tour shows again. Other riders, your apps, the passcode and the scooter\'s own settings stay.',
                primaryLabel: 'Reset',
                onPrimary: ref.read(riderResetPromptProvider.notifier).confirm,
                secondaryLabel: ConfirmCard.cancelLabel,
                onSecondary: ref.read(riderResetPromptProvider.notifier).cancel,
              ),
            ),
          if (vacationPrompt)
            Positioned.fill(
              child: ConfirmCard(
                key: const ValueKey('vacation-prompt'),
                title: 'Turn on vacation mode?',
                titleColor: DashColors.warning,
                body: 'Once locked, the scooter shuts down and stays in vacation mode until it is unlocked again.\n\n'
                    'First unplug the charger, park, and put the side stand down.',
                primaryLabel: 'Lock now',
                width: 560,
                primaryColor: DashColors.warning,
                onPrimary: riding.confirmVacation,
                secondaryLabel: 'Cancel',
                onSecondary: riding.dismissVacationPrompt,
              ),
            ),
        ],
      ),
    );
  }
}
