import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/theme/pack_colors.dart';
import 'package:opendash/theme_pack/palette_check.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/palette_contrast_test.dart' show knownGaps;

void main() {
  final all = [
    for (final t in themeRegistry)
      for (final p in t.palettes) (id: '${t.id}/${p.id}', colors: packColorsOf(p.palette)),
  ];

  test('Dark has no mode gap', () => expect(modeGaps(packColorsOf(DashTheme.dark)), isEmpty));

  test('the registry has exactly the known gaps', () {
    expect({for (final (:id, :colors) in all) for (final g in modeGaps(colors)) '$id $g'}, knownGaps);
  });

  test('every registry palette is readable and no accent reads as the fault red', () {
    for (final (:id, :colors) in all) {
      expect(readabilityGaps(colors), isEmpty, reason: id);
      expect(hueGaps(colors), isEmpty, reason: id);
    }
  });

  test('ash on ink is a caption gap', () {
    final c = packColorsOf(DashTheme.dark);
    final bad = packColorsOf(DashTheme.dark.copyWith(ash: DashTheme.dark.ink));
    expect(readabilityGaps(c), isEmpty);
    expect(readabilityGaps(bad), contains(contains('captions')));
  });

  test('an extra the colour of the fault red is a gap', () {
    final c = packColorsOf(DashTheme.dark);
    final withExtra = c.withExtras({'ring': c.critical});
    expect(extrasGaps(c), isEmpty);
    expect(extrasGaps(withExtra), [contains('ring')]);
  });

  test('roles by name', () {
    final c = packColorsOf(DashTheme.dark).withExtras({'ring': const Color(0xFF5B6CFF)});
    expect(c.role('ash'), DashTheme.dark.ash);
    expect(c.role('diy'), DashTheme.dark.diy);
    expect(c.role('ring'), const Color(0xFF5B6CFF));
    expect(c.role('nope'), isNull);
  });

  test('the DIY fallbacks are DashTheme\'s', () {
    expect(PackColors.diyNight, DashTheme.diyNight);
    expect(PackColors.diyDay, DashTheme.diyDay);
  });
}
