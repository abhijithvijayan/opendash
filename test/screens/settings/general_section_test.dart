import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/screens/settings/sections/general_section.dart';
import 'package:opendash/screens/settings/settings_look.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/dash_island.dart';
import 'package:opendash/state/island_guide.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Bridge implements IslandBridge {
  void Function(String method, Map<Object?, Object?> args)? _handler;

  @override
  set onEvent(void Function(String method, Map<Object?, Object?> args)? handler) => _handler = handler;
  @override
  void set(Map<String, Object?> model) {}
  @override
  void hide(String reason) {}
  @override
  void ping() {}
  @override
  void helper(Map<String, Object?> state) {}

  void emit(String method, Map<Object?, Object?> args) => _handler?.call(method, args);
}

void main() {
  Finder k(String id) => find.byKey(ValueKey(id));
  late ProviderContainer c;
  late _Bridge bridge;

  Future<void> pump(WidgetTester tester) async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({PrefsKeys.islandGuide: 5});
    await PrefsService.init();
    addTearDown(PrefsService.resetForTest);
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    bridge = _Bridge();
    await tester.pumpWidget(ProviderScope(
      overrides: [islandBridgeProvider.overrideWithValue(bridge)],
      child: const MaterialApp(home: Material(child: SettingsLookScope(child: SingleChildScrollView(child: GeneralSection())))),
    ));
    await tester.pump();
    c = ProviderScope.containerOf(tester.element(find.byType(GeneralSection)));
    c.listen(dashIslandProvider, (_, _) {});
    await tester.pump();
  }

  Future<void> helper(WidgetTester tester, {required int version, bool draws = true, int installed = 9}) async {
    bridge.emit('helper', {'connected': draws, 'a11y': draws, 'drawsIsland': draws, 'version': version, 'installed': installed});
    await tester.pump();
  }

  testWidgets('battery decimals are an opt-in setting', (tester) async {
    await pump(tester);
    final row = k('charging-percent-decimal');
    await tester.ensureVisible(row);
    expect(c.read(chargingPercentDecimalProvider), isFalse);
    expect(find.text('Show tenths of a percent, like 84.7%, on the battery panel and the charging and lock screens.'), findsOneWidget);

    final rect = tester.getRect(row);
    await tester.tapAt(Offset(rect.right - 20, rect.center.dy));
    await tester.pump();
    expect(c.read(chargingPercentDecimalProvider), isTrue);
    expect(PrefsService.getBool(PrefsKeys.chargingPercentDecimal, false), isTrue);
  });


  testWidgets('with OpenDash Helper drawing, Replay starts the island guide again', (tester) async {
    await pump(tester);
    await helper(tester, version: DashIsland.sheetSince);
    expect(c.read(islandGuideProvider), isNull);
    expect(find.textContaining('Needs'), findsNothing);
    await tester.ensureVisible(k('settings-island-guide'));
    await tester.tap(k('settings-island-guide'));
    await tester.pump();
    expect(PrefsService.getInt(PrefsKeys.islandGuide, 5), 0);
    expect(c.read(islandGuideProvider), GuideStep.values.first);
    expect(AnalyticsLogger.instance.recent('island', 'guide').last['data'], {'step': GuideStep.values.first.name, 'how': 'replay'});
    expect(c.read(toastProvider)?.message, 'The guide shows next time the island is over an app');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('without OpenDash Helper, the row says so and promises nothing', (tester) async {
    await pump(tester);
    await helper(tester, version: 0, draws: false, installed: -1);
    expect(find.text('Needs OpenDash Helper. Set it up in Help & updates → Updates.'), findsOneWidget);
    await tester.ensureVisible(k('settings-island-guide'));
    await tester.tap(k('settings-island-guide'), warnIfMissed: false);
    await tester.pump();
    expect(c.read(islandGuideProvider), isNull);
    expect(c.read(toastProvider), isNull);
  });

  testWidgets('with a Helper too old to draw the guide, it says to update', (tester) async {
    await pump(tester);
    await helper(tester, version: DashIsland.sheetSince - 1);
    expect(find.text('Needs a newer OpenDash Helper. Update it in Help & updates → Updates.'), findsOneWidget);
    await tester.tap(k('settings-island-guide'), warnIfMissed: false);
    await tester.pump();
    expect(c.read(islandGuideProvider), isNull);
  });
}
