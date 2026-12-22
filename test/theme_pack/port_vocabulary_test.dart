import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/pack_scenes.dart';
import 'package:opendash/themes/engine/theme_api.dart';

import '../conformance/support.dart';
import 'gallery_fixtures.dart';

// What phase 5 added to the format for the ports: each grows the vocabulary
// as data, never a rule.

final _full = File('test/theme_pack/fixtures/full.odtheme').readAsStringSync();
Map<String, dynamic> full() => jsonDecode(_full) as Map<String, dynamic>;
List<dynamic> dash(Map<String, dynamic> j) => (j['dash'] as Map)['elements'] as List;
Map<String, dynamic> bound(Map<String, dynamic> j, String bind) => dash(j).cast<Map<String, dynamic>>().firstWhere((e) => e['bind'] == bind);

({Pack? pack, List<PackRefusal> refusals}) parse(Map<String, dynamic> j) => parsePack(utf8.encode(jsonEncode(j)));
Pack parsed(Map<String, dynamic> j) {
  final p = parse(j);
  expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
  return p.pack!;
}

void refused(Map<String, dynamic> j, String where) {
  final r = parse(j).refusals;
  expect(r, isNotEmpty);
  expect(r.map((x) => x.where).join('\n'), contains(where));
}

void main() {
  setUpAll(loadDashFonts);

  group('gallery theme packs', () {
    test('only a trusted gallery pack takes a reserved theme id', () {
      final j = full()..['id'] = 'apex';
      expect(parse(j).refusals.single.where, 'id');
      expect(parsePack(utf8.encode(jsonEncode(j)), fromGallery: true).refusals, isEmpty);
    });

    test('an installed pack is always pack:<space>/<id>', () {
      expect(PackStore.installedId('apex'), isFalse);
      expect(PackStore.installedId('pack:apex'), isFalse);
      expect(PackStore.installedId('pack:local/dusk'), isTrue);
      expect(PackStore.installedId('pack:0123456789abcdef/dusk'), isTrue);
      expect(PackStore.installedId('pack:0123456789ABCDEF/dusk'), isFalse);
    });

    test('the gallery themes build under their stable ids', () {
      final bytes = GalleryFixtures.bytes('pulse');
      final parsed = parsePack(bytes, fromGallery: true);
      expect(parsed.refusals, isEmpty);
      expect(PackRegistry.fromPack('pulse', parsed.pack!, const {}, const {})!.id, 'pulse');
      expect(PackRegistry.fromPack('pack-pulse', parsed.pack!, const {}, const {})!.id, 'pack-pulse');
    });
  });

  group('family', () {
    test('a family is its id, name and line, and the theme carries it', () {
      final j = full()..['family'] = {'id': 'motion', 'name': 'Motion', 'blurb': 'One layout, each with its own moving art'};
      final p = parsed(j);
      expect(p.family!.name, 'Motion');
      final t = PackRegistry.fromPack('pack:local/dusk', p, {for (final k in p.assets.keys) k: '/x/$k.png'}, const {})!;
      expect(t.family!.id, 'motion');
      expect(t.family!.blurb, startsWith('One layout'));
    });

    test('a bare word is not a family', () => refused(full()..['family'] = 'motion', 'family'));
  });

  group('host choices as data', () {
    Map<String, dynamic> styled() => full()
      ..['host'] = {
        ...(full()['host'] as Map),
        'lock': {
          'keyShape': 'square',
          'slantedSlots': true,
          'fontFamily': 'Barlow Condensed',
          'accent': 'brand',
          'buttonRadius': 4,
          'filledButtons': true,
          'upperCase': true,
          'emergencyHeight': 64,
        },
        'settings': {'fontFamily': 'Chakra Petch', 'upperCase': true, 'accent': 'brand', 'header': 'brand', 'radius': 10, 'slanted': true, 'filled': true},
        'chrome': {'fontFamily': 'Barlow Condensed', 'upperCase': true},
        'volume': {'at': [676, 172], 'fontFamily': 'Barlow Condensed', 'accent': 'brand', 'onCharging': true},
        'badge': {'top': 138, 'onCharging': true},
        'noticeAt': [40, 228],
      };

    test('each is read into core\'s HostChoices, and they validate', () {
      final host = PackRegistry.hostOf(parsed(styled()).host)!;
      expect(host.lock.keyShape, KeyShape.square);
      expect(host.lock.slantedSlots, isTrue);
      expect(host.lock.fontFamily, 'Barlow Condensed');
      expect(host.lock.accent, PaletteRole.brand);
      expect(host.lock.buttonRadius, 4);
      expect(host.lock.filledButtons, isTrue);
      expect(host.lock.upperCase, isTrue);
      expect(host.lock.emergencyHeight, 64);
      expect(host.settings.fontFamily, 'Chakra Petch');
      expect(host.settings.header, PaletteRole.brand);
      expect(host.settings.radius, 10);
      expect(host.settings.slanted && host.settings.filled && host.settings.upperCase, isTrue);
      expect(host.chrome.fontFamily, 'Barlow Condensed');
      expect(host.chrome.upperCase, isTrue);
      expect(host.volume.style, VolumeStyle.meter);
      expect(host.volume.at, const Offset(676, 172));
      expect(host.volume.onCharging, isTrue);
      expect(host.badge!.top, 138);
      expect(host.badge!.onCharging, isTrue);
      expect(host.noticeAt, const Offset(40, 228));
      expect(host.validate(), isEmpty);
    });

    test('only values core already allows are read', () {
      refused(styled()..['host']['lock']['emergencyHeight'] = 120, 'host.lock.emergencyHeight');
      refused(styled()..['host']['lock']['accent'] = 'critical', 'host.lock.accent');
      refused(styled()..['host']['settings']['header'] = 'warning', 'host.settings.header');
      refused(styled()..['host']['volume']['at'] = [1200, 172], 'host.volume.at');
      refused(styled()..['host']['volume']['at'] = [676, 40], 'host.volume.at');
      refused(styled()..['host']['badge']['top'] = 20, 'host.badge.top');
      refused(styled()..['host']['lock']['keypadCentreX'] = 900, 'host.lock.keypadCentreX');
    });

    test('the meter is the size core draws', () => expect(PackCore.volumeMeter, VolumeLook.meterSize));
  });

  group('letter spacing', () {
    test('is measured by the check', () {
      final j = full();
      bound(j, 'hero.unit')['spacing'] = 4.5;
      final spacings = <double>[];
      checkPack(parsed(j), measure: (t, {required family, required size, required weight, required tabular, spacing = 0, height}) {
        spacings.add(spacing);
        return const Size(1, 1);
      });
      expect(spacings, contains(4.5));
    });

    test('a label that fits plain does not fit spread out', () {
      final j = full();
      final label = dash(j).cast<Map<String, dynamic>>().firstWhere((e) => e['kind'] == 'label');
      final pack = parsed(j);
      expect(checkPack(pack, pictures: const {}).where((r) => r.rule == PackRule.textFit), isEmpty);
      label['spacing'] = 20;
      expect(checkPack(parsed(j)).where((r) => r.rule == PackRule.textFit).map((r) => r.where).join(), contains('label'));
    });

    test('is bounded', () => refused(full()..['dash']['elements'][8]['spacing'] = 40, 'spacing'));
  });

  group('a figure\'s room', () {
    // A face whose 4 is its widest digit and whose 1 is its narrowest.
    Size face(String t, {required family, required size, required weight, required tabular, spacing = 0, height}) =>
        Size([for (final c in t.split('')) c == '4' ? 100.0 : c == '1' ? 20.0 : 60.0].fold(0.0, (a, b) => a + b), 10);

    test('is its digits as the widest the face has, and nothing else of it', () {
      String room(String t) => widestDigits(t, face, family: 'Archivo', size: 20, weight: 600, tabular: false);
      expect(room('199'), '444');
      expect(room('-9.5'), '-4.4');
      expect(room('88:88 PM'), '44:44 PM');
      expect(room('KM/H'), 'KM/H');
    });

    test('is what the check fits to the rect: a speed of 199 that fits where three of the widest digit do not is refused', () {
      final j = full();
      // 199 takes 140 on this face, its room 300.
      bound(j, 'hero.text')['rect'] = [480, 300, 200, 180];
      final measured = <String>[];
      final refusals = checkPack(parsed(j), measure: (t, {required family, required size, required weight, required tabular, spacing = 0, height}) {
        measured.add(t);
        return face(t, family: family, size: size, weight: weight, tabular: tabular);
      });
      expect(measured, contains('444'));
      expect(measured, isNot(contains('199')));
      expect(refusals.where((r) => r.rule == PackRule.textFit).map((r) => r.where).join(), contains('hero.text'));
    });
  });

  group('line height', () {
    test('is measured by the check: a figure set tight fits where a loose one does not', () {
      final j = full();
      bound(j, 'hero.text')
        ..['size'] = 168
        ..['rect'] = [440, 300, 400, 170];
      expect(checkPack(parsed(j)).where((r) => r.rule == PackRule.textFit).map((r) => r.where).join(), contains('hero.text'));
      bound(j, 'hero.text')['lineHeight'] = 1.0;
      expect(checkPack(parsed(j)).where((r) => r.rule == PackRule.textFit && r.where.contains('hero.text')), isEmpty);
    });

    test('is bounded', () => refused(full()..['dash']['elements'][7]['lineHeight'] = 0.5, 'lineHeight'));
  });

  test('a readout may be set in capitals', () {
    final j = full();
    bound(j, 'hero.unit')['upperCase'] = true;
    final r = (parsed(j).dash as PackElements).elements.whereType<PackReadout>().firstWhere((e) => e.bind == 'hero.unit');
    expect(r.upperCase, isTrue);
  });

  test('navIdle shows on the dash while no route runs, never with one', () {
    final w = PackWhen.parse('navIdle')!;
    expect(PackScene.parked.shows(w), isTrue);
    expect(PackScene.riding.shows(w), isTrue);
    expect(PackScene.navActive.shows(w), isFalse);
    expect(PackScene.parkedNav.shows(w), isFalse);
    expect(PackScene.charging.shows(w), isFalse);
  });

  group('gauges', () {
    test('a zone colours the gauge by place: the last zone reached', () {
      final j = full();
      bound(j, 'power.fraction')['zones'] = [
        {'from': 0.6, 'fill': 'brand'},
        {'from': 0.85, 'fill': 'hyper'},
      ];
      final g = (parsed(j).dash as PackElements).elements.whereType<PackGauge>().firstWhere((g) => g.bind == 'power.fraction');
      expect(g.fillAt(0.1), g.fill);
      expect(g.fillAt(0.6), 'brand');
      expect(g.fillAt(0.9), 'hyper');
    });

    test('zones go along the gauge, never in a signal colour, never with a level', () {
      refused(full()..['dash']['elements'][12]['zones'] = [{'from': 0.6, 'fill': 'brand'}, {'from': 0.4, 'fill': 'hyper'}], 'zones[1].from');
      refused(full()..['dash']['elements'][12]['zones'] = [{'from': 0.6, 'fill': 'critical'}], 'zones[0].fill');
      refused(full()..['dash']['elements'][13]['zones'] = [{'from': 0.6, 'fill': 'brand'}], 'zones');
    });

    test('a zone\'s colour is held to the gauge floor like the fill', () {
      final j = full();
      bound(j, 'power.fraction')['zones'] = [{'from': 0.5, 'fill': 'slate'}];
      expect(checkPack(parsed(j)).where((r) => r.rule == PackRule.contrast).map((r) => r.where).join(), contains('power.fraction'));
    });

    test('segments take their gap and a slanted cut', () {
      final j = full();
      bound(j, 'battery.level')
        ..['gap'] = 6
        ..['lean'] = 0.29;
      final g = (parsed(j).dash as PackElements).elements.whereType<PackGauge>().firstWhere((g) => g.bind == 'battery.level');
      expect((g.gap, g.lean), (6, 0.29));
      refused(full()..['dash']['elements'][13]['lean'] = 0.6, 'lean');
    });

    test('a path gauge fills along its points, inside its rect', () {
      final j = full();
      dash(j).add({'kind': 'path', 'bind': 'power.fraction', 'rect': [400, 640, 400, 40], 'points': [[0, 40], [200, 0], [400, 40]], 'fill': 'accent', 'track': 'slate', 'thickness': 8});
      final g = (parsed(j).dash as PackElements).elements.whereType<PackGauge>().last;
      expect(g.kind, 'path');
      expect(g.points, hasLength(3));
      refused(full()..['dash']['elements'].add({'kind': 'path', 'bind': 'power.fraction', 'rect': [400, 640, 400, 40], 'points': [[0, 40], [500, 0]], 'fill': 'accent'}),
          'points[1]');
      refused(full()..['dash']['elements'].add({'kind': 'path', 'bind': 'power.fraction', 'rect': [400, 640, 400, 40], 'points': [[0, 40]], 'fill': 'accent'}),
          'points');
    });
  });

  group('the mode picker', () {
    test('opens over the face: only while the rider has it open from the badge, so it is held apart from nothing', () {
      final j = full();
      dash(j).add({'kind': 'control', 'name': 'modePicker', 'rect': [440, 184, 400, 432]});
      expect(checkPack(parsed(j)).where((r) => r.rule == PackRule.overlap), isEmpty);
    });

    test('still keeps its touch floor and clear of core\'s layers', () {
      final j = full();
      dash(j).add({'kind': 'control', 'name': 'modePicker', 'rect': [440, 40, 400, 300]});
      final rules = checkPack(parsed(j)).where((r) => r.where.contains('modePicker')).map((r) => r.rule).toSet();
      expect(rules, containsAll({PackRule.touchFloor, PackRule.underCore}));
    });
  });

  test('a path gauge is held apart by its line, not its rect', () {
    final j = full();
    // A line up the left of the clock's box: the clock is in its rect, off its line.
    dash(j).insert(1, {'kind': 'path', 'bind': 'power.fraction', 'rect': [80, 110, 240, 130], 'points': [[0, 0], [0, 100]], 'fill': 'accent', 'thickness': 8});
    final off = checkPack(parsed(j)).where((r) => r.rule == PackRule.overlap && r.toString().contains('path'));
    expect(off, isEmpty, reason: off.join('\n'));
    final k = full();
    dash(k).insert(1, {'kind': 'path', 'bind': 'power.fraction', 'rect': [900, 100, 300, 120], 'points': [[0, 60], [300, 60]], 'fill': 'accent', 'thickness': 8});
    expect(checkPack(parsed(k)).where((r) => r.rule == PackRule.overlap).map((r) => r.toString()).join(), contains('path power.fraction'));
  });

  group('control options', () {
    test('the media keys take a primary style, the mode picker a row shape', () {
      final j = full();
      dash(j).add({
        'kind': 'control',
        'name': 'mediaTransport',
        'rect': [400, 640, 256, 80],
        'style': {'fill': 'slate', 'foreground': 'bone', 'primary': {'fill': 'brand', 'foreground': 'ink', 'radius': 4}},
      });
      dash(j).add({'kind': 'control', 'name': 'modePicker', 'rect': [940, 232, 300, 432], 'style': {'rowShape': 'slanted'}});
      final controls = (parsed(j).dash as PackElements).elements.whereType<PackControl>().toList();
      expect((controls[controls.length - 2].style['primary']! as Map)['fill'], 'brand');
      expect(controls.last.style['rowShape'], 'slanted');
    });

    test('nowhere else', () {
      refused(full()..['dash']['elements'][16]['style'] = {'rowShape': 'slanted'}, 'rowShape');
      refused(full()..['dash']['elements'][16]['style'] = {'primary': {'fill': 'brand'}}, 'primary');
    });
  });
}
