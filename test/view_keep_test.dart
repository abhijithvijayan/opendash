import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/themes_tab.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/widgets/panel/widget_panel.dart';

// The root remounts at every theme switch (main.dart, `theme-` key) so cached
// colours refresh; what the rider scrolled to must come through it.
void main() {
  late ProviderContainer container;
  VehicleNotifier v() => container.read(vehicleProvider.notifier);
  Finder k(String id) => find.byKey(ValueKey(id));

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> pumpApp(WidgetTester tester, {List overrides = const []}) async {
    await tester.pumpWidget(ProviderScope(overrides: [...overrides], child: const OpenDashApp()));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    v().setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
  }

  ScrollableState scrollable(WidgetTester tester, Finder of) =>
      tester.state<ScrollableState>(find.descendant(of: of, matching: find.byType(Scrollable)).first);

  Future<ScrollableState> scrollDown(WidgetTester tester, Finder of, double by, {double minOffset = 100}) async {
    await tester.drag(of, Offset(0, -by));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    final s = scrollable(tester, of);
    expect(s.position.pixels, greaterThan(minOffset), reason: 'scrolled down first');
    return s;
  }

  Future<void> switchTheme(WidgetTester tester, void Function() change) async {
    final before = container.read(shownThemeProvider).name;
    change();
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(shownThemeProvider).name, isNot(before), reason: 'the root key changed');
  }

  void otherTheme() {
    final shown = container.read(shownThemeProvider).name;
    container.read(themeProvider.notifier).setTheme(shown == DashTheme.midnight.name ? DashTheme.light : DashTheme.midnight);
  }

  Future<void> openSettings(WidgetTester tester, SettingsSection section) async {
    container.read(settingsSectionProvider.notifier).set(section);
    container.read(settingsScreenOpenProvider.notifier).open();
    await settle(tester);
  }

  testWidgets('Themes keeps its place through a palette change', (tester) async {
    await pumpApp(tester);
    await openSettings(tester, SettingsSection.display);
    container.read(themeLibraryOpenProvider.notifier).open();
    // Customise open: the page is long enough to scroll, and stays open
    // through the remount.
    container.read(themeCustomiseOpenProvider.notifier).open();
    await settle(tester);
    expect(container.read(settingsScreenOpenProvider), isTrue);
    expect(container.read(themeLibraryOpenProvider), isTrue);
    expect(k('theme-library-body'), findsOneWidget);
    final page = find.byKey(const PageStorageKey('theme-library-scroll'));
    final before = await scrollDown(tester, page, 400);
    final offset = before.position.pixels;

    await switchTheme(tester, otherTheme);

    final after = scrollable(tester, page);
    expect(identical(after, before), isFalse, reason: 'the tree was remounted');
    expect(after.position.pixels, offset);
    expect(container.read(settingsScreenOpenProvider), isTrue);
    expect(container.read(settingsSectionProvider), SettingsSection.display);
    expect(container.read(themeLibraryOpenProvider), isTrue);
    expect(container.read(themeCustomiseOpenProvider), isTrue);
  });

  testWidgets('Settings → Riding keeps its place through a theme change; closing and switching still reset', (tester) async {
    await pumpApp(tester);
    await openSettings(tester, SettingsSection.riding);
    final section = find.byKey(const ValueKey(SettingsSection.riding));
    final offset = (await scrollDown(tester, section, 400)).position.pixels;

    await switchTheme(tester, otherTheme);
    expect(scrollable(tester, section).position.pixels, offset);

    // Unchanged on purpose: another section, or Settings opened again,
    // starts at its top.
    container.read(settingsSectionProvider.notifier).set(SettingsSection.display);
    await settle(tester);
    container.read(settingsSectionProvider.notifier).set(SettingsSection.riding);
    await settle(tester);
    expect(scrollable(tester, section).position.pixels, 0);

    await scrollDown(tester, section, 400);
    container.read(settingsScreenOpenProvider.notifier).close();
    await settle(tester);
    await openSettings(tester, SettingsSection.riding);
    expect(scrollable(tester, section).position.pixels, 0);
  });

  testWidgets('a Diagnostics tab keeps its place and its tab through a theme change', (tester) async {
    await pumpApp(tester);
    container.read(diagTabProvider.notifier).set(DiagTab.liveData);
    container.read(diagnosticsOpenProvider.notifier).open();
    await settle(tester);
    final tab = k('live');
    final offset = (await scrollDown(tester, tab, 300)).position.pixels;

    await switchTheme(tester, otherTheme);

    expect(container.read(diagTabProvider), DiagTab.liveData);
    expect(scrollable(tester, tab).position.pixels, offset);
  });

  testWidgets('the Apps sheet keeps its group and place through a theme change, and starts afresh when opened again', (tester) async {
    await pumpApp(tester);
    container.read(appLauncherOpenProvider.notifier).open();
    await settle(tester);
    await tester.tap(k('apps-group-store'));
    await settle(tester);
    final store = find.byKey(const PageStorageKey('apps-store'));
    expect(store, findsOneWidget);
    final offset = (await scrollDown(tester, store, 200)).position.pixels;

    await switchTheme(tester, otherTheme);

    expect(store, findsOneWidget, reason: 'still on the Store');
    expect(scrollable(tester, store).position.pixels, offset);

    container.read(appLauncherOpenProvider.notifier).close();
    await settle(tester);
    container.read(appLauncherOpenProvider.notifier).open();
    await settle(tester);
    expect(store, findsNothing, reason: 'opened again, it starts on All');
  });

  // The dashboard remounts for each theme. Its pager starts at the page kept by
  // `widgetPageProvider`, so the visible page survives that remount.
  testWidgets("the dash's widget page stays through a theme change", (tester) async {
    await pumpApp(tester);
    final pager = find.descendant(of: find.byType(WidgetPanel), matching: find.byType(PageView));
    expect(pager, findsOneWidget);
    container.read(widgetPageProvider.notifier).set(2);
    await settle(tester);
    int shown() => tester.widget<PageView>(pager).controller!.page!.round() % WidgetPage.count;
    expect(shown(), 2);

    await switchTheme(tester, otherTheme);

    expect(container.read(widgetPageProvider), 2);
    expect(shown(), 2);
  });

  testWidgets('Settings → About keeps its place at Follow updates through a theme change', (tester) async {
    await pumpApp(tester);
    await openSettings(tester, SettingsSection.help);
    final section = find.byKey(const ValueKey(SettingsSection.help));
    await tester.scrollUntilVisible(k('about-follow-title'), 200, scrollable: find.descendant(of: section, matching: find.byType(Scrollable)).first);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    final offset = scrollable(tester, section).position.pixels;
    expect(offset, greaterThan(0));

    await switchTheme(tester, otherTheme);

    expect(scrollable(tester, section).position.pixels, offset);
  });

  testWidgets("the Apps sheet keeps its page of icons through a theme change", (tester) async {
    final platform = MockPlatformService();
    for (var i = 1; i < 30; i++) {
      platform.addLaunchable(InstalledApp(package: 'org.app$i', label: 'App ${i.toString().padLeft(2, '0')}'));
    }
    await pumpApp(tester, overrides: [platformServiceProvider.overrideWithValue(platform)]);
    container.read(appLauncherOpenProvider.notifier).open();
    await settle(tester);
    await tester.tap(k('apps-group-tools'));
    await settle(tester);
    await tester.tap(k('apps-page-next'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    final pager = find.descendant(of: find.byKey(const ValueKey('dash-apps-sheet')), matching: find.byType(PageView));
    expect(tester.widget<PageView>(pager).controller!.page, 1);

    await switchTheme(tester, otherTheme);

    expect(tester.widget<PageView>(pager).controller!.page, 1);
  });

  testWidgets('the licences list keeps its place through a theme change', (tester) async {
    await pumpApp(tester);
    container.read(licensesScreenOpenProvider.notifier).open();
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    final list = find.byKey(const PageStorageKey('licenses-list'));
    final offset = (await scrollDown(tester, list, 400)).position.pixels;

    await switchTheme(tester, otherTheme);

    expect(scrollable(tester, list).position.pixels, offset);
  });
}
