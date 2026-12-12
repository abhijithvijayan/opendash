import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/bundled_themes.dart' show bundledPictureProvider;
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/themes/engine/pack_preview.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/pack/pack_theme.dart';
import 'package:opendash/widgets/theme_card_picture.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';
import '../theme_pack/gallery_fixtures.dart';

void main() {
  late Directory files;

  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    PrefsService.resetForTest();
    await PrefsService.init();
    files = Directory.systemTemp.createTempSync('cards');
    PackRegistry.clear();
  });
  tearDown(() {
    PackRegistry.clear();
    files.deleteSync(recursive: true);
  });

  /// [bytes] installed from a file, its pictures stored as sent.
  PackTheme install(List<int> bytes) {
    final json = jsonDecode(utf8.decode(bytes)) as Map;
    final store = PackStore(files);
    final id = 'pack:local/${json['id']}';
    store.write(
      id,
      Uint8List.fromList(bytes),
      {
        for (final MapEntry(:key, :value) in (json['assets'] as Map).entries)
          key as String: base64.decode((value as Map)['data'] as String),
      },
      const {},
      name: json['name'] as String,
      version: json['version'] as int,
      origin: 'Yours',
      build: 1,
    );
    final t = PackRegistry.load(store, store.index().single)!;
    PackRegistry.add(t);
    return t;
  }

  Future<ThemeCardPainter> card(
    WidgetTester tester,
    DashSkin theme,
    DashTheme palette,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 266,
              height: 160,
              child: ThemeCardPicture(theme, palette, width: 266),
            ),
          ),
        ),
      ),
    );
    // Decoding is real work, outside the test's clock.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    return tester
            .widgetList<CustomPaint>(
              find.descendant(
                of: find.byType(ThemeCardPicture),
                matching: find.byType(CustomPaint),
              ),
            )
            .map((p) => p.painter)
            .whereType<ThemeCardPainter>()
            .single;
  }

  testWidgets('a picture set from a file shows the picture the rider chose', (
    tester,
  ) async {
    final t = install(
      File('test/theme_pack/fixtures/pictures.odtheme').readAsBytesSync(),
    );
    ThemeChoice.setGroundsFor(t.id, {'choice': 'fern'});
    final night = t.defaultNight.palette;
    final painter = await card(tester, t, night);
    final ground = painter.ground as ImageBackground;
    expect(ground.path, endsWith('fernDark.png'));
    expect(painter.picture, isNotNull, reason: 'the picture is drawn');
    // Small: never the whole picture.
    expect(
      painter.picture!.width,
      lessThanOrEqualTo(ThemeCardPicture.decodeWidth(266)),
    );
    expect(
      (ThemeCardPicture.picturesOf(t, ground, 266)['ground']! as ResizeImage)
          .width,
      ThemeCardPicture.decodeWidth(266),
    );
    // Its sketch is glass over the picture, not Classic's opaque blocks.
    expect((painter.sketch as PackPreview).overPicture, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Wild Mood from a file shows its ground and its own pictures', (
    tester,
  ) async {
    final t = install(GalleryFixtures.bytes('wild-mood'));
    expect(t.cardPictures.keys, contains('ride'));
    final painter = await card(tester, t, t.defaultNight.palette);
    expect(painter.ground, isA<ImageBackground>());
    expect(painter.picture, isNotNull);
    final sketch = painter.sketch as PackPreview;
    expect(sketch.images.keys, contains('ride'));
    expect(
      sketch.images['ride']!.width,
      lessThan(ThemeCardPicture.decodeWidth(266)),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a gallery theme still shows the gallery\'s picture', (
    tester,
  ) async {
    final apex = GalleryFixtures.theme('apex');
    final png = base64.decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bundledPictureProvider.overrideWith((ref, id) => png)],
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: ThemeCardPicture(apex, apex.defaultNight.palette, width: 266),
        ),
      ),
    );
    final image = tester.widget<Image>(find.byType(Image));
    final provider = image.image as ResizeImage;
    expect((provider.imageProvider as MemoryImage).bytes, png);
    expect(find.byType(CustomPaint), findsNothing);
  });
}
