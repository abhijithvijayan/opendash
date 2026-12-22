import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/platform_provider.dart';
import 'link_state.dart';

/// What the rider is told of the link right now, under the Updates card's
/// switch and in Diagnostics. Until 2026-12-22 the engine's state went to
/// the log only, and "is it connected?" had no answer on screen.
class LinkStatusView {
  const LinkStatusView(this.text, {this.ok, this.canRetry = false});
  final String text;

  /// True connected, false not, null neither (held, connecting).
  final bool? ok;

  /// Waiting between tries: "Try now" starts one.
  final bool canRetry;
}

/// "for 12 min", "for 2 h 5 min", "just now".
String linkHeldFor(int ms) {
  final min = ms ~/ 60000;
  if (min < 1) return 'just now';
  if (min < 60) return 'for $min min';
  return 'for ${min ~/ 60} h ${min % 60} min';
}

/// Null when the card's own line already says all there is (off, no
/// engine, no setup yet). [status] is `PlatformService.linkStatus`. The
/// engine's words are never shown as they are: an edge's address is in
/// them.
LinkStatusView? linkStatusView({
  required LinkState link,
  required bool? engine,
  required Map<String, Object?> status,
  required bool full,
  required bool wifi,
}) {
  if (!link.enabled || engine == false || !link.hasConfig) return null;
  final carries = full ? 'every app' : "OpenDash's updates only";
  if (!link.up) {
    return full && wifi
        ? const LinkStatusView('Off while on Wi-Fi. It starts by itself when Wi-Fi goes.')
        : const LinkStatusView('Not started.');
  }
  if (status['consent'] == false) {
    return const LinkStatusView("Not connected: it needs Android's VPN permission.", ok: false);
  }
  final detail = '${status['detail'] ?? ''}';
  final held = status['for_ms'] is int ? status['for_ms']! as int : 0;
  switch (status['state']) {
    case 'up':
      final over = detail.endsWith(' on wifi')
          ? ' over Wi-Fi'
          : detail.endsWith(' on mobile')
          ? ' over mobile data'
          : '';
      return LinkStatusView('Connected$over ${linkHeldFor(held)}, carrying $carries.', ok: true);
    case 'connecting':
      return const LinkStatusView('Connecting…');
    case 'backoff':
      final why = detail.contains('network unreachable')
          ? 'No network'
          : detail.contains('no edge reachable')
          ? 'The network did not let it through'
          : detail.contains('connection lost') || detail.contains('no answer')
          ? 'The connection dropped'
          : 'Not connected';
      return LinkStatusView('$why. It tries again by itself.', ok: false, canRetry: true);
    default:
      return const LinkStatusView('Starting…');
  }
}

/// The engine's status while something shows it: asked every [every].
final linkStatusProvider = NotifierProvider.autoDispose<LinkStatus, Map<String, Object?>>(LinkStatus.new);

class LinkStatus extends Notifier<Map<String, Object?>> {
  static const every = Duration(seconds: 3);

  @override
  Map<String, Object?> build() {
    final timer = Timer.periodic(every, (_) => read());
    ref.onDispose(timer.cancel);
    read();
    return const {};
  }

  Future<void> read() async {
    Map<String, Object?> now;
    try {
      now = await ref.read(platformServiceProvider).linkStatus();
    } catch (_) {
      now = const {};
    }
    if (ref.mounted) state = now;
  }
}
