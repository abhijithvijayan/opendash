import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/log_privacy.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';

/// The connection check of Settings → Developer: whether it is running, and
/// what the last one found, a line per network and per address.
///
/// Held here and not in the page, so a check outlives the page: once
/// Settings was closed 19 s into one, the answer arrived a second
/// later at a page that was gone, and OpenDash went to its error screen
/// without logging what the check had found.
final connectionCheckProvider =
    NotifierProvider<ConnectionCheck, ({bool running, List<String>? lines})>(ConnectionCheck.new);

class ConnectionCheck extends Notifier<({bool running, List<String>? lines})> {
  @override
  ({bool running, List<String>? lines}) build() => (running: false, lines: null);

  static String _ms(Object? v) => v == null ? '' : ' ${v}ms';

  /// The update mirror is named on screen by what it is, not its address
  /// (owner, 2026-12-07: not to be named publicly); the log keeps the host.
  static String _label(Object? host) => host == 'opendash-releases.abhijithvijayan.workers.dev' ? 'update mirror' : '$host';

  /// The release list asked whole, to see how much of a large answer a
  /// network lets through: on the scooter's mobile data (2026-12-07) small
  /// answers arrived and the release list never did.
  static const _volume = {'github_by_address': 'GitHub by address', 'mirror': 'update mirror'};

  static String _kb(Object? bytes) => '${(bytes is int ? bytes : 0) ~/ 1024} KB';

  /// While a VPN covers OpenDash, Android refuses a socket pinned to the
  /// network under it (EPERM) before anything is sent: that says nothing
  /// about the network.
  static bool _under(Map<String, Object?> n) {
    final c = n['cloudflare'];
    return n['transport'] != 'vpn' && c is Map && c['ok'] != true && '${c['error']}'.contains('EPERM');
  }

  /// One line per network, then one per address: how far it got.
  static List<String> describe(List<Map<String, Object?>> networks) {
    if (networks.isEmpty) return ['No network: neither Wi-Fi nor mobile data is up.'];
    final link = networks.any((n) => n['transport'] == 'vpn');
    return [
      for (final n in networks) ...[
        '${switch (n['transport']) {
          'wifi' => 'Wi-Fi',
          'mobile' => 'Mobile data',
          'vpn' => 'Update link',
          _ => 'Other network',
        }}'
            '${n['default'] == true ? ' (in use)' : ''}: '
            '${n['validated'] == true ? 'internet confirmed by Android' : 'internet not confirmed by Android'}'
            ' · DNS ${(n['dns'] as List?)?.join(', ') ?? 'none'}'
            '${n['private_dns'] == 'off' ? '' : ' · private DNS ${n['private_dns']}'}'
            '${n['ipv4'] == null ? '' : ' · IPv4 ${n['ipv4'] == true ? 'yes' : 'no'}, IPv6 ${n['ipv6'] == true ? 'yes' : 'no'}'}'
            '${n['mtu'] is int && n['mtu'] != 0 ? ', MTU ${n['mtu']}' : ''}',
        if (link && _under(n))
          '  Carried by the update link while it is on: tested below, not on its own.'
        else ...[
        if (n['cloudflare'] case final Map c)
          '  1.1.1.1 (used for OpenDash downloads): '
              '${c['ok'] == true ? 'answers${_ms(c['took_ms'])}' : 'no answer${_ms(c['took_ms'])}${c['error'] == null ? '' : ' · ${c['error']}'}'}'
              ' · system-wide Private DNS ${c['dot'] == true ? 'would be reachable' : 'port not reachable'}',
        if (n['resolvers'] case final List rs when rs.isNotEmpty)
          '  Name lookups: ${[
            for (final r in rs)
              if (r is Map) '${r['name']} ${r['ok'] == true ? 'answers${_ms(r['took_ms'])}' : 'no answer${_ms(r['took_ms'])}'}',
          ].join(' · ')}',
        if (n['direct'] case final Map d)
          '  ${d['host']} (by address): ${switch (d['stage']) {
            'done' => 'reached (HTTP ${d['status']}) · answer${_ms(d['https_ms'])}',
            'https' => 'no answer over HTTPS${_ms(d['failed_ms'])}',
            _ => 'address not found${_ms(d['failed_ms'])}',
          }}${d['stage'] != 'done' && d['error'] != null ? ' · ${d['error']}' : ''}',
        for (final v in n['volume'] as List? ?? const [])
          if (v is Map && _volume[v['what']] != null)
            '  A large answer, ${_volume[v['what']]}: ${switch (v) {
              {'done': true} => 'all ${_kb(v['bytes'])}',
              {'status': _?} => 'stopped after ${_kb(v['bytes'])}',
              _ => 'no answer',
            }}${_ms(v['ms'])}${v['done'] != true && v['error'] != null ? ' · ${v['error']}' : ''}',
        for (final h in (n['hosts'] as List? ?? const []).cast<Map<String, Object?>>())
          '  ${_label(h['host'])}: ${switch (h['stage']) {
            'done' => 'reached (HTTP ${h['status']}) · name${_ms(h['dns_ms'])}, connect${_ms(h['connect_ms'])}, answer${_ms(h['https_ms'])}',
            'https' => 'connected, then no answer over HTTPS${_ms(h['failed_ms'])}',
            'connect' => 'name found${_ms(h['dns_ms'])}, could not connect${_ms(h['failed_ms'])}',
            _ => 'name not found (DNS)${_ms(h['failed_ms'])}',
          }}${h['stage'] != 'done' && h['error'] == null ? ' · still waiting after 20 s' : ''}'
              '${h['stage'] != 'done' && h['error'] != null ? ' · ${h['error']}' : ''}',
        ],
      ],
    ];
  }

  Future<void> run() async {
    if (state.running) return;
    state = (running: true, lines: state.lines);
    List<String> lines;
    try {
      final networks = await ref.read(platformServiceProvider).networkCheck();
      if (!ref.mounted) return;
      final v = ref.read(vehicleProvider);
      logEvent('net', 'check', {'wifi': v.wifiConnected, 'signal': v.signalBars, 'networks': LogPrivacy.networks(networks)});
      lines = describe(networks);
    } catch (e) {
      logEvent('net', 'check', {'error': LogPrivacy.error(e)});
      if (!ref.mounted) return;
      lines = ['The check could not be run on this platform.'];
    }
    state = (running: false, lines: lines);
  }
}
