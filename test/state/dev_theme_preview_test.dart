import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/picture_codec.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/dev_theme_preview.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/pack/pack_theme.dart';

import '../conformance/support.dart' show loadDashFonts;

class _PictureCodec extends PictureCodec {
  const _PictureCodec();

  @override
  Future<CodedPicture?> recode(
    Uint8List bytes, {
    Size size = const Size(1280, 768),
    String fit = 'cover',
    Size limit = const Size(1280, 768),
  }) async => CodedPicture(
    PackPicture(
      8,
      8,
      Uint8List.fromList([
        for (var i = 0; i < 64; i++) ...[40, 44, 52, 255],
      ]),
    ),
    Uint8List.fromList([1, 2, 3]),
  );
}

void main() {
  setUpAll(loadDashFonts);

  test('loads and selects an author preview with its own layout', () async {
    final container = ProviderContainer(
      overrides: [
        pictureCodecProvider.overrideWithValue(const _PictureCodec()),
      ],
    );
    addTearDown(container.dispose);

    final bytes = File('test/theme_pack/fixtures/full.odtheme')
        .readAsBytesSync();
    await container
        .read(devThemePreviewProvider.notifier)
        .load('full.odtheme', bytes);

    final preview = container.read(devThemePreviewProvider);
    expect(preview.error, isNull);
    expect(preview.fileName, 'full.odtheme');
    expect(preview.theme, isA<PackTheme>());
    expect(preview.theme!.layout, isNotNull);
    expect(preview.theme!.base, isNull);
    expect(container.read(chosenSkinProvider), same(preview.theme));
  });

  test(
    'the Photo First wallpaper example passes the same author-preview check',
    () async {
      final container = ProviderContainer(
        overrides: [
          pictureCodecProvider.overrideWithValue(const _PictureCodec()),
        ],
      );
      addTearDown(container.dispose);

      final bytes = File('dev/theme_examples/photo-first.odtheme')
          .readAsBytesSync();
      await container
          .read(devThemePreviewProvider.notifier)
          .load('photo-first.odtheme', bytes);

      final preview = container.read(devThemePreviewProvider);
      expect(preview.error, isNull, reason: preview.error);
      expect(preview.theme!.layout, isNotNull);
      expect(preview.theme!.base, isNull);
      expect(preview.theme!.pictureBytes['picture'], isNotEmpty);
    },
  );
}
