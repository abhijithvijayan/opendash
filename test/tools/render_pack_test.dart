// Renders a theme pack the way the scooter draws it, for the gallery's CI
// and for an author: every scene, on both panels, in each palette, with the
// data at its edges, as PNG files. Skipped unless given a pack:
//
//   flutter test test/tools/render_pack_test.dart \
//     --dart-define=PACK=path/to/theme.odtheme --dart-define=OUT=path/to/folder
//
// --dart-define=ONLY=<pattern> draws only the renders whose file name matches;
// --dart-define=CORE_CHARGING=true also draws core's charging screen for a pack with none of its own.
//
// The gallery's CI adds --dart-define=GALLERY=true: the pack is read as one
// a verified gallery index lists (it may take the id of a built-in theme
// that moved to the gallery, as the scooter allows for such a pack).
//
// The pack is parsed, its pictures made and checked as the scooter does;
// a pack the check refuses is not drawn, and its refusals are written to
// OUT/refusals.txt.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/services/picture_codec.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/picture_check.dart';
import 'package:opendash/themes/pack/pack_theme.dart';

import '../conformance/extremes_test.dart' as extremes;
import '../conformance/support.dart';

const _pack = String.fromEnvironment('PACK');
const _out = String.fromEnvironment('OUT');
const _gallery = bool.fromEnvironment('GALLERY');

/// A pattern the file name of a render must match (`1280x768-night-riding`): for a quick look at a few.
const _only = String.fromEnvironment('ONLY');
const _coreCharging = bool.fromEnvironment('CORE_CHARGING');

/// The scenes a pack is checked in (`PackScene`), and the extremes.
final scenes = <String, (String face, void Function(Dash))>{
  'parked': ('dash', (d) => d.vehicle.setVehicleState(VehicleState.ready)),
  'riding': ('dash', (d) {
    extremes.riding(d);
    d.vehicle.setSpeed(48);
    d.vehicle.setPower(12);
  }),
  'riding under an alert': ('dash', (d) {
    extremes.riding(d);
    d.vehicle.setSpeed(48);
    d.vehicle.setFault(true);
    d.vehicle.setFaultCode('P0A1F');
  }),
  'a call': ('dash', (d) {
    extremes.riding(d);
    d.vehicle.setSpeed(48);
    d.vehicle.setCallActive(true);
  }),
  'navigating': ('dash', (d) {
    extremes.riding(d);
    d.vehicle.setSpeed(48);
    d.vehicle.setNavActive(true);
  }),
  'playing': ('dash', (d) {
    extremes.riding(d);
    d.vehicle.setSpeed(48);
    d.vehicle.setMediaPlaying(true);
  }),
  for (final MapEntry(:key, :value) in extremes.dashboard.entries) 'extreme, $key': ('dash', value),
  for (final MapEntry(:key, :value) in extremes.charging.entries) 'charging, $key': ('charging', value),
  for (final MapEntry(:key, :value) in extremes.lock.entries) 'lock, $key': ('lock', value),
};

String _file(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');

void main() {
  if (_pack.isEmpty || _out.isEmpty) {
    test('render a pack', () {}, skip: 'give --dart-define=PACK=<file.odtheme> --dart-define=OUT=<folder>');
    return;
  }
  setUpAll(loadDashFonts);
  final out = Directory(_out)..createSync(recursive: true);
  final parsed = parsePack(File(_pack).readAsBytesSync(), fromGallery: _gallery);
  final pack = parsed.pack;
  if (pack == null) {
    test('the pack is read', () {
      File('${out.path}/refusals.txt').writeAsStringSync(parsed.refusals.join('\n'));
      fail(parsed.refusals.join('\n'));
    });
    return;
  }

  final pictureDir = Directory.systemTemp.createTempSync('pack-pictures');
  tearDownAll(() => pictureDir.deleteSync(recursive: true));
  PackTheme? theme;

  /// The pack as installed: its pictures made and checked, once. Decoding
  /// needs the real engine, outside the widget test's fake clock.
  Future<PackTheme> installed(WidgetTester tester) async {
    if (theme case final t?) return t;
    final made = await tester.runAsync(() async {
      const codec = EnginePictureCodec();
      final pictures = <String, PackPicture>{}, paths = <String, String>{};
      for (final MapEntry(:key, :value) in pack.assets.entries) {
        final room = pictureRoom(pack, key);
        final coded = await codec.recode(value.data, size: room.size, fit: room.fit);
        if (coded == null) throw StateError('the picture "$key" could not be read');
        pictures[key] = coded.rgba;
        paths[key] = (File('${pictureDir.path}/$key.png')..writeAsBytesSync(coded.png)).path;
      }
      return (pictures: pictures, paths: paths);
    });
    final checked = checkPackFully(pack, pictures: made!.pictures);
    File('${out.path}/refusals.txt').writeAsStringSync(checked.refusals.join('\n'));
    if (checked.refusals.isNotEmpty) fail('refused:\n${checked.refusals.join('\n')}');
    return theme = PackRegistry.fromPack('pack:local/${pack.id}', pack, made.paths, checked.scrims)!;
  }

  for (final profile in profiles) {
    for (final palette in pack.palettes) {
      for (final MapEntry(key: name, value: (face, scene)) in scenes.entries) {
        // A pack with no charging face is charged on core's, over its ground: drawn only when asked.
        if (face == 'charging' && pack.charging == null && !_coreCharging) continue;
        if (_only.isNotEmpty && !RegExp(_only).hasMatch(_file('${profile.name} ${palette.id} $name'))) continue;
        testWidgets('${profile.name}, ${palette.id}: $name', (tester) async {
          final t = await installed(tester);
          final d = await Dash.boot(tester, profile, theme: t);
          d.container.read(themeProvider.notifier).setTheme(t.palette(palette.id)!.palette);
          if (face == 'lock') d.vehicle.setLocked(true);
          if (face == 'charging') d.vehicle.setCharging(true);
          await d.settle();
          scene(d);
          await d.settle();
          await tester.pump(const Duration(seconds: 2));
          // The pictures load in real time.
          final context = tester.element(find.byType(Stack).first);
          var loading = <Future<void>>[];
          await tester.runAsync(() async {
            loading = [for (final f in pictureDir.listSync()) precacheImage(FileImage(File(f.path)), context)];
          });
          var loaded = false;
          Future.wait(loading).then((_) => loaded = true);
          // An image's first frame comes in a frame callback: pump while it loads.
          for (var i = 0; i < 50 && !loaded; i++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
            await tester.pump();
          }
          // The glass's blurred copy of a picture is made, and read, off the
          // frame once the picture is in.
          for (var i = 0; i < 30; i++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
            await tester.pump();
          }
          await tester.pump();
          final view = tester.binding.renderViews.first;
          final image = await tester.runAsync(() async {
            // The root layer is in the panel's own pixels.
            final layer = view.debugLayer! as OffsetLayer;
            final img = await layer.toImage(Offset.zero & profile.pixels);
            final png = await img.toByteData(format: ui.ImageByteFormat.png);
            img.dispose();
            return png!.buffer.asUint8List();
          });
          File('${out.path}/${_file('${profile.name} ${palette.id} $name')}.png').writeAsBytesSync(image!);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
