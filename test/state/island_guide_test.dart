import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/island_guide.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';

void main() {
  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  // GuideMarks.kt: 24 px Archivo at weight 600, two lines, in a card as
  // wide as the island's row at its narrowest (IslandRow.MIN 460) less its
  // 24 + 16 padding.
  test('every step fits the helper card in two lines', () async {
    await loadDashFonts();
    for (final (s, text) in [
      for (final s in GuideStep.values)
        for (final row in [false, true])
          for (final bottom in [false, true]) (s, s.textFor(row: row, bottom: bottom)),
    ]) {
      final p = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(fontFamily: 'Archivo', fontSize: 24, fontVariations: [FontVariation('wght', 600), FontVariation('wdth', 100)]),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 460 - 24 - 16);
      expect(p.computeLineMetrics().length, lessThanOrEqualTo(2), reason: "${s.name}: $text");
    }
  });

  test('over the row the first step names its Apps key', () {
    expect(GuideStep.tap.navText, contains('Apps'));
    expect(GuideStep.tap.navText, isNot(contains('More')));
  });

  test('the last step points a broken handlebar switch to the backup controls', () {
    expect(GuideStep.values.last.text, contains('Handlebar switch broken'));
    expect(GuideStep.values.last.text, contains('My scooter'), reason: 'where Backup controls is: the page, as the full path does not fit the card');
  });

  test('five steps, in order', () => expect(GuideStep.values.map((s) => s.name), ['tap', 'pullDown', 'pullUp', 'hold', 'nav']));

  test('each step waits for its gesture or Next, and is kept', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final g = c.read(islandGuideProvider.notifier);
    expect(c.read(islandGuideProvider), GuideStep.tap);
    g.heard('pull_down');
    expect(c.read(islandGuideProvider), GuideStep.tap, reason: 'not its gesture');
    g.heard('tap');
    expect(c.read(islandGuideProvider), GuideStep.pullDown);
    g.next();
    expect(c.read(islandGuideProvider), GuideStep.pullUp);
    expect(PrefsService.getInt(PrefsKeys.islandGuide, 0), 2);
    final again = ProviderContainer();
    addTearDown(again.dispose);
    expect(again.read(islandGuideProvider), GuideStep.pullUp);
  });

  test('Skip ends it for good; Replay starts it again', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(islandGuideProvider.notifier).skip();
    expect(c.read(islandGuideProvider), isNull);
    expect(PrefsService.getInt(PrefsKeys.islandGuide, 0), 5);
    c.read(islandGuideProvider.notifier).replay();
    expect(c.read(islandGuideProvider), GuideStep.tap);
    expect(AnalyticsLogger.instance.recent('island', 'guide').last['data'], {'step': 'tap', 'how': 'replay'});
  });

  test('at the bottom the pull steps say the mirrored direction', () {
    expect(GuideStep.pullDown.textFor(row: false, bottom: true), contains('up'));
    expect(GuideStep.pullDown.textFor(row: true, bottom: true), contains('up'));
    expect(GuideStep.pullUp.textFor(row: false, bottom: true), contains('down'));
    expect(GuideStep.pullUp.textFor(row: true, bottom: true), contains('down'));
    expect(GuideStep.tap.textFor(row: true, bottom: true), GuideStep.tap.navText);
  });
}
