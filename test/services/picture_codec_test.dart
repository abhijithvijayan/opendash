import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/picture_codec.dart';

Future<Uint8List> png(int w, int h, Color c) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = c);
  final img = await rec.endRecording().toImage(w, h);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

/// A PNG header that claims [w] x [h] and has no pixels.
Uint8List claimed(int w, int h) {
  final b = BytesBuilder()
    ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52])
    ..add([w >> 24, w >> 16 & 255, w >> 8 & 255, w & 255, h >> 24, h >> 16 & 255, h >> 8 & 255, h & 255, 8, 6, 0, 0, 0, 0, 0, 0, 0]);
  return b.toBytes();
}

void main() {
  const codec = EnginePictureCodec();

  testWidgets('a small picture becomes the panel\'s 1280x768, its colour kept', (tester) async {
    await tester.runAsync(() async {
      final out = await codec.recode(await png(64, 40, const Color(0xFF336699)));
      expect(out, isNotNull);
      expect((out!.rgba.width, out.rgba.height), (1280, 768));
      expect(out.rgba.rgba.sublist(0, 4), [0x33, 0x66, 0x99, 255]);
      expect(out.png.sublist(1, 4), 'PNG'.codeUnits);
    });
  });

  testWidgets('a picture of another shape is cropped to cover, not squeezed', (tester) async {
    await tester.runAsync(() async {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.drawRect(const Rect.fromLTWH(0, 0, 100, 100), Paint()..color = const Color(0xFFFF0000));
      c.drawRect(const Rect.fromLTWH(0, 0, 100, 10), Paint()..color = const Color(0xFF00FF00));
      final img = await rec.endRecording().toImage(100, 100);
      final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final out = (await codec.recode(bytes))!;
      // A square covering 5:3 loses its top and bottom fifth: the green band is gone.
      expect(out.rgba.rgba.sublist(0, 4), [255, 0, 0, 255]);
    });
  });

  testWidgets('a picture for an element is made to its rect: stretched to fill, or kept whole inside it', (tester) async {
    await tester.runAsync(() async {
      final wide = await png(64, 32, const Color(0xFF336699));
      final fill = (await codec.recode(wide, size: const Size(100, 100), fit: 'fill'))!;
      expect((fill.rgba.width, fill.rgba.height), (100, 100));
      final contain = (await codec.recode(wide, size: const Size(100, 100), fit: 'contain'))!;
      expect((contain.rgba.width, contain.rgba.height), (100, 50));
      expect(contain.rgba.rgba.sublist(0, 4), [0x33, 0x66, 0x99, 255]);
      final cover = (await codec.recode(wide, size: const Size(100, 100)))!;
      expect((cover.rgba.width, cover.rgba.height), (100, 100));
    });
  });

  testWidgets('a header claiming 9000 px is refused before anything is decoded', (tester) async {
    await tester.runAsync(() async {
      expect(await codec.recode(claimed(9000, 9000)), isNull);
    });
  });

  testWidgets('a pack\'s picture larger than the panel is refused; a rider\'s photo may be larger', (tester) async {
    await tester.runAsync(() async {
      final wide = await png(1300, 800, const Color(0xFF336699));
      expect(await codec.recode(wide), isNull);
      expect(await codec.recode(await png(1300, 10, const Color(0xFF336699))), isNull);
      expect(await codec.recode(await png(10, 800, const Color(0xFF336699))), isNull);
      expect(await codec.recode(wide, limit: PictureCodec.photoLimit), isNotNull);
      expect(await codec.recode(await png(4100, 4, const Color(0xFF336699)), limit: PictureCodec.photoLimit), isNull);
    });
  });

  testWidgets('a sliver that would be decoded to a million pixels tall to cover the panel is refused', (tester) async {
    await tester.runAsync(() async {
      expect(await codec.recode(await png(1, 700, const Color(0xFF336699))), isNull);
    });
  });

  testWidgets('truncated bytes, a GIF and nothing at all are refused', (tester) async {
    await tester.runAsync(() async {
      final good = await png(8, 8, const Color(0xFF000000));
      expect(await codec.recode(good.sublist(0, good.length ~/ 2)), isNull);
      expect(await codec.recode(Uint8List.fromList('GIF89a'.codeUnits + List.filled(32, 0))), isNull);
      expect(await codec.recode(Uint8List(0)), isNull);
    });
  });
}
