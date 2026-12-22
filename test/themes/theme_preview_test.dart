import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/themes/registry.dart';

/// Theme cards must have actual painted content: on a transparent canvas the
/// old Motion previews were empty and Classic's core-owned parts were blank.
void main() {
  for (final theme in themeRegistry) {
    test('${theme.id} draws a visible preview in every palette', () async {
      for (final p in theme.palettes) {
        final painter = theme.preview(p.palette);
        expect(painter, isNotNull, reason: '${theme.id}/${p.id}');
        final recorder = PictureRecorder();
        painter!.paint(Canvas(recorder), const Size(300, 180));
        final picture = recorder.endRecording();
        final image = await picture.toImage(300, 180);
        final bytes = (await image.toByteData(
          format: ImageByteFormat.rawRgba,
        ))!;
        var paintedPixels = 0;
        for (var alpha = 3; alpha < bytes.lengthInBytes; alpha += 4) {
          if (bytes.getUint8(alpha) != 0) paintedPixels++;
        }
        image.dispose();
        picture.dispose();
        expect(
          paintedPixels,
          greaterThan(20),
          reason: '${theme.id}/${p.id} painted no usable thumbnail',
        );
      }
    });
  }
}
