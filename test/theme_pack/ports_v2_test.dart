// What the second pass of the ports added to the format (ledger:
// research/superpowers/plans/2026-12-08-theme-store-ports-v2-ledger.md):
// each read by the parser, held by the check and drawn by the interpreter.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/pack/pack_theme.dart';

import '../conformance/support.dart';
import 'gallery_fixtures.dart';

Map<String, dynamic> bundled(String id) => GalleryFixtures.json(id);
List<dynamic> dash(Map<String, dynamic> j) => (j['dash'] as Map)['elements'] as List;
Map<String, dynamic> bound(List<dynamic> list, String bind) => list.cast<Map<String, dynamic>>().firstWhere((e) => e['bind'] == bind);
Map<String, dynamic> named(List<dynamic> list, String name) => list.cast<Map<String, dynamic>>().firstWhere((e) => e['name'] == name);
/// Every element under [node], groups, controls and pages opened.
Iterable<Map<String, dynamic>> all(Object? node) sync* {
  if (node is List) {
    for (final x in node) {
      yield* all(x);
    }
  } else if (node is Map<String, dynamic>) {
    if (node['kind'] != null) yield node;
    for (final k in const ['children', 'child', 'figure', 'reset']) {
      yield* all(node[k]);
    }
  }
}

/// The odometer's group while the aside is off.
Map<String, dynamic> odo(Map<String, dynamic> j) => all(dash(j)).firstWhere((e) => e['kind'] == 'group' && e['when'] is List && (e['when'] as List).contains('batteryAsideOff'));

List<dynamic> page(Map<String, dynamic> j, int i) => ((dash(j).cast<Map<String, dynamic>>().firstWhere((e) => e['kind'] == 'pages'))['children'] as List)[i] as List;

List<PackRefusal> parseOnly(Map<String, dynamic> j) => parsePack(utf8.encode(jsonEncode(j)), fromGallery: true).refusals;

/// Every refusal of [j] read as a bundled pack: the parser's, else the check's.
List<PackRefusal> refusals(Map<String, dynamic> j, {bool isBundled = true}) {
  final p = parsePack(utf8.encode(jsonEncode(j)), fromGallery: isBundled);
  return p.pack == null ? p.refusals : checkPack(p.pack!);
}

void refused(Map<String, dynamic> j, String what) {
  final r = refusals(j).join('\n');
  expect(r, contains(what));
}

PackTheme theme(String id) => GalleryFixtures.theme(id);

void main() {
  setUpAll(loadDashFonts);

  group('a suffix', () {
    test('is read as one part or up to three, each a binding or a short text', () {
      final j = bundled('apex');
      final lock = parsePack(utf8.encode(jsonEncode(j)), fromGallery: true).pack!.lock!.elements.whereType<PackReadout>().firstWhere((e) => e.bind == 'lock.value');
      expect([for (final s in lock.suffix) s.bind ?? s.text], ['%', 'lock.range', 'lock.unitWord']);
      expect(lock.suffix.every((s) => s.keep), isTrue);
      final soc = bound(page(j, 0), 'battery.value');
      soc['suffix'] = [soc['suffix'], soc['suffix'], soc['suffix'], soc['suffix']];
      refused(j, 'up to three');
    });

    test('never carries a digit, free text, or a binding and a text at once', () {
      for (final bad in [
        {'text': 'X2', 'size': 20, 'color': 'ash'},
        {'bind': 'nav.instruction', 'size': 20, 'color': 'ash'},
        {'bind': 'range.unit', 'text': 'KM', 'size': 20, 'color': 'ash'},
        {'text': 'TOO LONG', 'size': 20, 'color': 'ash'},
      ]) {
        final j = bundled('apex');
        bound(page(j, 0), 'battery.value')['suffix'] = bad;
        expect(parseOnly(j), isNotEmpty, reason: '$bad');
      }
    });

    test('is measured with its value, and held to the text floor', () {
      // Apex is let off the fit (it shrinks, as the theme did): hold it here.
      debugWaivers = {'apex': bundledWaivers['apex']!.difference({PackWaiver.shrinksToFit})};
      addTearDown(() => debugWaivers = null);
      final j = bundled('apex');
      final soc = bound(page(j, 0), 'battery.value');
      soc['rect'] = [28, 16, 130, 96];
      expect(refusals(j).where((r) => r.rule == PackRule.textFit && r.where.contains('battery.value')).single.message, contains('99.9 %'));
      debugWaivers = null;
      final k = bundled('apex');
      (bound(page(k, 0), 'battery.value')['suffix'] as Map)['size'] = 12;
      refused(k, 'text is at least 20');
    });

    testWidgets('flows after the value, and is left out after an unknown one unless kept', (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: theme('apex'));
      d.vehicle.setVehicleState(VehicleState.ready);
      await d.settle();
      final value = tester.getRect(find.text('82').first), sign = tester.getRect(find.text('%').first);
      expect(sign.left, moreOrLessEquals(value.right, epsilon: 0.5), reason: 'no gap between the figure and its sign');
      expect(sign.height, lessThan(value.height));
      expect(sign.bottom, lessThan(value.bottom), reason: 'on the figure\'s baseline, not its box');
    });
  });

  group('conditions', () {
    test('a list must all hold, up to three, each one the format knows', () {
      final j = bundled('apex');
      expect(odo(j)['when'], ['navIdle', 'batteryAsideOff']);
      odo(j)['when'] = ['navIdle', 'batteryAsideOff', 'parked', 'riding'];
      refused(j, 'up to three');
      final k = bundled('apex');
      odo(k)['when'] = ['navIdle', 'sometimes'];
      refused(k, '"sometimes" is not one of');
    });

    test('two that wait for different ones of a set never show together', () {
      expect(PackWhen.apart(PackWhen.parse('tempsAll')!, PackWhen.parse('tempsOne')!), isTrue);
      expect(PackWhen.apart(PackWhen.parse('tempsAll')!, PackWhen.parse('batteryAside')!), isFalse);
      expect(PackWhen.apart(PackWhen.parse('chargeFull')!, PackWhen.parse('chargeIdle')!), isTrue);
      // Apex's odometer stands in two places, by the aside: put both in one and they collide.
      final j = bundled('apex');
      for (final e in dash(j).cast<Map<String, dynamic>>()) {
        if (e['when'] case final List w when w.contains('batteryAsideOff')) e['when'] = ['navIdle', 'batteryAside'];
      }
      refused(j, 'Lies over');
    });

    test('the battery aside needs pages with a page named battery that shows it', () {
      final j = bundled('apex');
      (dash(j).cast<Map<String, dynamic>>().firstWhere((e) => e['kind'] == 'pages'))['names'] = ['charge', 'performance', 'today'];
      refused(j, 'The battery aside shows while the pages are off the one named "battery"');
    });

    testWidgets('the aside shows only while the panel is off its battery page', (tester) async {
      final t = theme('apex');
      final d = await Dash.boot(tester, profiles.first, theme: t);
      d.vehicle.setVehicleState(VehicleState.ready);
      await d.settle();
      expect(find.text('BATTERY'), findsNothing);
      d.container.read(clusterPageRequestProvider.notifier).show(t.tour!.panel!.id, 1);
      await d.settle();
      await d.settle();
      expect(find.text('BATTERY'), findsOneWidget);
      expect(find.text('82%'), findsOneWidget);
    });

    testWidgets('the unit shows under a speed, and not beside P', (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: theme('apex'));
      await d.settle();
      expect(find.text('P'), findsOneWidget);
      expect(find.text('KM/H'), findsNothing);
      d.vehicle.setVehicleState(VehicleState.ready);
      await d.settle();
      expect(find.text('KM/H'), findsOneWidget);
      expect(find.text('READY'), findsOneWidget);
    });
  });

  group('glyphs, lists, dashes', () {
    test('a glyph or a list is one of core\'s, by name, on a face that has it', () {
      final j = bundled('apex');
      named((j['lock'] as Map)['elements'] as List, 'bolt')['name'] = 'skull';
      refused(j, '"skull" is not a glyph');
      final k = bundled('apex');
      named(page(k, 2), 'todayModes')['name'] = 'chargeHistory';
      refused(k, 'is not shown on the dash face');
      final m = bundled('apex');
      named(page(m, 2), 'todayModes')['rect'] = [28, 188, 200, 40];
      refused(m, 'Core draws todayModes in at least');
    });

    testWidgets('the lock\'s charge mark shows only while the charger\'s line does', (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: theme('apex'));
      d.vehicle.setLocked(true);
      await d.settle();
      final mark = find.byKey(const ValueKey('pack-lock.elements[7]'));
      expect(find.descendant(of: mark, matching: find.byType(RichText)), findsNothing);
      d.vehicle.setCharging(true);
      await d.settle();
      expect(find.descendant(of: mark, matching: find.byType(RichText)), findsOneWidget);
      expect(find.text('LOCKED'), findsOneWidget);
    });

    test('pages name themselves, and say dot or dash', () {
      final p = parsePack(utf8.encode(jsonEncode(bundled('apex'))), fromGallery: true).pack!;
      final pages = (p.dash as PackElements).elements.whereType<PackPages>().single;
      expect([pages.names, pages.trip, pages.dotShape], [['battery', 'performance', 'today'], 2, 'dash']);
      final t = theme('apex');
      expect([t.tour!.panel!.id, t.tour!.panel!.names, t.tour!.panel!.trip, t.tour!.shortcutKey], ['apex-panel', ['battery', 'performance', 'today'], 2, true]);
      final j = bundled('apex');
      (dash(j).cast<Map<String, dynamic>>().firstWhere((e) => e['kind'] == 'pages'))['names'] = ['battery'];
      refused(j, 'One name for each page');
    });
  });

  group('colours core decides', () {
    test('a redline is the end of a power gauge only, and regen is power\'s', () {
      final j = bundled('apex');
      final band = bound(dash(j), 'power.fraction');
      ((band['zones'] as List)[1] as Map)['from'] = 0.5;
      refused(j, 'The redline is the last fifth of a power gauge');
      final k = bundled('apex');
      bound(page(k, 0), 'battery.level')['regenFill'] = 'charging';
      refused(k, 'Only power');
      final m = bundled('apex');
      bound(dash(m), 'power.fraction')['fill'] = 'critical';
      refused(m, 'The warning and fault colours are core\'s');
    });

    test('a state word is drawn in the colour of its state', () {
      const base = HeroView(kind: HeroKind.speed, text: '40', unit: 'KM/H', stale: false);
      Reading caption(StateWord? w, String? t) => heroReading(HeroView(kind: base.kind, text: base.text, unit: base.unit, stale: false, word: w, wordText: t), 'caption');
      expect(caption(null, null), const Reading('KM/H', dim: true));
      expect(caption(StateWord.cruise, 'CRUISE 60'), const Reading('CRUISE 60', role: 'eco'));
      expect(caption(StateWord.ready, 'READY'), const Reading('READY', role: 'accent'));
      expect(caption(StateWord.reverse, 'REVERSE').level, Level.warning);
      expect(heroReading(const HeroView(kind: HeroKind.hold, text: 'H', unit: 'KM/H', stale: false, word: StateWord.hillHold, wordText: 'HILL HOLD'), 'stacked').text, 'HILL\nHOLD');
      expect(powerReading(const PowerView(kw: -2.5, fraction: -0.3, regen: true), 'word'), const Reading('REGEN', role: 'charging'));
      expect(powerReading(const PowerView(kw: -2.5, fraction: -0.3, regen: true), 'magnitude').text, '2.5');
      expect(powerReading(const PowerView(kw: 4, fraction: 0.5, regen: false, limited: true), 'shortWord').level, Level.warning);
    });

    test('ink on a slanted badge is held to the badge, which a poly now stands in for', () {
      expect(refusals(bundled('apex')), isEmpty);
      final j = bundled('apex');
      (named(dash(j), 'modeBadge')['child'] as List).removeAt(0);
      refused(j, 'ink on');
    });

    test('only what the format lets an element say is read', () {
      for (final (bind, key, value, why) in [
        ('ride.odo', 'lines', 2, 'Only free text'),
        ('ride.odo', 'colorParked', 'brand', 'Only the speed'),
      ]) {
        final j = bundled('apex');
        all(dash(j)).firstWhere((e) => e['bind'] == bind)[key] = value;
        refused(j, why);
      }
      final j = bundled('apex');
      ((j['host'] as Map)['lock'] as Map)['faceLeft'] = 8;
      refused(j, 'host.lock.faceLeft');
    });
  });

  testWidgets('a figure reads on two lines where its binding has two', (tester) async {
    final d = await Dash.boot(tester, profiles.first, theme: theme('apex'));
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.debugSetMotion(parkAssist: true);
    await d.settle();
    expect(find.text('SMART\nPARK'), findsOneWidget);
  });

  // A rider on Ribbon saw a bare R all the way back into the spot. Stock
  // keeps the speed, and no theme may say the way by colour alone.
  for (final id in const [
    'apex', 'blades', 'chrono', 'cockpit', 'ember', 'nocturne', 'paper', 'pulse', 'ribbon', 'segment', 'terrain', //
  ]) {
    testWidgets('$id going back shows the speed and REVERSE', (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: theme(id));
      d.vehicle.setVehicleState(VehicleState.ready);
      for (final smartPark in [false, true]) {
        d.vehicle.debugSetMotion(parkAssist: smartPark, reverse: true);
        for (final speed in [0, 3]) {
          d.vehicle.setSpeed(speed);
          await d.settle();
          final at = '${smartPark ? 'smart park' : 'reverse'}, $speed km/h';
          expect(find.text('$speed'), findsWidgets, reason: at);
          expect(find.text('R'), findsNothing, reason: at);
          expect(find.text('REVERSE'), findsWidgets, reason: at);
        }
      }
      expect(find.textContaining(RegExp(r'^SMART.PARK$')), findsWidgets, reason: 'the mode slot');
    });
  }

  // Smart park is none of the drive modes: no D beside SMART PARK.
  testWidgets('the gear letter steps aside in smart park', (tester) async {
    final d = await Dash.boot(tester, profiles.first, theme: theme('cockpit'));
    d.vehicle.setVehicleState(VehicleState.ready);
    await d.settle();
    expect(find.text('D'), findsOneWidget);
    d.vehicle.debugSetMotion(parkAssist: true);
    await d.settle();
    expect(find.text('D'), findsNothing);
    expect(find.text('SMART PARK'), findsWidgets);
  });
}
