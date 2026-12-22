import 'dart:io' show ZLibEncoder;
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme_pack/pack_format.dart';

/// A picture as OpenDash re-made it: its pixels for the check, and the PNG
/// that is stored and drawn. The author's bytes are never kept.
class CodedPicture {
  const CodedPicture(this.rgba, this.png);
  final PackPicture rgba;
  final Uint8List png;
}

abstract class PictureCodec {
  const PictureCodec();

  /// [bytes] decoded and drawn to [size] by [fit]: `cover` (centred, cut to
  /// fit), `fill` (stretched) or `contain` (whole, the picture made in its
  /// own shape inside [size]); null when refused. A picture that says it is
  /// larger than [limit] is refused before any of it is decoded: a pack's
  /// picture is at most the panel, a rider's own photo at most [photoLimit].
  Future<CodedPicture?> recode(
    Uint8List bytes, {
    Size size = const Size(1280, 768),
    String fit = 'cover',
    Size limit = const Size(1280, 768),
  });

  /// A phone's photo, cut down here to the panel.
  static const photoLimit = Size(4096, 4096);
}

/// Swapped in tests that cannot run the engine's decoder.
final pictureCodecProvider = Provider<PictureCodec>(
  (_) => const EnginePictureCodec(),
);

class EnginePictureCodec extends PictureCodec {
  const EnginePictureCodec();

  /// The most a decode may be asked to make on a side, whatever the fit: a
  /// sliver of a picture scaled to cover would otherwise ask for millions.
  static const maxDecodedSide = 4096;

  static bool _known(Uint8List b) =>
      (b.length > 8 &&
          b[0] == 0x89 &&
          b[1] == 0x50 &&
          b[2] == 0x4E &&
          b[3] == 0x47) ||
      (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) ||
      (b.length > 12 &&
          String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' &&
          String.fromCharCodes(b.sublist(8, 12)) == 'WEBP');

  static (int, int)? _dimensions(Uint8List b) {
    if (b.length >= 24 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47) {
      final data = ByteData.sublistView(b);
      return (data.getUint32(16, Endian.big), data.getUint32(20, Endian.big));
    }

    if (b.length >= 4 && b[0] == 0xFF && b[1] == 0xD8) {
      const frames = {
        0xC0,
        0xC1,
        0xC2,
        0xC3,
        0xC5,
        0xC6,
        0xC7,
        0xC9,
        0xCA,
        0xCB,
        0xCD,
        0xCE,
        0xCF,
      };
      final data = ByteData.sublistView(b);
      var i = 2;
      while (i + 3 < b.length) {
        if (b[i] != 0xFF) {
          i++;
          continue;
        }
        while (i < b.length && b[i] == 0xFF) {
          i++;
        }
        if (i >= b.length) break;
        final marker = b[i++];
        if (marker == 0xD9 || marker == 0xDA) break;
        if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) continue;
        if (i + 2 > b.length) break;
        final length = data.getUint16(i, Endian.big);
        if (length < 2 || i + length > b.length) break;
        if (frames.contains(marker) && length >= 7) {
          return (
            data.getUint16(i + 5, Endian.big),
            data.getUint16(i + 3, Endian.big),
          );
        }
        i += length;
      }
      return null;
    }

    if (b.length >= 25 &&
        String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' &&
        String.fromCharCodes(b.sublist(8, 12)) == 'WEBP') {
      final kind = String.fromCharCodes(b.sublist(12, 16));
      if (kind == 'VP8X' && b.length >= 30) {
        return (1 + _u24le(b, 24), 1 + _u24le(b, 27));
      }
      if (kind == 'VP8 ' &&
          b.length >= 30 &&
          b[23] == 0x9D &&
          b[24] == 0x01 &&
          b[25] == 0x2A) {
        final data = ByteData.sublistView(b);
        return (
          data.getUint16(26, Endian.little) & 0x3FFF,
          data.getUint16(28, Endian.little) & 0x3FFF,
        );
      }
      if (kind == 'VP8L' && b.length >= 25 && b[20] == 0x2F) {
        final width = 1 + b[21] + ((b[22] & 0x3F) << 8);
        final height =
            1 + ((b[22] & 0xC0) >> 6) + (b[23] << 2) + ((b[24] & 0x0F) << 10);
        return (width, height);
      }
    }
    return null;
  }

  static int _u24le(Uint8List b, int at) =>
      b[at] | (b[at + 1] << 8) | (b[at + 2] << 16);

  @override
  Future<CodedPicture?> recode(
    Uint8List bytes, {
    Size size = const Size(1280, 768),
    String fit = 'cover',
    Size limit = const Size(1280, 768),
  }) async {
    if (!_known(bytes)) return null;
    final dimensions = _dimensions(bytes);
    if (dimensions == null) return null;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? source, out;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final (w, h) = dimensions;
      if (w < 1 || h < 1 || w > limit.width || h > limit.height) return null;
      if (fit == 'contain') {
        final s = math.min(size.width / w, size.height / h);
        size = Size(
          math.max(1, (w * s).round()).toDouble(),
          math.max(1, (h * s).round()).toDouble(),
        );
      }
      final scale = math.max(size.width / w, size.height / h);
      final tw = fit == 'fill'
          ? size.width.round()
          : math.max(1, (w * scale).ceil());
      final th = fit == 'fill'
          ? size.height.round()
          : math.max(1, (h * scale).ceil());
      if (tw > maxDecodedSide || th > maxDecodedSide) return null;
      codec = await descriptor.instantiateCodec(
        targetWidth: tw,
        targetHeight: th,
      );
      source = (await codec.getNextFrame()).image;
      final from = fit == 'fill'
          ? Rect.fromLTWH(
              0,
              0,
              source.width.toDouble(),
              source.height.toDouble(),
            )
          : Rect.fromCenter(
              center: Offset(source.width / 2, source.height / 2),
              width: size.width,
              height: size.height,
            );
      final rec = ui.PictureRecorder();
      Canvas(rec).drawImageRect(
        source,
        from,
        Offset.zero & size,
        Paint()..filterQuality = FilterQuality.medium,
      );
      out = await rec.endRecording().toImage(
        size.width.round(),
        size.height.round(),
      );
      final rgba = await out.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (rgba == null) return null;
      final picture = PackPicture(
        out.width,
        out.height,
        rgba.buffer.asUint8List(),
      );
      return CodedPicture(picture, await _pngOffThread(picture));
    } catch (_) {
      return null;
    } finally {
      source?.dispose();
      out?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }
}

/// [encodePng] on another thread. A function of its own, so the isolate
/// takes the picture and nothing of the caller's scope.
Future<Uint8List> _pngOffThread(PackPicture p) => Isolate.run(() => encodePng(p));

/// [p] as a PNG, made here rather than by the engine: the engine makes its
/// PNGs one at a time on one thread, which was most of a photo pack's
/// install on the scooter, and these are made on as many threads as there
/// are pictures in hand. Each row is stored as its difference from the
/// pixel to its left (PNG's Sub filter), then deflated: as small as the
/// engine's for a photograph, in less time. The pixels are kept exactly.
Uint8List encodePng(PackPicture p) {
  final w = p.width, h = p.height, src = p.rgba;
  final row = w * 4;
  final raw = Uint8List((row + 1) * h);
  for (var y = 0; y < h; y++) {
    final o = y * (row + 1) + 1, s = y * row;
    raw[o - 1] = 1;
    for (var i = 0; i < 4 && i < row; i++) {
      raw[o + i] = src[s + i];
    }
    for (var i = 4; i < row; i++) {
      raw[o + i] = (src[s + i] - src[s + i - 4]) & 0xFF;
    }
  }
  final idat = ZLibEncoder(level: 3).convert(raw);
  final ihdr = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  final out = BytesBuilder(copy: false)
    ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..add(_chunk('IHDR', ihdr.buffer.asUint8List()))
    ..add(_chunk('IDAT', idat))
    ..add(_chunk('IEND', const []));
  return out.takeBytes();
}

Uint8List _chunk(String type, List<int> data) {
  final c = Uint8List(12 + data.length);
  final v = ByteData.sublistView(c);
  v.setUint32(0, data.length);
  c.setRange(4, 8, type.codeUnits);
  c.setRange(8, 8 + data.length, data);
  var crc = 0xFFFFFFFF;
  for (var i = 4; i < 8 + data.length; i++) {
    crc = _crcTable[(crc ^ c[i]) & 0xFF] ^ (crc >> 8);
  }
  v.setUint32(8 + data.length, crc ^ 0xFFFFFFFF);
  return c;
}

final _crcTable = () {
  final t = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    t[n] = c;
  }
  return t;
}();
