import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/link_state.dart';
import 'package:opendash/state/link_status.dart';

void main() {
  const on = LinkState(enabled: true, up: true, hasConfig: true);

  LinkStatusView? view(Map<String, Object?> status, {LinkState link = on, bool? engine = true, bool full = false, bool wifi = false}) =>
      linkStatusView(link: link, engine: engine, status: status, full: full, wifi: wifi);

  // Owner, 2026-12-22: whether the link was connected could only be read in the log.
  test('connected: over what, for how long, and what it carries', () {
    final v = view({'state': 'up', 'for_ms': 12 * 60000, 'detail': 'udp 162.159.198.1:443 on mobile'})!;
    expect(v.text, "Connected over mobile data for 12 min, carrying OpenDash's updates only.");
    expect(v.ok, isTrue);
    expect(v.canRetry, isFalse);
    expect(
      view({'state': 'up', 'for_ms': 125 * 60000, 'detail': 'tcp 162.159.198.2:443 on every app on mobile'}, full: true)!.text,
      'Connected over mobile data for 2 h 5 min, carrying every app.',
    );
    expect(view({'state': 'up', 'for_ms': 5000, 'detail': 'udp x on wifi'})!.text, startsWith('Connected over Wi-Fi just now'));
  });

  test("never the engine's own words: an edge's address is in them", () {
    for (final s in ['up', 'backoff']) {
      final v = view({'state': s, 'for_ms': 1, 'detail': 'mobile: no edge reachable (udp: network unreachable [2606:4700:103::2]:443)'})!;
      expect(v.text, isNot(contains('2606')));
      expect(v.text, isNot(contains('443')));
    }
  });

  test('waiting between tries says why in plain words and offers Try now', () {
    final blocked = view({'state': 'backoff', 'detail': 'mobile: no edge reachable (udp: quic timeout x3; tcp: tcp timeout x1)'})!;
    expect(blocked.text, 'The network did not let it through. It tries again by itself.');
    expect(blocked.canRetry, isTrue);
    expect(blocked.ok, isFalse);
    expect(view({'state': 'backoff', 'detail': 'no edge reachable (udp: network unreachable x3)'})!.text, startsWith('No network.'));
    expect(view({'state': 'backoff', 'detail': 'mobile: connection lost: timeout (via udp, in 10 out 10 pkts)'})!.text, startsWith('The connection dropped.'));
    expect(view({'state': 'backoff', 'detail': 'mobile: edge read: no answer to ping'})!.text, startsWith('The connection dropped.'));
  });

  test('the private build held on Wi-Fi says so; a missing permission says so; nothing where the card already says it', () {
    const held = LinkState(enabled: true, up: false, hasConfig: true);
    expect(view({'state': 'off'}, link: held, full: true, wifi: true)!.text, startsWith('Off while on Wi-Fi.'));
    expect(view({'state': 'connecting', 'consent': false})!.text, contains('VPN permission'));
    expect(view({'state': 'connecting'})!.text, 'Connecting…');
    expect(view({'state': 'up'}, link: const LinkState(enabled: false, up: false, hasConfig: true)), isNull);
    expect(view({'state': 'up'}, engine: false), isNull);
    expect(view({'state': 'up'}, link: const LinkState(enabled: true, up: false, hasConfig: false)), isNull);
  });

  test('the status shown is what the engine last said', () async {
    final p = MockPlatformService()..linkStatusNow = const {'state': 'up', 'for_ms': 1};
    final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(p)]);
    addTearDown(c.dispose);
    final sub = c.listen(linkStatusProvider, (_, _) {});
    addTearDown(sub.close);
    await c.read(linkStatusProvider.notifier).read();
    expect(c.read(linkStatusProvider)['state'], 'up');
  });

  test('how long a state has held is said in minutes, then hours', () {
    expect(linkHeldFor(59000), 'just now');
    expect(linkHeldFor(61000), 'for 1 min');
    expect(linkHeldFor(3 * 3600000 + 60000), 'for 3 h 1 min');
  });
}
