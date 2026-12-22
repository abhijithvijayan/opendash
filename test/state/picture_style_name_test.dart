import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/pack/pack_theme.dart';
import 'package:opendash/themes/registry.dart' show classicTheme;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

/// A picture set whose palettes are named by their colour, as the companion
/// names them, with Fern wearing Harbour's: the style is still called by
/// the picture.
void main() {
  const id = 'pack:local/picture-set';
  late Directory files;
  late PackTheme skin;

  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    PrefsService.resetForTest();
    await PrefsService.init();
    files = Directory.systemTemp.createTempSync('picture-names');
    final json = jsonDecode(utf8.decode(File('test/theme_pack/fixtures/pictures.odtheme').readAsBytesSync())) as Map;
    const byColour = {
      'harbour-night': 'Grey night',
      'harbour-day': 'Grey day',
      'fern-night': 'Green night',
      'fern-day': 'Green day',
      'ember-night': 'Red night',
      'ember-day': 'Red day',
    };
    for (final p in json['palettes'] as List) {
      (p as Map)['name'] = byColour[p['id']];
    }
    for (final b in json['backgrounds'] as List) {
      if ((b as Map)['id'] == 'fern') b['palette'] = {'dark': 'harbour-night', 'light': 'harbour-day'};
    }
    final bytes = utf8.encode(jsonEncode(json));
    final assets = json['assets'] as Map;
    final store = PackStore(files);
    store.write(
      id,
      bytes,
      {for (final MapEntry(:key, :value) in assets.entries) key as String: base64.decode((value as Map)['data'] as String)},
      const {},
      name: 'Picture set',
      version: 1,
      origin: 'Yours',
      build: 1,
    );
    PackRegistry.clear();
    skin = PackRegistry.load(store, store.index().single)!;
    PackRegistry.add(skin);
    ThemeChoice.load().switchTo(id).save();
  });
  tearDown(() {
    PackRegistry.clear();
    files.deleteSync(recursive: true);
  });

  DashPalette pal(String paletteId) => skin.palette(paletteId)!.palette;

  test('a picture set names the style by its picture, with the side', () {
    expect(skin.pictureSet, isTrue);
    expect(styleName(skin, pal('harbour-night')), 'Harbour night');
    expect(styleName(skin, pal('harbour-day')), 'Harbour day');
    expect(styleName(skin, pal('ember-night')), 'Ember night');
  });

  test('pictures that share a palette: the chosen one names it', () {
    ThemeChoice.setGroundsFor(id, {'choice': 'fern'});
    expect(styleName(skin, pal('harbour-night')), 'Fern night');
    expect(styleName(skin, pal('harbour-day')), 'Fern day');
    ThemeChoice.setGroundsFor(id, {'choice': 'ember'});
    expect(styleName(skin, pal('harbour-night')), 'Harbour night', reason: 'not the chosen picture\'s palette');
  });

  test('a theme that is not a picture set keeps the palette\'s name', () {
    final p = classicTheme.palettes.first.palette;
    expect(styleName(classicTheme, p), p.name);
  });

  test('the "Style:" toast names the picture', () {
    ThemeChoice.setGroundsFor(id, {'choice': 'fern'});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(activeSkinProvider).id, id);
    c.read(themeProvider.notifier).setTheme(pal('harbour-night'));
    expect(c.read(toastProvider)?.message, 'Style: Fern night');
  });
}
