// Renders the dashboard in reverse and smart park (MoveOS 5), entered from Sport, as
// PNG files, night and day. Skipped unless given a folder:
//
//   flutter test test/tools/render_smart_park_test.dart --dart-define=OUT=path/to/folder
//
// --dart-define=THEMES=cockpit,pulse renders gallery themes too.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/theme_state.dart';

import '../conformance/support.dart';
import '../theme_pack/gallery_fixtures.dart';

const _out = String.fromEnvironment('OUT');
const _themes = String.fromEnvironment('THEMES');

void main() {
  if (_out.isEmpty) {
    test('render smart park', () {}, skip: 'give --dart-define=OUT=<folder>');
    return;
  }
  setUpAll(loadDashFonts);

  final scenes = <String, void Function(Dash)>{
    'sport-ready': (d) {},
    'smart-park-forward': (d) {
      d.vehicle.debugSetMotion(parkAssist: true);
      d.vehicle.setSpeed(2);
    },
    'reverse': (d) {
      d.vehicle.debugSetMotion(reverse: true);
      d.vehicle.setSpeed(2);
    },
    'smart-park-backing': (d) {
      d.vehicle.debugSetMotion(parkAssist: true, reverse: true);
      d.vehicle.setSpeed(2);
    },
  };

  for (final id in ['', ..._themes.split(',').where((t) => t.isNotEmpty)]) {
    for (final appearance in [Appearance.dark, Appearance.light]) {
      for (final MapEntry(key: name, value: scene) in scenes.entries) {
        testWidgets('${id.isEmpty ? 'default' : id}: $name, ${appearance.name}', (tester) async {
          final d = await Dash.boot(tester, profiles.first, theme: id.isEmpty ? null : GalleryFixtures.theme(id));
          d.container.read(dayNightStylesProvider.notifier).setAppearance(appearance, source: 'test');
          d.vehicle.setVehicleState(VehicleState.ready);
          d.vehicle.setDriveMode(DriveMode.sport);
          await d.settle();
          scene(d);
          await d.settle();
          await tester.pump(const Duration(seconds: 2));
          await d.settle();
          final view = tester.binding.renderViews.first;
          final png = await tester.runAsync(() async {
            final layer = view.debugLayer! as OffsetLayer;
            final img = await layer.toImage(const Rect.fromLTWH(0, 0, 1280, 768), pixelRatio: 1280 / view.size.width);
            final data = await img.toByteData(format: ui.ImageByteFormat.png);
            img.dispose();
            return data!.buffer.asUint8List();
          });
          Directory(_out).createSync(recursive: true);
          File('$_out/${id.isEmpty ? '' : '$id-'}$name-${appearance.name}.png').writeAsBytesSync(png!);
        });
      }
    }
  }
}
