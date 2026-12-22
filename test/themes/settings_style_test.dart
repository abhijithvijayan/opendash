// Settings, Apps and Diagnostics in a theme's SettingsStyle: the theme
// styles core's controls; the pages, their content and the floors are
// core's. Every page under every theme, both panels, light and dark, is in
// test/conformance/screens_text_test.dart.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/screens/settings/settings_look.dart';
import 'package:opendash/screens/settings/widgets.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/theme/colors.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/support.dart';
import '../helpers/apex.dart';

const _panel = DisplayProfile('1280x768', Size(1280, 768), 160);

TextStyle _style(WidgetTester tester, String text) {
  final rich = find.descendant(of: find.byKey(ValueKey('section-${SettingsSection.values.firstWhere((s) => s.label == text).name}')), matching: find.byType(RichText));
  return tester.widget<RichText>(rich.first).text.style!;
}

Future<Dash> _settings(WidgetTester tester, DashSkin theme) async {
  final d = await Dash.boot(tester, _panel, theme: theme);
  d.container.read(settingsScreenOpenProvider.notifier).open();
  await d.settle();
  return d;
}

void main() {
  setUpAll(loadDashFonts);
  tearDown(() => DashColors.current = DashTheme.dark);

  test('Classic keeps core\'s look: its style is the default', () {
    expect(classicTheme.host.settings.isCore, isTrue);
    expect(apexTheme.host.settings.isCore, isFalse);
  });

  testWidgets('Classic: the rail in Archivo, as written, the open section in bone', (tester) async {
    await _settings(tester, classicTheme);
    final open = _style(tester, 'Display');
    expect(open.fontFamily, 'Archivo');
    expect(open.color, DashColors.bone);
    expect(find.descendant(of: find.byKey(const ValueKey('section-display')), matching: find.text('Display')), findsOneWidget);
  });

  testWidgets('Apex: the rail and headers in Barlow capitals, the open section in its orange', (tester) async {
    await _settings(tester, apexTheme);
    final open = _style(tester, 'Display');
    expect(open.fontFamily, apexFamily);
    expect(open.color, DashColors.sport);
    expect(open.fontSize, greaterThanOrEqualTo(24), reason: 'accent text is held to 3:1, which wants 24 px');
    expect(_style(tester, 'My scooter').color, DashColors.ash);
    expect(find.descendant(of: find.byKey(const ValueKey('section-display')), matching: find.text('DISPLAY')), findsOneWidget);
    final header = tester.widget<Text>(find.text('SCREEN'));
    expect(header.style!.fontFamily, apexFamily);
    expect(header.style!.color, DashColors.sport);
  });

  testWidgets('Apex: every section keeps its floors: rail rows, toggle and slider targets', (tester) async {
    final d = await _settings(tester, apexTheme);
    for (final s in SettingsSection.values) {
      expect(d.rect('section-${s.name}')!.height, greaterThanOrEqualTo(DashTouch.row - 0.5));
    }
    for (final s in SettingsSection.values) {
      d.container.read(settingsSectionProvider.notifier).set(s);
      await d.settle();
      expect(tester.takeException(), isNull, reason: s.name);
      expect(d.textUnder(18), isEmpty, reason: s.name);
      for (final e in find.byType(ToggleRow).evaluate()) {
        expect(tester.getSize(find.descendant(of: find.byWidget(e.widget), matching: find.byType(GestureDetector)).first).height,
            greaterThanOrEqualTo(DashTouch.control - 0.5), reason: s.name);
      }
      for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('slider-minus-')).evaluate()) {
        final box = tester.getRect(find.byWidget(e.widget));
        expect(box.width, greaterThanOrEqualTo(DashTouch.min - 0.5));
        expect(box.height, greaterThanOrEqualTo(DashTouch.min - 0.5));
        // The drawn button stands at the label's edge, not inside its target.
        final drawn = tester.getRect(find.descendant(of: find.byWidget(e.widget), matching: find.byType(Container)).first);
        expect(drawn.left, closeTo(box.left, 0.5));
      }
    }
  });

  testWidgets('Apex: Apps and Diagnostics open in its look, every tab under the floors', (tester) async {
    final d = await Dash.boot(tester, _panel, theme: apexTheme);
    d.container.read(appLauncherOpenProvider.notifier).open();
    await d.settle();
    expect(tester.takeException(), isNull);
    d.container.read(appLauncherOpenProvider.notifier).close();
    d.container.read(diagnosticsOpenProvider.notifier).open();
    await d.settle();
    expect(tester.takeException(), isNull);
    final tab = find.descendant(of: find.byKey(const ValueKey('diag-tab-liveData')), matching: find.byType(RichText));
    expect(tester.widget<RichText>(tab.first).text.style!.fontFamily, apexFamily);
    expect(find.text('LIVE DATA'), findsOneWidget);
    expect(d.textUnder(18), isEmpty);
  });

  // A role, not a colour: the light palette Apex gains gets its own orange.
  testWidgets('the style\'s colours follow the palette on screen', (tester) async {
    DashColors.current = apexDay;
    var on = true;
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: SettingsLook(
        style: apexTheme.host.settings,
        child: Center(child: StatefulBuilder(builder: (context, set) => DashSwitch(value: on, onChanged: (v) => set(() => on = v)))),
      ),
    ));
    final track = tester.widget<AnimatedContainer>(find.byType(AnimatedContainer).first).decoration! as BoxDecoration;
    // Apex's own orange by day, not its SPORT accent.
    expect(track.color, apexBrandDay);
    expect(track.borderRadius, BorderRadius.circular(4));
  });

  testWidgets('outside core\'s pages the controls keep core\'s look', (tester) async {
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: PrimaryButton('Reset trip', onTap: () {})),
    ));
    final style = tester.widget<Text>(find.text('Reset trip')).style!;
    expect(style.fontFamily, 'Archivo');
    expect(const SettingsStyle().isCore, isTrue);
  });
}
