import 'dart:ui' show Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/engine/core_kit.dart' show classicShortcutSize;
import 'package:opendash/themes/pack/pack_theme.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/widgets/controls/trunk_button.dart';
import 'package:opendash/widgets/gauges/speed_dial.dart';
import 'package:opendash/widgets/indicators/mode_ladder.dart';
import 'package:opendash/widgets/panel/widget_panel.dart';

import 'classic_layout_fixture.dart';

void main() {
  test('the bundled system pack places Classic parts at the expected positions', () {
    expect(ClassicLayout.dialWidth, SpeedDial.size.width);
    expect(ClassicLayout.powerBarTop, ClassicLayout.dialTop + SpeedDial.center.dy + 118);
    expect(ClassicLayout.ladderBottom, ModeLadder.bottom);
    expect(ClassicLayout.panelLeft, WidgetPanel.left);
    expect(ClassicLayout.panelTop, WidgetPanel.top);
    expect(ClassicLayout.shortcutLeft, ClassicLayout.leftColumn);
    expect(ClassicLayout.trunkLeft, ClassicLayout.shortcutLeft + classicShortcutSize.width + 12);
    expect(ClassicLayout.trunkLeft + TrunkButton.width, ClassicLayout.dialLeft);
    expect(classicShortcutSize, const Size(TrunkButton.width, TrunkButton.height));
    expect(ClassicLayout.keyWidth, TrunkButton.width);

    final skin = classicTheme as PackTheme;
    final pack = skin.layout!;
    final elements = {
      for (final e in (pack.dash as PackElements).elements.whereType<PackClassic>())
        e.name: e,
    };
    expect(elements.keys.toSet(), PackClassic.names);
    expect(elements['speedDial']!.rect, const Rect.fromLTWH(300, 90, 680, 560));
    expect(elements['powerBar']!.rect.top, ClassicLayout.powerBarTop);
    expect(elements['stateWordmark']!.rect.top, ClassicLayout.wordmarkTop);
    expect(elements['modeLadder']!.rect.bottom, ClassicLayout.ladderBottom);
    expect(elements['leftKeys']!.rect.top, ClassicLayout.trunkTop);
    expect(elements['resumeProjection']!.rect.top, ClassicLayout.resumeTop);
    expect(elements['widgetPages']!.rect.left, ClassicLayout.panelLeft);
    expect(elements['tripStrip']!.rect.top, 668);
  });

  test('Classic loads first, with the built-in palettes in order', () {
    expect(themeRegistry.first, same(classicTheme));
    expect([for (final p in classicTheme.palettes) p.palette], DashTheme.builtIn);
    expect(classicTheme.palettes.map((p) => p.id).toSet(), hasLength(DashTheme.builtIn.length));
    expect(classicTheme.defaultNight.id, 'dark');
    expect(classicTheme.defaultDay?.id, 'light');
  });

  test('every registered theme has valid host choices and a unique id', () {
    final ids = <String>{};
    for (final t in themeRegistry) {
      expect(t.host.validate(), isEmpty, reason: t.id);
      expect(ids.add(t.id), isTrue, reason: t.id);
    }
  });
}
