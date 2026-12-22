import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/ground.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/pack/pack_theme.dart';

import '../conformance/support.dart';

/// The fixture with its speed as a gallery theme over pictures writes it.
(PackTheme, PackReadout) _speedPack({required bool tabular, required String align}) {
  final json =
      jsonDecode(File('test/theme_pack/fixtures/full.odtheme').readAsStringSync())
          as Map<String, dynamic>;
  final hero = ((json['dash'] as Map)['elements'] as List).firstWhere(
    (e) => e['bind'] == 'hero.text',
  ) as Map<String, dynamic>;
  hero
    ..['family'] = 'Chakra Petch'
    ..['align'] = align
    ..['tabular'] = tabular;
  final pack = parsePack(utf8.encode(jsonEncode(json))).pack!;
  final readout = (pack.dash as PackElements).elements
      .whereType<PackReadout>()
      .firstWhere((e) => e.bind == 'hero.text');
  return (
    PackRegistry.fromPack(
      'pack:local/${pack.id}',
      pack,
      {for (final a in pack.assets.keys) a: '/no-such-file/$a.png'},
      {readout.path: 0.5},
    )!,
    readout,
  );
}

void main() {
  setUpAll(loadDashFonts);

  for (final tabular in [true, false]) {
    for (final align in ['left', 'center', 'right']) {
      testWidgets(
        'the speed\'s plate is one width for each count of digits (${tabular ? 'tabular' : 'proportional'}, $align)',
        (tester) async {
          final (theme, hero) = _speedPack(tabular: tabular, align: align);
          final d = await Dash.boot(
            tester,
            profiles.first,
            theme: theme,
            overrides: [
              groundProvider.overrideWith(
                (ref) => const ImageBackground('/no-such-file/sky.png'),
              ),
            ],
          );
          d.vehicle.setVehicleState(VehicleState.ready);
          final key = 'wallpaper-glass-${packElementKey(hero)}';
          Future<Rect> plateAt(int speed) async {
            d.vehicle.setSpeed(speed);
            await d.settle();
            return d.rect(key)!;
          }

          final widths = <int, double>{};
          final lefts = <int, double>{};
          final rights = <int, double>{};
          for (final speed in [1, 4, 7, 8, 9, 10, 11, 17, 48, 71, 88, 99, 100, 111, 117, 148, 188]) {
            final r = await plateAt(speed);
            final digits = '$speed'.length;
            expect(
              r.width,
              closeTo(widths.putIfAbsent(digits, () => r.width), 0.01),
              reason: 'at $speed km/h',
            );
            if (align != 'right') {
              expect(r.left, closeTo(lefts.putIfAbsent(digits, () => r.left), 0.01), reason: 'at $speed km/h');
            }
            if (align != 'left') {
              expect(r.right, closeTo(rights.putIfAbsent(digits, () => r.right), 0.01), reason: 'at $speed km/h');
            }
          }
          expect(widths[1]!, lessThan(widths[2]!));
          expect(widths[2]!, lessThan(widths[3]!));
        },
      );
    }
  }
}
