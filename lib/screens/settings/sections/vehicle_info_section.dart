import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/vehicle_data.dart';
import '../../../models/version_text.dart';
import '../../../providers/mock_provider.dart';
import '../../../providers/stock_profile.dart';
import '../../../services/analytics_logger.dart';
import '../../../services/diagnostics_methods.dart';
import '../../../state/rider_state.dart';
import '../../../state/riding_lockout.dart';
import '../../../state/scooter_capabilities.dart';
import '../../../state/scooter_restart.dart';
import '../../../state/settings_state.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/overlays/soh_dialog.dart';
import '../widgets.dart';
import 'help_section.dart';
import 'profile_section.dart';
import 'riding_section.dart' show BackupControlsGroup;

/// The scooter's name and model (once Profile), its battery and service,
/// its numbers, the software versions folded away, the restart, what to
/// set around a broken part, and the rider's own way back to the defaults.
class MyScooterSection extends StatelessWidget {
  const MyScooterSection({super.key});

  @override
  Widget build(BuildContext context) => const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [ProfileSection(), VehicleInfoSection(), _Restart(), BackupControlsGroup(), _StartOver()],
      );
}

/// The whole scooter restarted, as stock's "Reboot Scooter": only where
/// the head unit can run it, gated in [ScooterRestart].
class _Restart extends ConsumerWidget {
  const _Restart();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(scooterCapabilitiesProvider.select((c) => c.diagnostics(DiagMethod.execute)))) return const SizedBox.shrink();
    if (ref.watch(restartFocusProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        Scrollable.ensureVisible(context, alignment: 0.05);
        ref.read(restartFocusProvider.notifier).done();
      });
    }
    final available = ref.watch(vehicleProvider.select(restartAvailable));
    return Column(
      key: const ValueKey('my-scooter-restart'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsDivider(),
        const SectionHeader('Restart'),
        Opacity(
          opacity: available ? 1 : 0.4,
          child: PrimaryButton(
            'Restart scooter',
            key: const ValueKey('vehicle-restart'),
            icon: Icon(Icons.restart_alt_rounded, size: 22, color: DashColors.bone),
            onTap: () {
              uiTap('vehicle-restart');
              ref.read(scooterRestartProvider.notifier).request('settings');
            },
          ),
        ),
        const SizedBox(height: 8),
        Text('For when the scooter misbehaves. Parked and unplugged only. Asks for the passcode. Takes about a minute.',
            style: DashText.caption(20, color: DashColors.ash)),
      ],
    );
  }
}

class _StartOver extends ConsumerWidget {
  const _StartOver();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SettingsDivider(),
          const SectionHeader('Your settings'),
          RecoveryCard(
            id: 'rider-reset',
            title: 'Reset my dashboard settings',
            caption: 'Your theme, brightness, sounds, units, shortcut key and tips go back to how OpenDash came. '
                'Only yours: other riders, your apps, the passcode and the scooter\'s own settings stay.',
            action: 'Reset',
            enabled: !ref.watch(ridingLockoutProvider),
            onTap: () {
              uiTap('rider-reset');
              ref.read(riderResetPromptProvider.notifier).ask();
            },
          ),
        ],
      );
}

class VehicleInfoSection extends ConsumerWidget {
  const VehicleInfoSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(vehicleProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Battery and service'),
        GestureDetector(
          key: const ValueKey('soh-row'),
          behavior: HitTestBehavior.opaque,
          onTap: ref.read(sohPopupOpenProvider.notifier).open,
          child: SizedBox(
            height: DashTouch.row,
            child: Row(
              children: [
                SizedBox(width: 220, child: Text('Battery health', style: DashText.caption(20))),
                Builder(builder: (_) {
                  final good = v.batteryHealthKnown ? v.batteryHealthGood : null;
                  return Text(healthSummary(good, v.batteryHealthReportedMs), key: const ValueKey('soh-status'), style: DashText.value(20, color: healthColor(good)));
                }),
                const SizedBox(width: 10),
                Icon(Icons.info_outline_rounded, size: 20, color: DashColors.ash),
              ],
            ),
          ),
        ),
        if (v.serviceIndicator && VehicleData.serviceIndicatorVerified)
          SizedBox(
            key: const ValueKey('service-due-row'),
            height: DashTouch.row,
            child: Row(
              children: [
                SizedBox(width: 220, child: Text('Service', style: DashText.caption(20))),
                Text('Service due', style: DashText.value(20, color: DashColors.warning)),
              ],
            ),
          ),
        if (v.vin.isNotEmpty) MaskedValueRow('VIN', v.vin, field: 'vin'),
        // Never filled on the head unit: Android 10 keeps the ICCID behind
        // READ_PRIVILEGED_PHONE_STATE and HHMIS has no key for it.
        if (v.iccid.isNotEmpty) MaskedValueRow('SIM card (ICCID)', v.iccid, field: 'iccid'),
        const SettingsDivider(),
        // Thirteen module versions are for a report, not for reading.
        FoldRow(
          key: const ValueKey('software-versions'),
          id: 'software-versions',
          label: 'Software versions',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // A version with no source on this build, or only zeroes, has no row.
              for (final (k, value) in v.versionRows(StockProfile.of(ref.watch(scooterCapabilitiesProvider).software).osVersionLabel))
                if (!versionAbsent(value)) KeyValueRow(k, value),
            ],
          ),
        ),
      ],
    );
  }
}
