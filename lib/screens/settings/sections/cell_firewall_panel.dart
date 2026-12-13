import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import '../widgets.dart';

/// Native Android service owns persistence; this page only controls it.
class CellFirewallPanel extends StatefulWidget {
  const CellFirewallPanel({super.key});

  @override
  State<CellFirewallPanel> createState() => _CellFirewallPanelState();
}

class _CellFirewallPanelState extends State<CellFirewallPanel> {
  static const _channel = MethodChannel('in.abhijithvijayan.opendash.platform');
  Map<Object?, Object?>? _status;
  Timer? _poll;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_refresh());
      _poll = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
    }
  }

  Future<void> _refresh() async {
    try {
      final status = await _channel.invokeMapMethod<Object?, Object?>('cellFirewallStatus');
      if (mounted) setState(() => _status = status);
    } on PlatformException {
      if (mounted) setState(() => _error = 'Could not read protection status.');
    } on MissingPluginException {
      // Desktop previews and older platform implementations have no firewall.
    }
  }

  Future<void> _set(bool on) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final status = await _channel.invokeMapMethod<Object?, Object?>('cellFirewallSetEnabled', on);
      if (mounted) setState(() => _status = status);
    } on PlatformException {
      if (mounted) setState(() => _error = 'Could not change protection. Check its status before relying on it.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (status == null || status['supported'] != true) return const SizedBox.shrink();
    final enabled = status['enabled'] == true;
    final active = status['active'] == true;
    final error = _error ?? status['error'] as String?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('eSIM protection'),
        ToggleRow(
          key: const ValueKey('cell-firewall-toggle'),
          label: 'Block incoming cellular connections',
          caption: 'Keeps Wi-Fi access and outgoing mobile data working. Restores the block after startup and checks it every minute. '
              'There can be a brief gap during startup or after Android resets its firewall. Force-stopping or removing OpenDash stops automatic restoration.',
          value: enabled,
          onChanged: (on) { if (!_busy) unawaited(_set(on)); },
        ),
        const SizedBox(height: 6),
        Text(
          error ?? (enabled ? (active ? 'Incoming cellular connections blocked' : 'Applying protection…') : 'Automatic protection off'),
          key: const ValueKey('cell-firewall-status'),
          style: DashText.caption(20, color: error != null ? DashColors.critical : DashColors.ash),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
