import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/pack/pack_theme.dart';

PackTheme withLockPalette(Object palette) {
  final j = jsonDecode(
    File('test/theme_pack/fixtures/full.odtheme').readAsStringSync(),
  ) as Map<String, dynamic>;
  (j['host'] as Map<String, dynamic>)['lock'] = {'palette': palette};
  final p = parsePack(utf8.encode(jsonEncode(j)));
  expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
  return PackRegistry.fromPack('pack:local/full', p.pack!, {
    for (final k in p.pack!.assets.keys) k: '/no-such-file/$k.png',
  }, const {})!;
}

void main() {
  String shown(PackTheme theme, String dash, ScreenState screen) {
    final c = ProviderContainer(
      overrides: [
        activeSkinProvider.overrideWithValue(theme),
        activePaletteProvider.overrideWithValue(theme.palette(dash)!.palette),
        screenStateProvider.overrideWithValue(screen),
      ],
    );
    addTearDown(c.dispose);
    final p = c.read(shownThemeProvider);
    return theme.palettes.firstWhere((s) => s.palette == p).id;
  }

  test('one lock palette is the lock\'s whatever the appearance', () {
    final t = withLockPalette('night');
    expect(shown(t, 'night', ScreenState.locked), 'night');
    expect(shown(t, 'day', ScreenState.locked), 'night');
    expect(shown(t, 'day', ScreenState.parked), 'day');
  });

  test('one for each appearance follows the dash\'s', () {
    final t = withLockPalette({'dark': 'night', 'light': 'day'});
    expect(t.host.lock.lightPalette, 'day');
    expect(shown(t, 'night', ScreenState.locked), 'night');
    expect(shown(t, 'day', ScreenState.locked), 'day');
  });
}
