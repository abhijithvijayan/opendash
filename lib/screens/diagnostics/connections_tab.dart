import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/diagnostics_methods.dart';
import '../../state/scooter_capabilities.dart';
import '../../services/build_info.dart';
import '../../models/connection_health.dart';
import '../../providers/battery_diagnostics_provider.dart';
import '../../providers/mock_provider.dart';
import '../../services/analytics_logger.dart';
import '../../state/access_state.dart';
import '../../models/app_catalog.dart' show AppSection;
import '../../state/apps_state.dart';
import '../../state/helper_status.dart';
import '../../state/link_state.dart';
import '../../state/link_status.dart';
import '../ota/link_card.dart';
import '../../state/outside_apps.dart';
import '../../state/riding_lockout.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../settings/settings_look.dart';
import '../settings/widgets.dart';
import '../../theme/tokens.dart';
import 'battery_tab.dart';

/// Is the dashboard actually hearing the scooter? HHMIS (vehicle data), the
/// CAN stream over gRPC, and the app itself, refreshed once a second while
/// the tab is open. Saves a log pull for "is it connected" questions.
class ConnectionsTab extends ConsumerStatefulWidget {
  const ConnectionsTab({super.key});

  static const refresh = Duration(seconds: 1);

  @override
  ConsumerState<ConnectionsTab> createState() => _ConnectionsTabState();
}

class _ConnectionsTabState extends ConsumerState<ConnectionsTab> {
  Timer? _timer;
  HhmisHealth? _prevHhmis;
  GrpcHealth? _prevGrpc;
  int? _batchRate;
  int? _frameRate;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(ConnectionsTab.refresh, (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hhmis = ref.read(vehicleProvider.notifier).health;
    final grpc = ref.read(batteryDiagnosticsProvider.notifier).health;
    final busReadable = ref.watch(scooterCapabilitiesProvider.select((c) => c.diagnostics(DiagMethod.init)));
    if (hhmis != null && _prevHhmis != null && hhmis.batches >= _prevHhmis!.batches) {
      _batchRate = hhmis.batches - _prevHhmis!.batches;
    }
    if (grpc != null && _prevGrpc != null && grpc.frames >= _prevGrpc!.frames) {
      _frameRate = grpc.frames - _prevGrpc!.frames;
    }
    _prevHhmis = hhmis;
    _prevGrpc = grpc;
    final riding = ref.watch(ridingLockoutProvider);
    // The update link, as Settings → Updates says it: where a rider looks
    // when something will not load away from Wi-Fi.
    final link = ref.watch(linkStateProvider);
    final linkName = ref.watch(linkEngineNameProvider).asData?.value ?? '';
    final linkEngine = ref.watch(linkEngineInstalledProvider).asData?.value;
    final linkNow = linkStatusView(
      link: link,
      engine: linkEngine,
      status: ref.watch(linkStatusProvider),
      full: linkName.contains('+full'),
      wifi: ref.watch(vehicleProvider.select((v) => v.wifiConnected && v.wifiValidated)),
    );

    // Opaque: the whole section is one target, gaps between its rows too.
    return ColoredBox(
      key: const ValueKey('diag-connections'),
      color: const Color(0x00000000),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _LinkCard(
                    key: const ValueKey('diag-link-scooter'),
                    title: 'Scooter data',
                    what: 'What the scooter reports: speed, battery, modes. From its own service.',
                    state: hhmis == null
                        ? 'Mock data'
                        : hhmis.connectedForMicros == null
                            ? 'Not linked'
                            : hhmis.stale
                                ? 'Linked, data frozen'
                                : 'Linked',
                    ok: hhmis == null || (hhmis.connectedForMicros != null && !hhmis.stale),
                    detail: hhmis?.connectedForMicros == null ? null : 'For ${_duration(hhmis!.connectedForMicros!)}',
                    action: Opacity(
                      opacity: riding ? 0.4 : 1,
                      child: PrimaryButton(
                        riding ? 'Stop first' : 'Reconnect',
                        key: const ValueKey('conn-reattach'),
                        onTap: () {
                          if (riding) return;
                          uiTap('conn-reattach');
                          ref.read(vehicleProvider.notifier).reattachNow();
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: BatteryTab.gap),
                Expanded(
                  child: _LinkCard(
                    key: const ValueKey('diag-link-bus'),
                    title: 'Bus',
                    what: 'Cells, switches and fault codes, read straight off the scooter.',
                    state: grpc == null
                        ? 'Mock data'
                        : !busReadable
                            ? "Not on this scooter"
                            : grpc.connected
                                ? (grpc.receivingFrames ? 'Streaming' : 'Linked, nothing yet')
                                : 'Retrying',
                    ok: grpc == null ? true : (busReadable ? grpc.connected && grpc.receivingFrames : null),
                    detail: grpc == null || !grpc.connected ? null : _frameRate == null ? null : '$_frameRate frames a second',
                    action: Opacity(
                      opacity: riding ? 0.4 : 1,
                      child: PrimaryButton(
                        riding ? 'Stop first' : 'Reconnect',
                        key: const ValueKey('conn-reconnect'),
                        onTap: () {
                          if (riding) return;
                          uiTap('conn-reconnect');
                          ref.read(batteryDiagnosticsProvider.notifier).reconnectNow();
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: BatteryTab.gap),
                Expanded(
                  child: _LinkCard(
                    key: const ValueKey('diag-link-app'),
                    title: 'OpenDash',
                    what: 'This dashboard.',
                    state: 'Running',
                    ok: true,
                    detail: '${BuildInfo.label} · up ${_duration(AnalyticsLogger.instance.monoMicros)} · log ${_logSize()}',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: BatteryTab.gap),
          FoldRow(
            id: 'diag-links-details',
            label: 'Connection details',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionHeader('Update link'),
                DiagLine(
                  'Status',
                  linkNow?.text ?? LinkCard.line(link, engine: linkEngine),
                  key: const ValueKey('diag-update-link'),
                  ok: linkNow?.ok,
                ),
                if (linkName.isNotEmpty) DiagLine('OpenDash Link', linkName, key: const ValueKey('diag-update-link-version'), ok: null),
                const SectionHeader('Vehicle data (HHMIS)'),
                if (hhmis == null)
                  const DiagLine('Source', 'Mock data', ok: null)
                else ...[
                  DiagLine(
                    'Status',
                    hhmis.connectedForMicros == null
                        ? 'Not connected'
                        : hhmis.stale
                            ? 'Connected, data frozen'
                            : 'Connected ${_duration(hhmis.connectedForMicros!)}',
                    ok: hhmis.connectedForMicros != null && !hhmis.stale,
                  ),
                  DiagLine('Last data', hhmis.lastDataAgoMicros == null ? '—' : '${_ago(hhmis.lastDataAgoMicros!)} ago',
                      ok: hhmis.lastDataAgoMicros != null && hhmis.lastDataAgoMicros! < 3000000),
                  DiagLine('Updates', _batchRate == null ? '—' : '$_batchRate / s', ok: null),
                  DiagLine('Callback slot', hhmis.inFront ? (hhmis.stale ? 'Probably taken' : 'Held') : 'Not checked (in background)',
                      ok: hhmis.inFront ? !hhmis.stale : null),
                  DiagLine('Re-attaches', '${hhmis.reattaches}', ok: null),
                  DiagLine('Start-up handshake', hhmis.projectLoadedSent ? 'Sent' : 'Waiting for park / charging', ok: null),
                  DiagLine('Touch heartbeat', switch (hhmis.touchOn) { true => 'Touch', false => 'Idle', null => '—' }, ok: null),
                  DiagLine(
                    'Last command',
                    hhmis.lastCommand == null ? '—' : '${hhmis.lastCommand} · ${hhmis.lastCommandOk == true ? 'ok' : 'failed'} · ${hhmis.lastCommandMs} ms',
                    ok: hhmis.lastCommandOk,
                  ),
                  DiagLine('Last vehicle message', hhmis.lastVehicleCommand == null ? '—' : '#${hhmis.lastVehicleCommand}', ok: null),
                  DiagLine('Last popup', hhmis.lastPopupId == null ? '—' : 'id ${hhmis.lastPopupId}', ok: null),
                ],
                const SizedBox(height: BatteryTab.gap),
                const SectionHeader('CAN bus (gRPC)'),
                if (grpc == null)
                  const DiagLine('Source', 'Mock data', ok: null)
                else ...[
                  DiagLine(
                    'Status',
                    !busReadable
                        ? "Not on this scooter's software"
                        : grpc.connected ? (grpc.receivingFrames ? 'Streaming' : 'Connected, no frames yet') : 'Retrying in ≤ ${grpc.backoffSeconds} s',
                    ok: grpc.connected && grpc.receivingFrames,
                  ),
                  DiagLine('Stream', grpc.dump ? 'Dump fallback' : 'ReadCanStream', ok: null),
                  DiagLine('Last frame', grpc.lastFrameAgoMicros == null ? '—' : '${_ago(grpc.lastFrameAgoMicros!)} ago',
                      ok: grpc.lastFrameAgoMicros != null && grpc.lastFrameAgoMicros! < 3000000),
                  DiagLine('Frames', _frameRate == null ? '—' : '$_frameRate / s', ok: null),
                  DiagLine('Connect attempts', '${grpc.attempt}', ok: null),
                  if (grpc.lastWindowByCanId.isNotEmpty)
                    DiagLine(
                      'Per CAN ID (10 s)',
                      (grpc.lastWindowByCanId.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
                          .map((e) => '${e.key} ${e.value}')
                          .join('  '),
                      ok: null,
                    ),
                ],
                const SizedBox(height: BatteryTab.gap),
                const SectionHeader('App'),
                DiagLine('Build', BuildInfo.label, ok: null),
                DiagLine('Up for', _duration(AnalyticsLogger.instance.monoMicros), ok: null),
                DiagLine('Memory', _memory(), ok: null),
                DiagLine('Log file', _logSize(), ok: null),
              ],
            ),
          ),
          const SizedBox(height: BatteryTab.gap),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(DashSpace.cardPad, 4, DashSpace.cardPad, DashSpace.cardPad),
            decoration: BoxDecoration(
              color: DashColors.inkLift,
              borderRadius: BorderRadius.circular(SettingsLook.of(context).radius ?? DashRadius.card),
              border: Border.all(color: DashColors.slate, width: 1.5),
            ),
            child: const _OtherAppsLines(),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  static String _ago(int micros) {
    final ms = micros ~/ 1000;
    return ms < 1000 ? '$ms ms' : '${(ms / 1000).toStringAsFixed(1)} s';
  }

  static String _duration(int micros) {
    final s = micros ~/ 1000000;
    if (s < 60) return '${s}s';
    if (s < 3600) return '${s ~/ 60}m ${s % 60}s';
    return '${s ~/ 3600}h ${(s % 3600) ~/ 60}m';
  }

  static String _memory() {
    final free = AnalyticsLogger.instance.context['free_ram_mb'];
    int? rss;
    if (!kIsWeb) {
      try {
        rss = ProcessInfo.currentRss ~/ (1024 * 1024);
      } catch (_) {}
    }
    return [if (rss != null) 'app $rss MB', if (free != null) 'system free $free MB'].join(' · ').ifEmpty('—');
  }

  static String _logSize() {
    final path = AnalyticsLogger.instance.currentFilePath;
    if (path == null || kIsWeb) return 'Memory only';
    try {
      return '${(File(path).lengthSync() / (1024 * 1024)).toStringAsFixed(1)} MB';
    } catch (_) {
      return '—';
    }
  }
}

class _LinkCard extends StatelessWidget {
  const _LinkCard({super.key, required this.title, required this.what, required this.state, required this.ok, this.detail, this.action});
  final String title;
  final String what;
  final String state;
  final bool? ok;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(DashSpace.cardPad),
        decoration: BoxDecoration(
          color: DashColors.inkLift,
          borderRadius: BorderRadius.circular(SettingsLook.of(context).radius ?? DashRadius.card),
          border: Border.all(color: ok == false ? DashColors.critical.withValues(alpha: 0.6) : DashColors.slate, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: DashText.value(22))),
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: ok == null ? DashColors.ash : ok! ? DashColors.eco : DashColors.critical,
                  ),
                ),
                const SizedBox(width: 8),
                Text(state, style: DashText.caption(DashType.floor, color: DashColors.bone)),
              ],
            ),
            const SizedBox(height: 6),
            Text(what, style: DashText.caption(DashType.floor)),
            if (detail != null) ...[
              const SizedBox(height: 6),
              Text(detail!, style: DashText.caption(DashType.floor, color: DashColors.bone)),
            ],
            if (action != null) ...[
              const Spacer(),
              const SizedBox(height: 12),
              action!,
            ],
          ],
        ),
      );
}

/// What other apps may have changed on the head unit, read only: the
/// apps OpenDash warns about, the scooter's service mode, and OpenDash
/// Helper switched off while one of those apps is there (a flagged mod
/// replaces Android's list of accessibility services).
class _OtherAppsLines extends ConsumerWidget {
  const _OtherAppsLines();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final warned = ref.watch(outsideAppsProvider).warned;
    final mode = ref.watch(scooterModeProvider).value;
    final helper = ref.watch(helperStatusProvider);
    final riding = ref.watch(ridingLockoutProvider);
    final helperOff = warned.isNotEmpty && helper.installed > 0 && !helper.a11y;
    final opened = mode != null && scooterModeOpened(mode);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Other apps'),
        if (warned.isEmpty)
          const DiagLine('Apps OpenDash warns about', 'None', key: ValueKey('diag-flagged'), ok: true)
        else
          GestureDetector(
            key: const ValueKey('diag-flagged'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              uiTap('diag-flagged');
              // Apps closes Diagnostics: the warned apps are reviewed there.
              ref.read(appLauncherOpenProvider.notifier).open();
              if (ref.read(appLauncherOpenProvider)) ref.read(appsSectionProvider.notifier).set(AppSection.warned);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: DashTouch.row),
              child: Row(
                children: [
                  Container(width: 12, height: 12, decoration: BoxDecoration(shape: BoxShape.circle, color: DashColors.critical)),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${warned.length} ${warned.length == 1 ? 'app' : 'apps'} OpenDash warns about', style: DashText.value(20)),
                        Text(riding ? 'Review them in Apps › Warnings once stopped' : 'Remove or keep them in Apps › Warnings',
                            style: DashText.caption(DashType.floor)),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 28, color: DashColors.ash),
                ],
              ),
            ),
          ),
        DiagLine(
          'Service mode',
          switch (mode) {
            null || '' => '—',
            'serv' => 'Service mode is on',
            'mfg' => 'Factory mode is on',
            _ => 'Off',
          },
          key: const ValueKey('diag-scooter-mode'),
          ok: mode == null || mode.isEmpty ? null : !opened,
        ),
        if (opened)
          Padding(
            padding: const EdgeInsets.only(left: 18, bottom: 8),
            child: Text(
              'The head unit is set up for a workshop, as some mods leave it. '
              'Its service ports are then open to anyone on its Wi-Fi or hotspot. '
              'OpenDash only reads this setting and does not change it.',
              key: const ValueKey('diag-scooter-mode-help'),
              style: DashText.caption(20),
            ),
          ),
        if (helperOff) ...[
          const DiagLine('OpenDash Helper', 'Another app switched OpenDash Helper off', key: ValueKey('diag-helper-off'), ok: false),
          Padding(
            padding: const EdgeInsets.only(left: 18, top: 4, bottom: 8),
            child: Opacity(
              opacity: riding ? 0.4 : 1,
              child: PrimaryButton(
                'Turn on',
                key: const ValueKey('diag-helper-on'),
                onTap: () {
                  if (riding) return;
                  uiTap('diag-helper-on');
                  ref.read(accessProvider.notifier).setUpHelper(retry: 'Turn on');
                },
              ),
            ),
          ),
        ],
      ],
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// A label, a value and, when it means something, a green / red dot.
/// The label column is one width on every Diagnostics page, so the values
/// stand in one column; a label longer than it wraps, never cut short.
class DiagLine extends StatelessWidget {
  const DiagLine(this.label, this.value, {super.key, required this.ok});
  final String label;
  final String value;
  final bool? ok;

  /// Holds the longest fixed label ("Written since the head unit started")
  /// on one line with room to spare.
  static const labelWidth = 320.0;

  /// One line of text and its padding make the 40 a row has always been;
  /// a wrapped line adds 22.
  static const _line = 22.0;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: (40 - _line) / 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 18,
              height: _line,
              child: ok == null
                  ? null
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: ok! ? DashColors.eco : DashColors.critical),
                      ),
                    ),
            ),
            SizedBox(
              width: labelWidth,
              child: Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Text(label, style: DashText.caption(DashType.floor).copyWith(height: _line / 18)),
              ),
            ),
            Expanded(child: Text(value, style: DashText.value(18).copyWith(height: _line / 18))),
          ],
        ),
      );
}
