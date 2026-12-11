import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/support.dart';
import 'gallery_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadDashFonts);

  test(
    'gallery source packs parse and pass their full checks under stable ids',
    () {
      for (final id in PackCore.galleryThemeIds) {
        final parsed = parsePack(GalleryFixtures.bytes(id), fromGallery: true);
        expect(parsed.refusals, isEmpty, reason: id);
        expect(parsed.pack!.id, id);
        expect(
          parsed.pack!.assets,
          isEmpty,
          reason: 'migration assets are data-only',
        );
        expect(checkPackFully(parsed.pack!).refusals, isEmpty, reason: id);
        final theme = PackRegistry.fromPack(
          id,
          parsed.pack!,
          const {},
          const {},
          origin: 'Gallery',
        )!;
        expect(theme.id, id);
        expect(theme.palettes, isNotEmpty);
      }
    },
  );

  test(
    'reserved gallery ids require gallery trust, and Classic is never a pack',
    () {
      for (final id in PackCore.galleryThemeIds) {
        expect(parsePack(GalleryFixtures.bytes(id)).pack, isNull, reason: id);
        expect(
          parsePack(GalleryFixtures.bytes(id), fromGallery: true).pack?.id,
          id,
          reason: id,
        );
      }
      final classic = GalleryFixtures.json('apex')..['id'] = 'classic';
      expect(
        parsePack(
          Uint8List.fromList(utf8.encode(jsonEncode(classic))),
          fromGallery: true,
        ).pack,
        isNull,
      );
      expect(PackStore.installedId('apex'), isFalse);
      expect(PackStore.installedId('apex', gallery: true), isTrue);
      expect(PackStore.installedId('classic', gallery: true), isFalse);
    },
  );

  test(
    'the offline migration assets are byte-for-byte current gallery packs',
    () async {
      final manifest = jsonDecode(
        await rootBundle.loadString('assets/theme-migrations/manifest.json'),
      ) as Map;
      final themes = manifest['themes'] as Map;
      expect(themes.keys.toSet(), PackCore.galleryIds);
      for (final id in PackCore.galleryThemeIds) {
        final loaded = await rootBundle.load(
          'assets/theme-migrations/$id.odtheme',
        );
        final asset = Uint8List.sublistView(loaded);
        expect(sha256Hex(asset), (themes[id] as Map)['sha256'], reason: id);
        expect(
          asset,
          GalleryFixtures.bytes(id),
          reason: '$id must match the source repository',
        );
      }
    },
  );

  test(
    'Classic and Wild Mood are registered before any gallery packs',
    () {
      final files = Directory.systemTemp.createTempSync('classic-only');
      addTearDown(() {
        files.deleteSync(recursive: true);
        GalleryFixtures.loadIntoRegistry();
      });

      PackRegistry.atBoot(store: PackStore(files));

      expect(themeRegistry.map((theme) => theme.id), unorderedEquals(['classic', 'wild-mood']));
    },
  );
}
