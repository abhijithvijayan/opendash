import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/widgets/gauges/speed_dial.dart';
import 'package:opendash/widgets/overlays/nav_bar.dart';

void main() {
  late ProviderContainer container;
  VehicleNotifier v() => container.read(vehicleProvider.notifier);
  Finder k(String id) => find.byKey(ValueKey(id));

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    v().setLocked(false);
    // The unlock raises the handlebar hint; let it expire before tapping.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('nav bar slides in on the dashboard only and closes with a toast', (tester) async {
    await pumpApp(tester);
    AnimatedPositioned bar() => tester.widget<AnimatedPositioned>(
          find.ancestor(of: k('nav-bar'), matching: find.byType(AnimatedPositioned)).first,
        );
    expect(bar().bottom, 72 - NavBar.height);
    v().setNavActive(true);
    await settle(tester);
    expect(bar().bottom, 72);
    expect(find.text('Turn right onto MG Road'), findsOneWidget);
    expect(find.text('400 m'), findsOneWidget);
    expect(find.text('7.6 km · 23 min'), findsOneWidget);
    expect(find.text('14 min'), findsNothing, reason: 'no separate eta next to the totals');
    expect(tester.widget<TurnIcon>(find.byType(TurnIcon)).kind, TurnKind.right);
    v().setNavDirection('Arrive at destination');
    await settle(tester);
    expect(tester.widget<TurnIcon>(find.byType(TurnIcon)).kind, TurnKind.arrive);

    v().setCharging(true);
    await settle(tester);
    expect(k('nav-bar'), findsNothing, reason: 'charging screen has no nav bar');
    v().setCharging(false);
    await settle(tester);
    await tester.tap(k('nav-close'));
    await settle(tester);
    expect(container.read(vehicleProvider).navActive, isFalse);
    expect(find.text('Navigation dismissed'), findsOneWidget);
  });

  testWidgets('the nav bar starts beside a way back to CarPlay, never over it', (tester) async {
    await pumpApp(tester);
    Rect bar() => tester.getRect(k('nav-bar'));
    v().setNavActive(true);
    await settle(tester);
    expect(bar().left, 0);

    container.read(projectionResumeProvider.notifier).offer(appCatalog.firstWhere((a) => a.id == 'carplay'));
    await settle(tester);
    await settle(tester);
    final key = tester.getRect(k('resume-projection'));
    expect(bar().left, greaterThan(key.right), reason: 'the key stands in the strip\'s band');
    expect(key.overlaps(bar()), isFalse);
    expect(k('resume-projection').hitTestable(), findsOneWidget);
    expect(find.text('Turn right onto MG Road'), findsOneWidget);

    container.read(projectionResumeProvider.notifier).clear();
    await settle(tester);
    await settle(tester);
    expect(bar().left, 0, reason: 'the whole width again once the key is gone');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Apps sheet shows the catalogue cards in its Store, with status and what each is for', (tester) async {
    await pumpApp(tester);
    v().setSpeed(20);
    await tester.pump();
    expect(k('status-apps'), findsNothing);
    v().setSpeed(0);
    await tester.pump();
    await tester.tap(k('status-apps'));
    await settle(tester);
    expect(container.read(appLauncherOpenProvider), isTrue);
    expect(k('apps-sheet'), findsOneWidget);
    // Installed or not, the stock dashboard is a way out, with a tile of its own.
    expect(k('apps-tile-${CatalogApp.stockDashboardId}'), findsOneWidget);
    await tester.tap(k('apps-group-store'));
    await settle(tester);
    for (final id in ['android-auto', 'carplay', 'maps', 'brave', 'browser', 'newpipe', 'weather', 'terminal']) {
      expect(k('app-$id'), findsOneWidget, reason: id);
    }
    expect(find.text('Coming soon'), findsNothing);
    expect(find.text('Screen Mirror'), findsNothing);
    // Every tile says what it is for, in words.
    expect(k('app-description-carplay'), findsOneWidget);
    expect(find.text('Needs an iPhone'), findsOneWidget);
    expect(k('app-recommended-brave'), findsOneWidget, reason: 'the browser to pick');
    // OTA Shield is not offered while it is not installed.
    expect(find.text('OTA Shield'), findsNothing);
    final screen = Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
    for (final id in ['android-auto', 'carplay']) {
      final t = tester.getRect(k('app-$id'));
      expect(screen.contains(t.topLeft) && screen.contains(t.bottomRight - const Offset(0.5, 0.5)), isTrue, reason: '$id $t');
    }
  });

  testWidgets('flipping the channel shows or hides a beta app on Apps', (tester) async {
    final beta = CatalogApp.fromJson({...appCatalog.firstWhere((a) => a.id == 'weather').toJson(), 'channel': 'beta', 'minOpenDash': 0});
    await tester.pumpWidget(ProviderScope(
      overrides: [catalogProvider.overrideWith(() => _Catalog([for (final a in appCatalog) a.id == 'weather' ? beta : a]))],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    v().setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(k('status-apps'));
    await settle(tester);
    await tester.tap(k('apps-group-store'));
    await settle(tester);
    expect(k('app-weather'), findsNothing);
    container.read(otaProvider.notifier).setBeta(true);
    await settle(tester);
    expect(k('app-weather'), findsOneWidget);
    container.read(otaProvider.notifier).setBeta(false);
    await settle(tester);
    expect(k('app-weather'), findsNothing);
  });

  testWidgets('theme cards switch the theme and the dial follows', (tester) async {
    await pumpApp(tester);
    expect(tester.widget<SpeedDial>(find.byType(SpeedDial)).theme, DashTheme.light);
    // With auto theme on (the default), a dark style picked at noon waits
    // for the evening: theme_list_test covers that. Off, it is on screen at once.
    container.read(autoDarkModeProvider.notifier).setMode(AutoThemeMode.off);
    container.read(settingsScreenOpenProvider.notifier).open();
    await settle(tester);
    await tester.ensureVisible(k('theme-library-link'));
    await tester.tap(k('theme-library-link'));
    await settle(tester);
    // The styles and accents are under the kept theme's Customise.
    await tester.tap(k('current-theme-customise'));
    await settle(tester);
    await tester.ensureVisible(k('theme-ember'));
    await settle(tester);
    await tester.tap(k('theme-ember'));
    await tester.pump(const Duration(milliseconds: 700));
    await settle(tester);
    expect(container.read(themeProvider), DashTheme.ember);
    expect(find.text('Style: Ember'), findsOneWidget);
    container.read(settingsScreenOpenProvider.notifier).close();
    await settle(tester);
    expect(tester.widget<SpeedDial>(find.byType(SpeedDial)).theme, DashTheme.ember);
  });

  testWidgets('accent picker reveals presets and applies one', (tester) async {
    await pumpApp(tester);
    container.read(settingsScreenOpenProvider.notifier).open();
    await settle(tester);
    await tester.ensureVisible(k('theme-library-link'));
    await tester.tap(k('theme-library-link'));
    await settle(tester);
    // The styles and accents are under the kept theme's Customise.
    await tester.tap(k('current-theme-customise'));
    await settle(tester);
    expect(k('accent-popover'), findsNothing);
    await tester.ensureVisible(k('accent-SPORT'));
    await tester.tap(k('accent-SPORT'));
    await settle(tester);
    expect(k('accent-popover'), findsOneWidget);
    await tester.ensureVisible(k('preset-1'));
    await tester.tap(k('preset-1'));
    await settle(tester);
    expect(container.read(themeProvider).sport, accentPresets[1]);
    expect(find.text('SPORT accent updated'), findsOneWidget);
  });

  testWidgets('the DIY accent is offered only on a scooter with the mode, under its own name', (tester) async {
    await pumpApp(tester);
    container.read(settingsScreenOpenProvider.notifier).open();
    await settle(tester);
    await tester.ensureVisible(k('theme-library-link'));
    await tester.tap(k('theme-library-link'));
    await settle(tester);
    // The styles and accents are under the kept theme's Customise.
    await tester.tap(k('current-theme-customise'));
    await settle(tester);
    await tester.ensureVisible(k('accent-SPORT'));
    await settle(tester);
    expect(k('accent-DIY'), findsNothing);
    v().setCustomRideSetUp(true);
    await settle(tester);
    await tester.ensureVisible(k('accent-DIY'));
    await settle(tester);
    final label = container.read(vehicleProvider).customRide.label.toUpperCase();
    expect(find.descendant(of: k('accent-DIY'), matching: find.text(label)), findsOneWidget);
    await tester.tap(k('accent-DIY'));
    await settle(tester);
    expect(find.text('$label accent'), findsOneWidget);
    await tester.ensureVisible(k('preset-2'));
    await tester.tap(k('preset-2'));
    await settle(tester);
    expect(container.read(themeProvider).diy, accentPresets[2]);
    expect(find.text('$label accent updated'), findsOneWidget);
  });

  testWidgets('About credits open the author and repo links as QR codes', (tester) async {
    await pumpApp(tester);
    container.read(settingsScreenOpenProvider.notifier).open();
    await settle(tester);
    await tester.tap(k('section-help'));
    await settle(tester);
    expect(find.text('MoveOS+ Unlocked'), findsNothing);
    expect(find.text('Open-source replacement dashboard for electric scooters'), findsOneWidget);
    await tester.ensureVisible(k('about-author'));
    await tester.pump();
    await tester.tap(k('about-author'));
    await settle(tester);
    expect(k('qr-card-code'), findsOneWidget);
    expect(find.text('abhijithvijayan.in'), findsOneWidget);
    await tester.tap(k('qr-card-close'));
    await settle(tester);
    await tester.ensureVisible(k('about-repo'));
    await tester.pump();
    await tester.tap(k('about-repo'));
    await settle(tester);
    expect(k('qr-card-code'), findsOneWidget);
    expect(find.text('github.com/abhijithvijayan/opendash'), findsNWidgets(2), reason: 'the About line and the card');
  });
}

class _Catalog extends CatalogNotifier {
  _Catalog(this.apps);
  final List<CatalogApp> apps;
  @override
  List<CatalogApp> build() => apps;

  // The dash reads theme states on every calm stop now (`ThemeWithdrawal`).
  @override
  List<Map<String, Object?>> get themes => parseCatalog(CatalogStore.bundledJson)!.themes;

  // The prompt turn asks for notices at every calm stop.
  @override
  List<CatalogNotice> get notices => const [];

  // And the packs it withdraws.
  @override
  List<CatalogWithdrawnPack> get withdrawnPacks => const [];

  // The parts watch asks which parts the list names as the app starts.
  @override
  List<CatalogPart> get parts => const [];
}
