import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants.dart' show linkEnginePackage;
import '../../services/analytics_logger.dart';
import '../../services/platform_provider.dart';
import '../../providers/mock_provider.dart' show vehicleProvider;
import '../../state/link_state.dart';
import '../../state/link_status.dart';
import '../../state/link_update.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/widgets.dart';

/// Settings → Updates → Over-the-air updates: lets OpenDash fetch its own
/// updates and catalogue over the scooter's own data when the normal path
/// cannot reach them, through the separate OpenDash Link engine app. On by
/// default; the rider can turn it off here. Scoped to OpenDash's update
/// traffic — not a general VPN.
/// The version of OpenDash Link on this scooter, as the app names itself;
/// '' when it is not installed. Read again when its build changes. A rider
/// had to open Android's app list to learn which one was there (owner,
/// 2026-12-22).
final linkEngineNameProvider = FutureProvider.autoDispose<String>((ref) {
  ref.watch(linkUpdateProvider.select((u) => u.installed));
  return ref.read(platformServiceProvider).partInstalledName(linkEnginePackage);
});

class LinkCard extends ConsumerWidget {
  const LinkCard({super.key});

  /// [engine] is whether the OpenDash Link app is installed; null while that
  /// is still being asked.
  static String line(LinkState s, {bool? engine}) {
    if (!s.enabled) return 'Off. OpenDash updates only over the normal network.';
    if (engine == false) return 'On, but OpenDash Link, the part that carries it, is not on this scooter yet.';
    // A build that can ask for its setup itself gets it on Wi-Fi; one that
    // cannot (a fork, a local build) gets it only from the companion.
    if (!s.hasConfig) {
      return LinkNotifier.canFetch
          ? 'On. It gets its setup by itself the next time the scooter is on Wi-Fi.'
          : 'On. Waiting for its setup from the companion app.';
    }
    return s.up
        ? 'On. The link is set up and used when the normal path cannot reach an update.'
        : 'On and set up. Used only when the normal path cannot reach an update.';
  }

  /// Where OpenDash Link itself stands (the engine app: a part of OpenDash,
  /// found, downloaded and offered by OpenDash, never from Apps), with the
  /// one thing the rider can do about it; null when there is nothing to say.
  static ({String text, String? action, String? id})? engineLine(LinkUpdateData u, {bool? consent}) {
    final release = u.release;
    final name = release == null ? 'OpenDash Link' : 'OpenDash Link ${release.version}';
    switch (u.status) {
      case LinkUpdateStatus.available:
        return (
          text: u.fresh
              ? '$name can be added. It downloads by itself on Wi-Fi.'
              : '$name is out. It downloads by itself on Wi-Fi.',
          action: 'Download',
          id: 'link-download',
        );
      case LinkUpdateStatus.downloading:
        return (text: 'Downloading $name · ${u.progress}%', action: null, id: null);
      case LinkUpdateStatus.ready:
        return (text: '$name is downloaded and checked. Android will ask you to confirm.', action: 'Install', id: 'link-install');
      case LinkUpdateStatus.installing:
        return (text: 'Installing $name…', action: null, id: null);
      case LinkUpdateStatus.failed:
        return (text: '$name: ${u.error}.', action: 'Try again', id: 'link-retry');
      case LinkUpdateStatus.idle:
        // Off Wi-Fi the sources can take most of a minute to give up.
        if (u.checking) return (text: 'Looking for OpenDash Link…', action: null, id: null);
        if (u.fresh) return (text: 'OpenDash looks for OpenDash Link and offers it here.', action: 'Look now', id: 'link-check');
        if (consent == false) return (text: 'Android\'s VPN permission is still needed.', action: 'Allow', id: 'link-consent');
        return null;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(linkStateProvider);
    final n = ref.read(linkStateProvider.notifier);
    final engine = ref.watch(linkEngineInstalledProvider).asData?.value;
    final update = ref.watch(linkUpdateProvider);
    final un = ref.read(linkUpdateProvider.notifier);
    // The card reads whether the engine is there each time it opens: when
    // it is not, the updater is told, so it has an Install to offer.
    ref.listen(linkEngineInstalledProvider, (_, there) {
      if (there.asData?.value == false) un.refreshInstalled();
    });
    final consent = ref.watch(linkConsentProvider).asData?.value;
    final about = s.enabled ? engineLine(update, consent: consent) : null;
    final name = ref.watch(linkEngineNameProvider).asData?.value ?? '';
    final now = linkStatusView(
      link: s,
      engine: engine,
      status: ref.watch(linkStatusProvider),
      full: name.contains('+full'),
      wifi: ref.watch(vehicleProvider.select((v) => v.wifiConnected && v.wifiValidated)),
    );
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
            'A second route to OpenDash updates where the usual one is blocked. It runs as a VPN that carries only updates. The scooter’s own SIM does not carry updates: they still need Wi-Fi or a hotspot.',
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
          if (now != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    now.text,
                    key: const ValueKey('link-status'),
                    style: DashText.caption(
                      DashType.floor,
                      color: now.ok == true ? DashColors.eco : (now.ok == false ? DashColors.warning : DashColors.bone),
                    ),
                  ),
                ),
                if (now.canRetry) ...[
                  const SizedBox(width: 12),
                  PrimaryButton(
                    'Try now',
                    key: const ValueKey('link-try-now'),
                    onTap: () {
                      uiTap('link-try-now');
                      n.retryNow();
                    },
                  ),
                ],
              ],
            ),
          ],
          if (name.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              // The private build names itself "+full": it carries every app.
              'Installed: OpenDash Link $name${name.contains('+full') ? ' (private build)' : ''}',
              key: const ValueKey('link-version'),
              style: DashText.caption(DashType.floor),
            ),
          ],
          if (about != null) ...[
            const SizedBox(height: 8),
            Text(about.text, key: const ValueKey('link-engine-line'), style: DashText.caption(DashType.floor, color: DashColors.bone)),
            if (about.action != null) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: PrimaryButton(
                  about.action!,
                  key: ValueKey(about.id!),
                  onTap: () {
                  uiTap(about.id!);
                  switch (about.id) {
                    case 'link-download':
                      un.startDownload();
                    case 'link-install':
                      un.startInstall();
                    case 'link-retry':
                      un.retry();
                    case 'link-check':
                      un.check();
                    case 'link-consent':
                      n.askConsent();
                  }
                  },
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
