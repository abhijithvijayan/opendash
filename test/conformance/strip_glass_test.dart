import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/signal_colors.dart';
import 'package:opendash/theme_pack/color_maths.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/engine/wallpaper_glass.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/widgets/status_bar/status_bar.dart';

import 'support.dart';

/// Classic's strip over a picture of one colour, with no cluster: the
/// strip's own text is all there is to measure.
class _OverPicture extends DashSkin {
  const _OverPicture(this.picture);
  final Uint8List picture;
  @override
  String get id => classicTheme.id;
  @override
  String get name => classicTheme.name;
  @override
  List<PaletteSpec> get palettes => classicTheme.palettes;
  @override
  HostChoices get host => classicTheme.host;
  @override
  List<ProtectedRegion> get protectedRegions => classicTheme.protectedRegions;
  @override
  BackgroundSpec background(DashPalette p) => ImageBackground('', bytes: picture, ink: p.ink);
  @override
  Widget buildCluster(ClusterKit kit) => const SizedBox.expand();
  @override
  Widget? buildChargingFace(ClusterKit kit) => const SizedBox.expand();
}

Future<Uint8List> _solid(Color c) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 64, 40), Paint()..color = c);
  final image = await rec.endRecording().toImage(64, 40);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Uint8List _copyOf(Color c, {int w = 320, int h = 192}) {
  final out = Uint8List(w * h * 4);
  for (var i = 0; i < out.length; i += 4) {
    out[i] = (c.r * 255).round();
    out[i + 1] = (c.g * 255).round();
    out[i + 2] = (c.b * 255).round();
    out[i + 3] = 255;
  }
  return out;
}

const _white = Color(0xFFFFFFFF), _black = Color(0xFF0A0A0A);
const _top = Rect.fromLTWH(0, 0, 1280, StatusBar.height);

/// As `main.dart` asks for them: the strip's words, and its marks.
List<Color> _text(DashPalette p) => [p.bone];
List<Color> _marks(DashPalette p) => [
  p.ash,
  p.warning,
  p.critical,
  SignalColors.lowBeamFor(light: p.isLight),
  SignalColors.highBeamFor(light: p.isLight),
];

/// The strip as drawn: the commonest pixel is its glass; the strongest of
/// the rest (the 95th percentile, as `pixel_contrast_test.dart` measures a
/// region) is its text.
(Color, double) _strip(Uint8List frame) {
  final counts = <int, int>{};
  for (var y = 0; y < StatusBar.height; y++) {
    for (var x = 0; x < 1280; x++) {
      final o = (y * 1280 + x) * 4;
      final k = frame[o] << 16 | frame[o + 1] << 8 | frame[o + 2];
      counts[k] = (counts[k] ?? 0) + 1;
    }
  }
  final band = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  final lb = luminance8(band >> 16, band >> 8 & 0xFF, band & 0xFF);
  final c = <double>[];
  for (var y = 0; y < StatusBar.height; y++) {
    for (var x = 0; x < 1280; x++) {
      final o = (y * 1280 + x) * 4;
      if ((frame[o] << 16 | frame[o + 1] << 8 | frame[o + 2]) == band) continue;
      final l = luminance8(frame[o], frame[o + 1], frame[o + 2]);
      c.add((math.max(l, lb) + 0.05) / (math.min(l, lb) + 0.05));
    }
  }
  c.sort();
  return (Color(0xFF000000 | band), c.isEmpty ? 0 : c[(c.length * 0.95).floor()]);
}

void main() {
  setUpAll(loadDashFonts);

  group('the glass under the strip is as strong as its picture needs', () {
    for (final theme in themeRegistry) {
      for (final spec in theme.palettes) {
        test('${theme.id}/${spec.id}', () {
          final p = spec.palette;
          for (final photo in const [_white, _black, Color(0xFF808080), Color(0xFF3A6EA5)]) {
            final o = stripGlassOpacity(_copyOf(photo), 320, 192, _top, p.ink, _text(p), marks: _marks(p));
            final glass = Color.alphaBlend(p.ink.withValues(alpha: o), photo);
            for (final t in _text(p)) {
              expect(contrast(t, glass), greaterThanOrEqualTo(4.45), reason: 'text $t over $photo at $o');
            }
            for (final t in _marks(p)) {
              expect(contrast(t, glass), greaterThanOrEqualTo(2.95), reason: 'mark $t over $photo at $o');
            }
          }
        });
      }
    }

    test('a picture as dark as the night ink keeps the lightest glass', () {
      final p = classicTheme.defaultNight.palette;
      expect(stripGlassOpacity(_copyOf(_black), 320, 192, _top, p.ink, _text(p), marks: _marks(p)), 0.5);
    });

    test('only the band the strip lies on is judged', () {
      final p = classicTheme.defaultNight.palette;
      final copy = _copyOf(_black);
      // White below the strip's rows.
      for (var i = 320 * 20 * 4; i < copy.length; i++) {
        copy[i] = 255;
      }
      expect(stripGlassOpacity(copy, 320, 192, _top, p.ink, _text(p), marks: _marks(p)), 0.5);
      expect(stripGlassOpacity(copy, 320, 192, const Rect.fromLTWH(0, 696, 1280, 72), p.ink, _text(p), marks: _marks(p)), greaterThan(0.5));
    });
  });

  for (final light in [false, true]) {
    for (final (name, photo) in const [('white', _white), ('near-black', _black)]) {
      for (final charging in [false, true]) {
        final on = '${light ? 'day' : 'night'} over a $name picture${charging ? ' on the charger' : ''}';
        testWidgets('the strip is glass and its text keeps the floor, $on', (tester) async {
          tester.view.physicalSize = const Size(1280, 768);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final bytes = (await tester.runAsync(() => _solid(photo)))!;
          final palette = (light ? classicTheme.defaultDay! : classicTheme.defaultNight).palette;
          final key = GlobalKey();
          await tester.pumpWidget(RepaintBoundary(
            key: key,
            child: ProviderScope(
              overrides: [
                chosenSkinProvider.overrideWithValue(_OverPicture(bytes)),
                shownThemeProvider.overrideWithValue(palette),
              ],
              child: const OpenDashApp(),
            ),
          ));
          final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
          await tester.pump(const Duration(seconds: 3));
          c.read(vehicleProvider.notifier).setLocked(false);
          await tester.pump(const Duration(seconds: 6));
          if (charging) {
            c.read(vehicleProvider.notifier)
              ..setBattery(42)
              ..setCharging(true);
            await tester.pump(const Duration(seconds: 2));
          }
          expect(find.byType(StripGlass), findsOneWidget);
          // The copy is made and read off the frame.
          for (var i = 0; i < 40; i++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
            await tester.pump(const Duration(milliseconds: 50));
          }
          late Uint8List frame;
          await tester.runAsync(() async {
            final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final img = await b.toImage();
            frame = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
          });
          final (band, text) = _strip(frame);
          final ink = palette.ink.withValues(alpha: 1);
          // The picture shows through wherever the ink leaves room.
          if (light == (photo == _white)) {
            expect(band, isNot(ink), reason: 'glass, not the ink band');
            expect(contrast(band, ink), lessThan(1.5), reason: 'the photo, through glass as light as it can be');
          }
          expect(text, greaterThanOrEqualTo(PackCore.textContrast), reason: 'band $band');
        });
      }
    }
  }
}
