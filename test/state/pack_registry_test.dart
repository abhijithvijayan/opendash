import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/usage_ping.dart';
import 'package:opendash/theme_pack/core_data.dart' show groundKey, scrimKey;
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/pack/pack_theme.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _png = base64.encode([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0]);

/// The minimal fixture with a picture under the night palette and a
/// gradient under the lock.
Uint8List packBytes() {
  final j = jsonDecode(File('test/theme_pack/fixtures/minimal.odtheme').readAsStringSync()) as Map<String, dynamic>;
  j['assets'] = {'sky': {'type': 'image/png', 'data': _png}};
  j['background'] = {'image': 'sky'};
  j['lock'] = {'background': {'gradient': {'colors': ['ink', 'slate']}}};
  return Uint8List.fromList(utf8.encode(jsonEncode(j)));
}

Pack pack() => parsePack(packBytes()).pack!;

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetForTest();
    await PrefsService.init();
    PackRegistry.clear();
  });

  test('a recolour over Classic draws Classic, in the pack\'s palettes, over its picture with the scrims found', () {
    final t = PackRegistry.fromPack('pack:local/dusk', pack(), {'sky': '/files/sky.png'}, {'classic.speed': 0.25})!;
    expect(t.id, 'pack:local/dusk');
    expect(t.name, 'Dusk');
    expect(t.palettes.map((p) => p.id), ['night']);
    expect(t.protectedRegions.map((r) => r.id), classicTheme.protectedRegions.map((r) => r.id));
    expect(t.host.quickControls, classicTheme.host.quickControls);
    final g = t.background(t.defaultNight.palette) as ImageBackground;
    expect(g.path, '/files/sky.png');
    final speed = classicTheme.protectedRegions.firstWhere((r) => r.id == 'speed').rect;
    expect(g.scrims.single.rect, speed);
    expect(g.scrims.single.opacity, 0.25);
    expect(t.lockBackground(t.defaultNight.palette), isA<GradientBackground>());
    expect(t.ownPicture, isFalse);
  });

  test('each ground draws the glass it needs itself, not the most any ground of the pack needs', () {
    final p = pack();
    final own = scrimKey('classic.speed', groundKey(p.backgrounds.single.id, 'night'));
    final t = PackRegistry.fromPack('pack:local/dusk', p, {'sky': '/files/sky.png'}, {'classic.speed': 0.8, own: 0.3})!;
    final g = t.background(t.defaultNight.palette) as ImageBackground;
    expect(g.scrims.single.opacity, 0.3);
  });

  test('a pack made for one side says so; its credits name everyone whose work it carries', () {
    final j = jsonDecode(utf8.decode(packBytes())) as Map<String, dynamic>;
    (j['credits'] as Map)['note'] = 'Drawn on a train.';
    (j['credits'] as Map)['thirdParty'] = [
      {'what': 'Leaf icons', 'author': 'A. Maker', 'license': 'CC-BY-3.0', 'url': 'https://example.org/leaves'},
    ];
    final t = PackRegistry.fromPack('pack:local/dusk', parsePack(utf8.encode(jsonEncode(j))).pack!, {'sky': '/files/sky.png'}, const {})!;
    expect(t.onlySide, 'dark');
    expect(classicTheme.onlySide, isNull);
    expect(t.credits!.note, 'Drawn on a train.\n\nLeaf icons, by A. Maker. Licence: CC-BY-3.0. https://example.org/leaves');
  });

  test('a picture the store does not have is no theme', () {
    expect(PackRegistry.fromPack('pack:local/dusk', pack(), const {}, const {}), isNull);
  });

  test('found by id while installed, Classic once dropped', () {
    final t = PackRegistry.fromPack('pack:local/dusk', pack(), {'sky': '/files/sky.png'}, const {})!;
    PackRegistry.add(t);
    expect(themeById('pack:local/dusk'), same(t));
    expect(allThemes, contains(t));
    expect(themeFolder(t), 'pack');
    PackRegistry.drop('pack:local/dusk');
    expect(themeById('pack:local/dusk').id, 'classic');
  });

  test('a stored choice of a pack reads back while it is installed', () {
    PackRegistry.add(PackRegistry.fromPack('pack:local/dusk', pack(), {'sky': '/files/sky.png'}, const {})!);
    ThemeChoice.load().switchTo('pack:local/dusk').save();
    expect(ThemeChoice.load().theme, 'pack:local/dusk');
    expect(ThemeChoice.load().palette, 'night');
  });

  group('at a start', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('boot'));
    tearDown(() => root.deleteSync(recursive: true));

    PackStore stored() {
      final store = PackStore(root);
      expect(
          store.write('pack:local/dusk', packBytes(), {'sky': Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1])}, const {},
              name: 'Dusk', version: 1, origin: 'Yours', build: 1),
          isNull);
      return store;
    }

    test('an installed pack joins the themes', () {
      PackRegistry.atBoot(store: stored());
      expect(themeById('pack:local/dusk').id, 'pack:local/dusk');
    });

    test('a pack whose files are gone is left out, and nothing is thrown', () {
      final store = stored();
      store.folderOf(store.index().single).deleteSync(recursive: true);
      PackRegistry.atBoot(store: store);
      expect(installedThemes, isEmpty);
    });

    test('a themes folder that cannot be listed stops nothing', () {
      final store = stored();
      Directory('${root.path}/packs').deleteSync(recursive: true);
      File('${root.path}/packs').writeAsStringSync('not a folder');
      PackRegistry.atBoot(store: store);
      expect(installedThemes, isEmpty);
    });
  });

  test('the usage ping names a pack only as a pack', () {
    expect(pingTheme('pack:local/dusk'), 'pack');
    expect(pingTheme('apex'), 'apex');
  });

  group('at boot', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('boot'));
    tearDown(() => root.deleteSync(recursive: true));

    test('installed packs join the themes', () {
      final store = PackStore(root);
      store.write('pack:local/dusk', packBytes(), {'sky': Uint8List.fromList([1, 2, 3])}, const {}, name: 'Dusk', version: 1, origin: 'Yours', build: 1);
      PackRegistry.atBoot(store: store);
      expect(themeById('pack:local/dusk'), isA<PackTheme>());
    });

    test('a pack whose files are gone, or set aside, does not', () {
      final store = PackStore(root);
      store.write('pack:local/dusk', packBytes(), {'sky': Uint8List.fromList([1, 2, 3])}, const {}, name: 'Dusk', version: 1, origin: 'Yours', build: 1);
      Directory('${root.path}/packs').deleteSync(recursive: true);
      expect(() => PackRegistry.atBoot(store: store), returnsNormally);
      expect(themeById('pack:local/dusk').id, 'classic');
      store.write('pack:local/eve', packBytes(), {'sky': Uint8List.fromList([1])}, const {}, name: 'Eve', version: 1, origin: 'Yours', build: 1);
      store.setAside('pack:local/eve', true);
      PackRegistry.atBoot(store: store);
      expect(themeById('pack:local/eve').id, 'classic');
    });
  });

  group('a picture set', () {
    /// The full fixture with three dark palettes, each worn by its own picture.
    Pack set() {
      final j = jsonDecode(File('test/theme_pack/fixtures/full.odtheme').readAsStringSync()) as Map<String, dynamic>;
      final night = (j['palettes'] as List).first as Map<String, dynamic>;
      j['appearance'] = 'dark';
      j['palettes'] = [night, {...night, 'id': 'moss'}, {...night, 'id': 'sand'}];
      j['assets'] = {...j['assets'] as Map, for (final a in ['a', 'b', 'c']) a: {'type': 'image/png', 'data': _png}};
      j['backgrounds'] = [
        {'id': 'one', 'name': 'One', 'image': 'a', 'palette': 'moss'},
        {'id': 'two', 'name': 'Two', 'image': 'b', 'palette': 'sand'},
        {'id': 'three', 'name': 'Three', 'image': 'c', 'palette': 'moss'},
      ];
      final r = parsePack(utf8.encode(jsonEncode(j)));
      expect(r.refusals, isEmpty, reason: r.refusals.join('\n'));
      return r.pack!;
    }

    PackTheme theme() => PackRegistry.fromPack(
          'pack:local/full',
          set(),
          {for (final a in ['a', 'b', 'c', 'badge']) a: '/files/$a.png'},
          const {},
        )!;

    test('holds each picture only under its own palette', () {
      final t = theme();
      expect(t.pictureSet, isTrue);
      expect(t.grounds['one']!.keys, ['moss']);
      expect(t.grounds['two']!.keys, ['sand']);
      expect(t.backgroundPalettes['two'], (dark: 'sand', light: null));
    });

    test('starts on the first picture with its palette', () {
      final t = theme();
      expect(t.defaultNight.id, 'moss');
      expect(t.defaultDay, isNull);
      expect((t.groundIn(t.defaultNight.palette, null) as ImageBackground).path, '/files/a.png');
    });

    test('never draws a picture under a palette it was not judged with', () {
      final t = theme();
      final moss = t.palette('moss')!.palette, sand = t.palette('sand')!.palette, night = t.palette('night')!.palette;
      expect(t.backgroundUnder(moss, 'three'), 'three');
      expect(t.backgroundUnder(moss, 'two'), 'one', reason: 'two is worn with sand');
      expect(t.backgroundUnder(sand, 'one'), 'two');
      expect(t.backgroundUnder(night, 'one'), isNull);
      expect(t.groundIn(night, 'one'), isA<SolidBackground>());
    });
  });
}
