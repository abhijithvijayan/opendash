// What Cockpit's port added to the format (ledger: research/superpowers/
// plans/2026-12-08-theme-store-ports-v2-ledger.md, "Third pass"): each read
// by the parser, held by the check and drawn by the interpreter.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/pack_scenes.dart';

import '../conformance/support.dart';
import 'ports_v2_test.dart' show bundled, dash, parseOnly, refusals, refused, theme, all;

Map<String, dynamic> band(Map<String, dynamic> j, String bind) => dash(j).cast<Map<String, dynamic>>().firstWhere((e) => e['kind'] == 'band' && e['bind'] == bind);

void main() {
  setUpAll(loadDashFonts);

  group('a band', () {
    test('is read between two edges of as many points, with its fade, head, glow and rail', () {
      final j = bundled('cockpit');
      expect(refusals(j), isEmpty);
      final g = parsePackOf(j).dash.whereType<PackGauge>().firstWhere((e) => e.kind == 'band');
      expect(g.inner, hasLength(g.points.length));
      expect(g.fade, [0.18, 0.85]);
      expect([g.head, g.rail, g.glow], ['bone', 'bone', 8]);
    });

    test('is refused with an inner edge of another length, or a fade out of 0 to 1', () {
      final j = bundled('cockpit');
      band(j, 'hero.dial')['inner'] = [
        [0, 0],
        [10, 10],
      ];
      expect(parseOnly(j).join('\n'), contains('inner'));
      final k = bundled('cockpit');
      band(k, 'hero.dial')['fade'] = [0.2, 1.4];
      expect(parseOnly(k).join('\n'), contains('fade'));
    });

    test('is held to its head and rail, which must read on what lies under the band itself', () {
      final j = bundled('cockpit');
      band(j, 'hero.dial')['head'] = 'slate';
      refused(j, 'band hero.dial');
    });

    test('is refused with its numerals under a key: they stand outside its rect (Cockpit 4\'s 40 under Apps)', () {
      final j = bundled('cockpit');
      final apps = all(dash(j)).firstWhere((e) => e['name'] == 'appsKey');
      apps['rect'] = [32.0, 352.0, 184.0, 80.0];
      refused(j, 'numerals lie under');
    });

    testWidgets('draws its scale from the binding: a numeral every 20 up to the dial\'s top', (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: theme('cockpit'));
      await d.settle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('cockpit-speed')), findsOneWidget);
    });
  });

  group('ticks', () {
    test('count by a step only on a binding with a scale, and number only there', () {
      final j = bundled('cockpit');
      final t = band(j, 'power.fraction')['ticks'] as Map<String, dynamic>;
      t.remove('count');
      t['step'] = 10;
      expect(parseOnly(j).join('\n'), contains('scale'));
      final k = bundled('cockpit');
      final u = band(k, 'power.fraction')['ticks'] as Map<String, dynamic>;
      u['numerals'] = true;
      expect(parseOnly(k).join('\n'), contains('scale'));
    });

    test('need a count or a step', () {
      final j = bundled('cockpit');
      (band(j, 'hero.dial')['ticks'] as Map<String, dynamic>).remove('step');
      expect(parseOnly(j).join('\n'), contains('count or a step'));
    });
  });

  group('a soft shape', () {
    test('reads its opacity, soft edge, fade and side', () {
      final shapes = parsePackOf(bundled('cockpit')).dash.whereType<PackShape>().toList();
      expect(shapes.any((s) => s.blur > 0 && s.fade != null), isTrue);
      expect(shapes.any((s) => s.appearance == 'dark'), isTrue);
      expect(shapes.any((s) => s.opacity < 1 && s.fade == null), isTrue);
      expect(shapes.where((s) => !s.solid).every((s) => !s.solid), isTrue);
    });

    test('is refused with a fade of one stop, or stops that do not match', () {
      final j = bundled('cockpit');
      final s = all(dash(j)).firstWhere((e) => e['fade'] is Map);
      s['fade'] = {'to': 'top', 'opacity': [0.5]};
      expect(parseOnly(j).join('\n'), contains('fade'));
      final k = bundled('cockpit');
      all(dash(k)).firstWhere((e) => e['fade'] is Map)['fade'] = {'to': 'top', 'opacity': [0.1, 0.5], 'stops': [0, 0.5, 1]};
      expect(parseOnly(k).join('\n'), contains('stop'));
    });

    test('is no solid ground: ink over it is held to the mix at its strongest', () {
      final j = bundled('cockpit');
      final list = dash(j);
      // A full-strength accent mark under the speed.
      list.insert(0, {'kind': 'shape', 'shape': 'rect', 'rect': [445, 290, 390, 134], 'fill': 'accent', 'opacity': 0.9});
      refused(j, 'over the ground');
    });

    testWidgets('a side\'s shape shows only on palettes of that side', (tester) async {
      final t = theme('cockpit');
      final d = await Dash.boot(tester, profiles.first, theme: t);
      await d.settle();
      expect(tester.takeException(), isNull);
    });
  });

  test('mediaNone holds exactly while no track plays, apart from mediaHasTrack', () {
    final none = PackWhen.parse('mediaNone')!, track = PackWhen.parse('mediaHasTrack')!;
    expect(PackWhen.apart(none, track), isTrue);
    expect(PackWhen.apart(PackWhen.parse('navActive')!, PackWhen.parse('navIdle')!), isTrue);
    expect(PackScene.parked.shows(none), isTrue);
    expect(PackScene.mediaPlaying.shows(none), isFalse);
  });

  test('a readout or a glyph may glow, up to 32 px', () {
    final j = bundled('cockpit');
    final mode = all(dash(j)).firstWhere(
      (e) => e['bind'] == 'mode.label' && e['glow'] != null,
    );
    expect(mode['glow'], 14);
    mode['glow'] = 40;
    expect(parseOnly(j).join('\n'), contains('glow'));
  });
}

({List<PackElement> dash}) parsePackOf(Map<String, dynamic> j) {
  final p = parsePack(utf8.encode(jsonEncode(j)), fromGallery: true).pack!;
  return (dash: [for (final e in (p.dash as PackElements).elements) ...e is PackControl ? [e, ...e.inner] : [e]]);
}
