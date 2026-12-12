import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/ground.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/pack/pack_theme.dart';

Map<String, dynamic> _json(String file) =>
    jsonDecode(File('test/theme_pack/fixtures/$file').readAsStringSync())
        as Map<String, dynamic>;

/// Scrims as a check that judged the lock finds them: 0.3 under the first
/// key, nothing elsewhere.
final _lockScrims = {
  for (final r in PackCore.lockRegions)
    'lock.${r.id}': r.id == 'keypad-0-0' ? 0.3 : 0.0,
};

PackTheme _theme(
  Map<String, dynamic> j, {
  Map<String, double>? scrims,
}) {
  final p = parsePack(utf8.encode(jsonEncode(j)));
  expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
  return PackRegistry.fromPack(
    'pack:local/${p.pack!.id}',
    p.pack!,
    {for (final k in p.pack!.assets.keys) k: '/pictures/$k.png'},
    scrims ?? _lockScrims,
  )!;
}

String? _lockPicture(
  PackTheme t,
  String palette, [
  Map<String, Object?> grounds = const {},
]) => switch (lockGroundFor(t, t.palette(palette)!.palette, grounds)) {
  ImageBackground(:final path) => path.split('/').last,
  null => null,
  final g => '$g',
};

void main() {
  final pictures = _json('pictures.odtheme');

  test('the lock shows the chosen picture, by night and by day', () {
    final t = _theme(pictures);
    expect(_lockPicture(t, 'fern-night', {'choice': 'fern'}), 'fernDark.png');
    expect(_lockPicture(t, 'fern-day', {'choice': 'fern'}), 'fernLight.png');
    expect(
      _lockPicture(t, 'ember-night', {'choice': 'ember'}),
      'emberDark.png',
    );
    expect(_lockPicture(t, 'ember-day', {'choice': 'ember'}), 'emberLight.png');
  });

  test('with its scrims on the lock regions', () {
    final g =
        lockGroundFor(
              _theme(pictures),
              _theme(pictures).palette('fern-night')!.palette,
              {'choice': 'fern'},
            )
            as ImageBackground;
    final keypad = PackCore.lockRegions.firstWhere((r) => r.id == 'keypad-0-0');
    expect(g.scrims.single.rect, keypad.rect);
    expect(g.scrims.single.opacity, 0.3);
  });

  test('a choice that does not suit the palette on screen: the first that does', () {
    final t = _theme(pictures);
    expect(_lockPicture(t, 'harbour-night', {'choice': 'fern'}), 'harbourDark.png');
    expect(_lockPicture(t, 'ember-day'), 'emberLight.png');
    expect(_lockPicture(t, 'harbour-day', {'choice': 'nope'}), 'harbourLight.png');
  });

  test('scrims found before the lock followed the picture: ink until the recheck', () {
    final t = _theme(pictures, scrims: const {});
    expect(_lockPicture(t, 'fern-night', {'choice': 'fern'}), isNull);
  });

  test('a lock background of its own is shown whatever the choice', () {
    final j = _json('pictures.odtheme');
    j['lock'] = {
      'background': {
        'dark': {'image': 'harbourDark'},
        'light': {'image': 'harbourLight'},
      },
    };
    final t = _theme(j);
    expect(t.lockSetGrounds, isEmpty);
    expect(_lockPicture(t, 'fern-night', {'choice': 'fern'}), 'harbourDark.png');
    expect(_lockPicture(t, 'ember-day', {'choice': 'ember'}), 'harbourLight.png');
  });

  test('the rider\'s own lock picture still wins', () {
    final j = _json('pictures.odtheme')..['ownPicture'] = true;
    final t = _theme(j);
    expect(_lockPicture(t, 'fern-night', {
      'choice': 'fern',
      'lock': {'file': '/own/lock.png'},
    }), 'lock.png');
    expect(_lockPicture(t, 'fern-night', {
      'choice': 'fern',
      'dash': {'file': '/own/dash.png'},
    }), 'fernDark.png');
  });

  test('a layout\'s lock palette: the chosen picture under it', () {
    final j = _json('full.odtheme');
    final badge = j['assets']['badge'];
    j['assets']['one'] = badge;
    j['assets']['two'] = badge;
    final palettes = (j['palettes'] as List).cast<Map<String, dynamic>>();
    j['palettes'] = [
      ...palettes,
      for (final p in palettes) {...p, 'id': '${p['id']}2', 'name': '${p['id']} 2'},
    ];
    j['backgrounds'] = [
      {'id': 'one', 'name': 'One', 'image': 'one', 'palette': {'dark': 'night', 'light': 'day'}},
      {'id': 'two', 'name': 'Two', 'image': 'two', 'palette': {'dark': 'night2', 'light': 'day2'}},
    ];
    (j['lock'] as Map).remove('background');
    (j['host'] as Map)['lock'] = {'palette': {'dark': 'night2', 'light': 'day'}};
    final t = _theme(j);
    expect(_lockPicture(t, 'night2', {'choice': 'one'}), 'one.png');
    expect(_lockPicture(t, 'night2', {'choice': 'two'}), 'two.png');
    expect(_lockPicture(t, 'day', {'choice': 'two'}), 'two.png');
    // Never shown on the lock: the check did not judge it there.
    expect(_lockPicture(t, 'night', {'choice': 'one'}), isNull);
  });
}
