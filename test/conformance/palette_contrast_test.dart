import 'package:flutter/painting.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/themes/registry.dart';

import 'package:opendash/theme/pack_colors.dart';
import 'package:opendash/theme_pack/color_maths.dart';
import 'package:opendash/theme_pack/palette_check.dart';

export 'package:opendash/theme_pack/color_maths.dart' show contrast;

// A palette that fails a contrast floor is unreadable in sunlight somewhere:
// until 2026-11-28 the Light theme drew its turn-signal amber at 2.9 and the
// charging arc at 2.2. The floors and the maths are lib/theme_pack's, so a
// built-in theme and a theme pack are held to one implementation.

/// Every palette of every registered theme.
final palettes = [
  for (final theme in themeRegistry)
    for (final p in theme.palettes) (id: '${theme.id}/${p.id}', palette: p.palette),
];

/// Palettes that were on riders' screens before this test, below a floor.
/// Changing them changes what riders see, which is the owner's call
/// (research/progress/theme-engine.md, open questions). A new palette may not
/// add to this list, and a fixed one has to leave it.
const knownGaps = {
  'classic/ember deuteranopia SPORT~critical',
  'classic/carbon-gt tritanopia HYPER~critical',
  'classic/light deuteranopia NORMAL~HYPER',
};

void main() {
  // Light by day, the rider's dark theme at night (CLAUDE.md): a theme with
  // no light palette stays dark at noon in sunlight.
  test('every theme has a day palette and a night palette', () {
    for (final theme in themeRegistry) {
      expect(theme.defaultDay?.palette.isLight, isTrue, reason: theme.id);
      expect(theme.defaultNight.palette.isLight, isFalse, reason: theme.id);
      expect({for (final p in theme.palettes) p.palette.name}.length, theme.palettes.length,
          reason: '${theme.id}: palettes are stored by name, so each needs its own');
    }
  });

  test('mode accents are told apart, and from the fault red, also with colour-vision deficiencies', () {
    final gaps = {for (final (:id, :palette) in palettes) for (final g in modeGaps(packColorsOf(palette))) '$id $g'};
    expect(gaps, knownGaps);
  });

  test('warning and fault colours are never a mode accent', () {
    for (final (:id, :palette) in palettes) {
      for (final mode in DashTheme.accentModes) {
        final c = palette.accentNamed(mode);
        expect(c, isNot(palette.critical), reason: '$id $mode');
        if (mode != 'CHARGING' && mode != 'PARKED') expect(c, isNot(palette.warning), reason: '$id $mode');
      }
    }
  });

  for (final (:id, palette: t) in palettes) {
    test('$id is readable', () => expect(readabilityGaps(packColorsOf(t)), isEmpty));
  }

  // What's new tags its lines NEW, IMPROVED and FIXED as bone words in an
  // ash outline on the card (no colour per kind since the UX audit
  // 2026-12-06, C2), and the trial's timer wears the mode accent: the word
  // reads on the card as a caption does, the outline stands off it as a
  // control's edge does, and the accent stands off the card as a gauge does.
  test("what's new tags and the trial's timer read in every palette and mode", () {
    for (final (:id, palette: t) in palettes) {
      expect(contrast(t.bone, t.inkLift), greaterThanOrEqualTo(4.5), reason: '$id: a tag word on the card');
      expect(contrast(t.ash, t.inkLift), greaterThanOrEqualTo(3), reason: '$id: a tag outline on the card');
      for (final mode in [...DriveMode.values.map((m) => m.name), 'custom']) {
        final accent = mode == 'custom' ? t.diy : t.accentFor(DriveMode.values.byName(mode));
        expect(contrast(accent, t.inkLift), greaterThanOrEqualTo(3), reason: '$id $mode: the accent on a card');
      }
    }
  });

  // DIY shares the dial with everything else the dash colours: the charge
  // arc, the parked grey, the reverse amber and the fault red, as a rider
  // with each colour vision sees them.
  test('the DIY accent is told apart from every other colour the dash wears', () {
    final gaps = <String>{};
    for (final (:id, palette: t) in palettes) {
      final others = {'CHARGING': t.charging, 'PARKED': t.parked, 'warning': t.warning, 'critical': t.critical};
      for (final v in ColorVision.values) {
        for (final e in others.entries) {
          final floor = (e.key == 'warning' || e.key == 'critical') ? apartFromCritical[v] : modesApart[v];
          if (floor != null && v.deltaE(t.diy, e.value) < floor) gaps.add('$id ${v.name} DIY~${e.key}');
        }
      }
    }
    expect(gaps, isEmpty);
  });

  test('a palette sets its own DIY accent, and one that does not gets one for its ground', () {
    for (final (:id, palette: t) in palettes) {
      expect(t.diyColor, isNotNull, reason: '$id: a shipped palette tunes its DIY accent');
    }
    const bare = DashTheme(
      name: 'Bare',
      ink: Color(0xFF000000),
      inkLift: Color(0xFF111111),
      bone: Color(0xFFFFFFFF),
      ash: Color(0xFF999999),
      slate: Color(0xFF333333),
      eco: Color(0xFF39D353),
      normal: Color(0xFF5AA9FF),
      sport: Color(0xFFFF6600),
      hyper: Color(0xFFFF2EC4),
      charging: Color(0xFF33C3F5),
      parked: Color(0xFF8A8A8A),
      critical: Color(0xFFFF3B30),
      warning: Color(0xFFFFC53D),
    );
    final day = bare.copyWith(ink: const Color(0xFFF2F2F2), inkLift: const Color(0xFFFFFFFF), bone: const Color(0xFF0D0D0D));
    expect(bare.diy, DashTheme.diyNight);
    expect(day.diy, DashTheme.diyDay);
    expect(contrast(day.diy, day.ink), greaterThanOrEqualTo(4.5));
    expect(contrast(bare.diy, bare.ink), greaterThanOrEqualTo(4.5));
    expect(bare.withAccent('DIY', const Color(0xFF123456)).diy, const Color(0xFF123456));
    expect(bare.accentNamed('DIY'), bare.diy);
  });

  test('no mode accent can be taken for the fault red', () {
    for (final (:id, :palette) in palettes) {
      expect(hueGaps(packColorsOf(palette)), isEmpty, reason: id);
    }
  });
}
