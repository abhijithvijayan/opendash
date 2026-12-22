import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/app_catalog.dart';
import '../../../models/wifi_name.dart';
import '../../../providers/mock_provider.dart';
import '../../../services/analytics_logger.dart';
import '../../../state/apps_state.dart';
import '../../../state/media_state.dart';
import '../../../state/wifi_name_state.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import '../../../widgets/status_bar/status_icons.dart';
import '../settings_look.dart';
import '../widgets.dart';
import 'cell_firewall_panel.dart';
import 'drive_lte_panel.dart';
import '../../../theme/tokens.dart';

class ConnectivitySection extends ConsumerWidget {
  const ConnectivitySection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bt = ref.watch(vehicleProvider.select((v) => v.btConnected));
    final device = ref.watch(vehicleProvider.select((v) => v.btDeviceName));
    final adapterName = ref.watch(vehicleProvider.select((v) => v.btAdapterName));
    final (wifiMac, ip, btMac) = ref.watch(vehicleProvider.select((v) => (v.wifiMac, v.ipAddress, v.btMac)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Wi-Fi'),
        // An app on Android 10 cannot switch Wi-Fi (blocked from target
        // 29) and reads the connected network's name only with location
        // allowed and on, so the head unit shows the link state, the name
        // where Android gives it, and sends the rider to Android Settings
        // for the rest.
        const _Wifi(),
        const SizedBox(height: 8),
        PrimaryButton(
          'Choose a Wi-Fi network',
          key: const ValueKey('wifi-panel'),
          onTap: () {
            uiTap('wifi-panel');
            ref.read(appManagerProvider.notifier).openWifiPanel('connectivity');
          },
        ),
        const SizedBox(height: 6),
        Text("Android's Wi-Fi list. Tapping the status bar's Wi-Fi icon opens it too.", style: DashText.caption(20, color: DashColors.ash)),
        const SizedBox(height: 12),
        const _SystemPageButton(
            ValueKey('hotspot-settings'),
            page: 'hotspot',
            label: 'Hotspot',
            caption: "The scooter's own hotspot: switch it on or off and set its password. The arrow at the top of that page comes back here.",
          ),
        const SettingsDivider(),
        const SectionHeader('Mobile data'),
        const CellFirewallPanel(),
        const SizedBox(height: 16),
        const DriveLtePanel(),
        const SettingsDivider(),
        const SectionHeader('Bluetooth'),
        // This row only reports; the controls are on the Bluetooth screen
        // behind Manage Devices (HSSS, bt_settings.dart).
        _StatusRow(
          key: const ValueKey('bt-status'),
          label: 'Bluetooth',
          on: bt,
          text: bt ? (device.isEmpty ? 'Phone' : device) : 'No phone connected',
        ),
        const SizedBox(height: 8),
        PrimaryButton(
          'Manage devices ›',
          key: const ValueKey('manage-devices'),
          onTap: ref.read(btScreenOpenProvider.notifier).open,
        ),
        const SettingsDivider(),
        // Addresses and names a rider seldom needs: folded away.
        FoldRow(
          key: const ValueKey('connectivity-details'),
          id: 'connectivity-details',
          label: 'Details',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (wifiMac.isNotEmpty) KeyValueRow('Wi-Fi address (MAC)', wifiMac),
              if (ip.isNotEmpty) KeyValueRow('IP address', ip, key: const ValueKey('wifi-ip')),
              // The adapter address reads 02:00:00:00:00:00 for a non-system
              // app, so the head unit never fills it.
              if (btMac.isNotEmpty) KeyValueRow('Bluetooth address', btMac),
              if (adapterName.isNotEmpty) KeyValueRow('Bluetooth name', adapterName, key: const ValueKey('bt-scooter-name')),
              const SizedBox(height: 8),
              const _AndroidSettingsButton(ValueKey('wifi-android-settings'), 'Everything else about Wi-Fi and Bluetooth is in Android Settings.'),
            ],
          ),
        ),
      ],
    );
  }
}

class _Wifi extends ConsumerStatefulWidget {
  const _Wifi();

  @override
  ConsumerState<_Wifi> createState() => _WifiState();
}

class _WifiState extends ConsumerState<_Wifi> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(wifiNameAccessProvider.notifier).screenOpened();
    });
  }

  @override
  Widget build(BuildContext context) {
    // Also when the network comes up, or the reason is first heard, with
    // the section already open.
    ref.listen(vehicleProvider.select((v) => v.wifiConnected && v.wifiName.reason == WifiNameReason.permission), (_, need) {
      if (need) ref.read(wifiNameAccessProvider.notifier).screenOpened();
    });
    final (on, name) = ref.watch(vehicleProvider.select((v) => (v.wifiConnected, v.wifiName)));
    final refused = ref.watch(wifiNameAccessProvider);
    final hint = !on
        ? null
        : switch (name.reason) {
            WifiNameReason.permission when !refused => 'Allow location to show the network name',
            WifiNameReason.locationOff => 'Turn on location to show the network name',
            _ => null,
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatusRow(
          key: const ValueKey('wifi-status'),
          label: 'Wi-Fi',
          on: on,
          text: !on ? 'Not connected' : (name.known ? name.ssid : 'Online'),
          icon: on && name.known && name.level != null ? WifiIcon(key: const ValueKey('wifi-signal'), on: true, level: name.level) : null,
        ),
        if (hint != null) Text(hint, key: const ValueKey('wifi-name-hint'), style: DashText.caption(20, color: DashColors.ash)),
      ],
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({super.key, required this.label, required this.on, required this.text, this.icon});
  final String label;
  final bool on;
  final String text;
  final Widget? icon;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: DashTouch.row,
        child: Row(
          children: [
            SizedBox(width: 220, child: Text(label, style: DashText.caption(20))),
            Expanded(
              child: Text(text, style: DashText.value(20, color: on ? null : DashColors.ash), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (icon != null) ...[icon!, const SizedBox(width: 12)],
            if (on) _Badge('Connected', DashColors.eco),
          ],
        ),
      );
}

/// Opens the catalog's Android Settings entry: passcode first, then the
/// return pill, like opening it from Apps.
class _AndroidSettingsButton extends ConsumerWidget {
  const _AndroidSettingsButton(Key key, this.caption) : super(key: key);
  final String caption;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PrimaryButton(
            'Open Android Settings',
            onTap: () {
              uiTap('open-android-settings', {'from': 'connectivity'});
              ref.read(appManagerProvider.notifier).launch(appCatalog.firstWhere((a) => a.id == CatalogApp.androidSettingsId));
            },
          ),
          const SizedBox(height: 6),
          Text(caption, style: DashText.caption(20, color: DashColors.ash)),
          const SizedBox(height: 12),
        ],
      );
}

class _SystemPageButton extends ConsumerWidget {
  const _SystemPageButton(Key key, {required this.page, required this.label, required this.caption}) : super(key: key);
  final String page;
  final String label;
  final String caption;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PrimaryButton(
            label,
            onTap: () {
              uiTap('open-system-page', {'page': page});
              ref.read(appManagerProvider.notifier).openSystemPage(page, label);
            },
          ),
          const SizedBox(height: 6),
          Text(caption, style: DashText.caption(20, color: DashColors.ash)),
          const SizedBox(height: 12),
        ],
      );
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 1.5),
          borderRadius: BorderRadius.circular(SettingsLook.of(context).radius ?? DashRadius.chip),
        ),
        child: Text(text, style: DashText.caption(20, color: color)),
      );
}
