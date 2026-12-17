import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/screens/ota/link_card.dart';
import 'package:opendash/state/link_state.dart';

void main() {
  const on = LinkState(enabled: true, up: true, hasConfig: true);

  test('a link that is on with no engine app says so, and where to get it', () {
    final line = LinkCard.line(on, engine: false);
    expect(line, contains('OpenDash Link app is not on this scooter'));
    expect(line, contains('Apps'));
  });

  test('the engine being there, or not yet known, changes nothing', () {
    expect(LinkCard.line(on, engine: true), LinkCard.line(on));
    expect(LinkCard.line(on), isNot(contains('not on this scooter')));
  });

  test('off is off whether or not the engine app is there', () {
    const off = LinkState(enabled: false, up: false, hasConfig: true);
    expect(LinkCard.line(off, engine: false), LinkCard.line(off, engine: true));
  });
}
