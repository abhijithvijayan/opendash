// Renders the Themes page with installed packs, night and day, as PNG files,
// to look at the theme cards. Skipped unless given a folder and packs:
//
//   flutter test test/tools/render_theme_cards_test.dart \
//     --dart-define=OUT=path/to/folder \
//     --dart-define=PACKS=a.odtheme,b.odtheme --dart-define=KEEP=<pack id>
//
// Each pack is installed as the scooter does it: pictures made and checked.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/picture_codec.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/pack_inbox.dart' show packStoreProvider;
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/picture_check.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';
import '../support/accepted_terms.dart';

const _out = String.fromEnvironment('OUT');
const _packs = String.fromEnvironment('PACKS');
const _keep = String.fromEnvironment('KEEP');

/// `<pack id>=<background id>` pairs: the picture the rider chose.
const _choices = String.fromEnvironment('CHOICES');

void main() {
  if (_out.isEmpty || _packs.isEmpty) {
    test('render theme cards', () {}, skip: 'give --dart-define=OUT=<folder> --dart-define=PACKS=<files>');
    return;
  }
  setUpAll(loadDashFonts);
  late Directory files;

  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    PrefsService.resetForTest();
    await PrefsService.init();
    files = Directory.systemTemp.createTempSync('cards');
  });
  tearDown(() {
    PackRegistry.clear();
    files.deleteSync(recursive: true);
  });

  for (final appearance in [Appearance.dark, Appearance.light]) {
    testWidgets('themes page, ${appearance.name}', (tester) async {
      final store = PackStore(files);
      PackRegistry.clear();
      await tester.runAsync(() async {
        for (final path in _packs.split(',')) {
          final bytes = File(path).readAsBytesSync();
          final pack = parsePack(bytes).pack!;
          const codec = EnginePictureCodec();
          final pictures = <String, PackPicture>{}, pngs = <String, Uint8List>{};
          for (final MapEntry(:key, :value) in pack.assets.entries) {
            final room = pictureRoom(pack, key);
            final coded = (await codec.recode(value.data, size: room.size, fit: room.fit))!;
            pictures[key] = coded.rgba;
            pngs[key] = coded.png;
          }
          final checked = checkPackFully(pack, pictures: pictures);
          final id = 'pack:local/${pack.id}';
          store.write(id, bytes, pngs, checked.scrims, name: pack.name, version: pack.version, origin: 'Yours', build: 1);
        }
      });
      for (final e in store.index()) {
        PackRegistry.add(PackRegistry.load(store, e)!);
      }
      for (final pair in _choices.split(',').where((s) => s.contains('='))) {
        final [pack, choice] = pair.split('=');
        ThemeChoice.setGroundsFor('pack:local/$pack', {'choice': choice});
      }
      if (_keep.isNotEmpty) ThemeChoice.load().switchTo('pack:local/$_keep').save();

      tester.view.physicalSize = const Size(1280, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(overrides: [packStoreProvider.overrideWithValue(store)], child: const OpenDashApp()));
      await tester.pump();
      final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
      await tester.pump(const Duration(seconds: 3));
      c.read(vehicleProvider.notifier).setLocked(false);
      c.read(dayNightStylesProvider.notifier).setAppearance(appearance, source: 'test');
      await tester.pump(const Duration(seconds: 6));
      c.read(settingsScreenOpenProvider.notifier).open();
      await tester.pump();
      c.read(settingsSectionProvider.notifier).set(SettingsSection.display);
      await tester.pump(const Duration(milliseconds: 300));
      c.read(themeLibraryOpenProvider.notifier).open();
      await tester.pump(const Duration(milliseconds: 600));
      Future<void> shot(String where) async {
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(find.byKey(const ValueKey('theme-library-body')), findsOneWidget);
        final view = tester.binding.renderViews.first;
        final png = await tester.runAsync(() async {
          final layer = view.debugLayer! as OffsetLayer;
          final img = await layer.toImage(const Rect.fromLTWH(0, 0, 1280, 768));
          final data = await img.toByteData(format: ui.ImageByteFormat.png);
          img.dispose();
          return data!.buffer.asUint8List();
        });
        Directory(_out).createSync(recursive: true);
        File('$_out/themes-${_keep.isEmpty ? 'classic' : _keep}-${appearance.name}-$where.png').writeAsBytesSync(png!);
      }

      await shot('top');
      Scrollable.ensureVisible(tester.element(find.byKey(const ValueKey('theme-group-installed'))), alignment: 0.1);
      await shot('installed');
      expect(tester.takeException(), isNull);
    });
  }
}
