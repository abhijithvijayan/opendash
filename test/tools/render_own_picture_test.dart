// Renders Classic over a rider's own picture with glass on every region the
// check knows, as the scooter draws it, for a look at the plates. Skipped
// unless given a 1280x768 PNG:
//
//   flutter test test/tools/render_own_picture_test.dart \
//     --dart-define=PICTURE=path/to/1280x768.png --dart-define=OUT=path/to/folder

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/ground.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme_pack/core_data.dart';
import 'package:opendash/themes/registry.dart';

import 'package:opendash/services/prefs_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';
import '../support/accepted_terms.dart';

const _picture = String.fromEnvironment('PICTURE');
const _out = String.fromEnvironment('OUT');

void main() {
  if (_picture.isEmpty || _out.isEmpty) {
    test('render a picture under Classic', () {}, skip: 'give --dart-define=PICTURE=... and OUT=...');
    return;
  }
  final out = Directory(_out)..createSync(recursive: true);
  final profile = profiles.first;
  setUpAll(loadDashFonts);
  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  for (final (name, scene) in <(String, void Function(Dash))>[
    ('parked', (d) => d.vehicle.setVehicleState(VehicleState.ready)),
    ('riding', (d) => d
      ..vehicle.setVehicleState(VehicleState.riding)
      ..vehicle.setSideStand(false)
      ..vehicle.setSpeed(46)),
    ('charging', (d) => d.vehicle.setCharging(true)),
  ]) {
    testWidgets('classic over the picture: $name', (tester) async {
      final d = await Dash.boot(tester, profile, theme: classicTheme);
      d.container.read(themeProvider.notifier).setTheme(classicTheme.defaultNight.palette);
      ThemeChoice.setGroundsFor(classicThemeId, {
        'dash': {
          'file': _picture,
          'side': 'both',
          'scrims': {for (final r in PackCore.classicProtected) r.id: 0.5},
        },
      });
      d.container.read(groundsRevisionProvider.notifier).bump();
      await d.settle();
      scene(d);
      await d.settle();
      final context = tester.element(find.byType(Stack).first);
      var loading = Future<void>.value();
      await tester.runAsync(() async {
        loading = precacheImage(FileImage(File(_picture)), context);
      });
      var loaded = false;
      loading.then((_) => loaded = true);
      for (var i = 0; i < 50 && !loaded; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump();
      }
      // The ground's blurred copy and the plates' fitting come after frames.
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      final view = tester.binding.renderViews.first;
      final image = await tester.runAsync(() async {
        final layer = view.debugLayer! as OffsetLayer;
        final img = await layer.toImage(Offset.zero & profile.pixels);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        img.dispose();
        return png!.buffer.asUint8List();
      });
      File('${out.path}/classic-own-picture-$name.png').writeAsBytesSync(image!);
      expect(tester.takeException(), isNull);
    });
  }
}
