import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/screens/ota/link_card.dart';
import 'package:opendash/state/link_state.dart';

void main() {
  const on = LinkState(enabled: true, up: true, hasConfig: true);

  test('a link that is on with no engine app says so', () {
    final line = LinkCard.line(on, engine: false);
    expect(line, contains('OpenDash Link'));
    expect(line, contains('not on this scooter'));
    // It is a part of OpenDash, offered by OpenDash: never sent to Apps for it.
    expect(line, isNot(contains('Apps')));
  });

  test('the engine being there, or not yet known, changes nothing', () {
    expect(LinkCard.line(on, engine: true), LinkCard.line(on));
    expect(LinkCard.line(on), isNot(contains('not on this scooter')));
  });

  test('off is off whether or not the engine app is there', () {
    const off = LinkState(enabled: false, up: false, hasConfig: true);
    expect(LinkCard.line(off, engine: false), LinkCard.line(off, engine: true));
  });

  // Owner, 2026-12-22: which OpenDash Link was installed could only be
  // read in Android's app list.
  test('the installed OpenDash Link is named by its own version; nothing when it is not there', () async {
    final p = MockPlatformService()
      ..linkEngine = true
      ..linkName = '0.1.8+full';
    final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(p)]);
    addTearDown(c.dispose);
    expect(await c.read(linkEngineNameProvider.future), '0.1.8+full');
    p.linkEngine = false;
    c.invalidate(linkEngineNameProvider);
    expect(await c.read(linkEngineNameProvider.future), '');
  });
}
