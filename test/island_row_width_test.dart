import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/dev/island_preview.dart';

import 'conformance/support.dart';

/// The closed island sizes to its content (`IslandRow.kt`, mirrored by the
/// preview): with the real typeface, stopped in the widest mode word at
/// 100%, the boot button stays clear of the battery figure.
void main() {
  setUpAll(loadDashFonts);

  Map<String, Object?> model({String speed = '0', String unit = 'km/h', String mode = 'NORMAL', int? soc = 100, bool trunk = true}) => {
        'state': 'compact',
        'speed': speed,
        'unit': unit,
        'mode': mode,
        'soc': soc,
        'trunk': trunk,
      };

  double socEnd(Map<String, Object?> m) {
    double w(String s, double size, double weight, {double width = 100}) => IslandLayout.measure(s, size, weight, width: width);
    final speed = m['speed']! as String;
    final label = [w(m['unit']! as String, 20, 400), w(m['mode']! as String, 20, 600)].reduce((a, b) => a > b ? a : b);
    return 79 + w(speed, 50, 600, width: 125) + 7 + label + 16 + 17 + 43 + w('${m['soc']}', 30, 600, width: 125) + 3 + w('%', 20, 400);
  }

  test('stopped in a mode at 100%, the boot button is clear of the battery', () {
    for (final m in [
      model(),
      model(mode: 'REVERSE'),
      model(speed: '––', mode: 'REVERSE'),
      model(speed: 'P', unit: '', mode: ''),
      model(speed: '5', mode: 'HYPER'),
    ]) {
      final layout = IslandLayout(m);
      final trunk = layout.hits.firstWhere((h) => h.$2 == 'trunk').$1;
      // The button's circle starts 6 inside its slot.
      expect(trunk.left + 6, greaterThanOrEqualTo(socEnd(m) + 8), reason: '$m');
      expect(layout.size.width, lessThan(1280 - 2 * 16));
    }
  });

  test('panel navigation fills the available row as destinations change', () {
    for (final dashboard in [false, true]) {
      for (final navBack in [false, true]) {
        for (final shortcuts in [0, 1, 3]) {
          final layout = IslandLayout({
            ...model(),
            'state': 'panel',
            'wayBack': dashboard,
            'navBack': navBack,
            'apps': [for (var i = 0; i < shortcuts; i++) {'id': '$i', 'label': 'App $i'}],
          });
          final buttons = layout.hits.skip(1).toList();
          expect(buttons.map((b) => b.$2), [if (dashboard) 'back', if (navBack) 'navBack', for (var i = 0; i < shortcuts; i++) 'app:$i']);
          if (buttons.isEmpty) {
            expect(layout.size.height, IslandLayout.row + 132);
          } else {
            expect(buttons.first.$1.left, 18);
            expect(buttons.last.$1.right, closeTo(layout.size.width - 18, 0.001));
            expect(buttons.every((b) => layout.hitAt(b.$1.center) == b.$2), isTrue);
          }
        }
      }
    }
  });

  test('never narrower than before, and one width from 9 to 99 km/h', () {
    expect(IslandLayout(model(speed: 'P', unit: '', mode: '', soc: 5, trunk: false)).size.width, 460);
    expect(IslandLayout(model(speed: '9', trunk: false)).size.width, IslandLayout(model(speed: '99', trunk: false)).size.width);
  });
}
