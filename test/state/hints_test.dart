import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/settings/widgets.dart' show DashSwitch;
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/hints.dart';
import 'package:opendash/state/prompt_turn.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_offer.dart';
import 'package:opendash/state/theme_states.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';
import '../themes/host_test_themes.dart';

Finder k(String key) => find.byKey(ValueKey(key));

/// An install that ran before, set up, with nothing else to say: the
/// tips' own gates are what these tests move.
Map<String, Object> settled({int parks = Hints.parksFirst}) => {
      ...acceptedTerms,
      PrefsKeys.accessWelcomed: true,
      PrefsKeys.usagePingCounted: true,
      PrefsKeys.whatsNewSeen: appVersion,
      PrefsKeys.themeSeen: [for (final t in themeRegistry) t.id].join(','),
      PrefsKeys.themeMoved: '',
      PrefsKeys.hintsParks: parks,
    };

void main() {
  late DateTime now;

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    TrustedClock.resetForTest();
    now = DateTime(2026, 12, 6, 12);
    TrustedClock.wall = () => now;
  });

  tearDown(() {
    TrustedClock.resetForTest();
    PrefsService.resetForTest();
  });

  Future<void> prefs(Map<String, Object> v) async {
    SharedPreferences.setMockInitialValues(v);
    await PrefsService.init();
  }

  Future<ProviderContainer> boot(WidgetTester tester, {DashSkin? theme, VehicleState state = VehicleState.parked}) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(MockPlatformService()), if (theme != null) chosenSkinProvider.overrideWithValue(theme)],
      child: const OpenDashApp(),
    ));
    final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 3));
    c.read(vehicleProvider.notifier)
      ..setLocked(false)
      ..setVehicleState(state);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    return c;
  }

  Future<void> stop(WidgetTester tester, ProviderContainer c) async {
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
    await tester.pump(const Duration(seconds: 1));
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
  }

  Future<void> unlockAgain(WidgetTester tester, ProviderContainer c) async {
    c.read(vehicleProvider.notifier).setLocked(true);
    await tester.pump(const Duration(seconds: 2));
    c.read(vehicleProvider.notifier)
      ..setLocked(false)
      ..setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
  }

  int shown(Hint h) => const HintBook().copy(shown: PrefsService.getInt(PrefsKeys.hintsShown, 0)).timesShown(h);

  group('which tip is due', () {
    const book = HintBook(parks: Hints.parksFirst);
    final today = dayOf(DateTime(2026, 12, 6));

    test('none before three calm stops', () {
      expect(nextHint(const HintBook(parks: 2), classicTheme, trusted: true, today: today), isNull);
      expect(nextHint(book, classicTheme, trusted: true, today: today), Hint.quickControls);
    });

    test('a used gesture is never told; a tip is told twice at most', () {
      expect(nextHint(book.copy(used: 1 << Hint.quickControls.index), classicTheme, trusted: true, today: today), Hint.widgetPages);
      final twice = book.copy(shown: 2 << (2 * Hint.quickControls.index), day: today - 1);
      expect(nextHint(twice, classicTheme, trusted: true, today: today), Hint.widgetPages);
      expect(nextHint(book.copy(used: (1 << Hint.values.length) - 1), classicTheme, trusted: true, today: today), isNull);
    });

    test('one a day by a trusted clock', () {
      final told = book.copy(shown: 1, day: today);
      expect(nextHint(told, classicTheme, trusted: true, today: today), isNull);
      expect(nextHint(told, classicTheme, trusted: true, today: today + 1), Hint.quickControls);
    });

    test('by unlocks while the clock cannot be trusted, and after a tip told under one', () {
      final told = book.copy(shown: 1, day: today, unlocks: 2);
      expect(nextHint(told, classicTheme, trusted: false, today: today + 5), isNull, reason: 'no day is believed');
      expect(nextHint(told.copy(unlocks: Hints.unlockSpacing), classicTheme, trusted: false, today: today), Hint.quickControls);
      final untrusted = book.copy(shown: 1, day: -1, unlocks: 1);
      expect(nextHint(untrusted, classicTheme, trusted: true, today: today), isNull);
      expect(nextHint(untrusted.copy(unlocks: Hints.unlockSpacing), classicTheme, trusted: true, today: today), Hint.quickControls);
    });

    test('a theme without the gesture never gets its tip', () {
      for (final t in [...themeRegistry, ...hostTestThemes]) {
        expect(Hint.widgetPages.applies(t), t.tour?.panel != null, reason: t.id);
        expect(Hint.appsSheet.applies(t), t.host.appsEntry.contains(AppsEntry.swipeUp), reason: t.id);
        final all = book.copy(used: (1 << Hint.values.length) - 1 & ~(1 << Hint.widgetPages.index));
        expect(nextHint(all, t, trusted: true, today: today), t.tour?.panel != null ? Hint.widgetPages : null, reason: t.id);
        for (final h in Hint.values.where((h) => h.applies(t))) {
          expect(h.text(t), isNot(contains('null')), reason: '${t.id} ${h.name}');
          expect(h.text(t).length, lessThanOrEqualTo(64), reason: 'one line: ${h.text(t)}');
        }
      }
      expect(Hint.widgetPages.text(classicTheme), 'Swipe the right panel for battery, motor and trip.');
    });
  });

  testWidgets('at a calm stop: one tip, counted when shown; ✕ closes it; none again that day; the next day the same once more, then the next', (tester) async {
    await prefs(settled());
    final c = await boot(tester);
    expect(k('hint-chip'), findsOneWidget);
    expect(c.read(promptTurnProvider), DashPrompt.hint);
    expect(find.text(Hint.quickControls.text(classicTheme)), findsOneWidget);
    expect(shown(Hint.quickControls), 1);
    expect(AnalyticsLogger.instance.recent('hint', 'shown').single['data'], containsPair('hint', 'quickControls'));
    await tester.tap(k('hint-close'));
    await tester.pump();
    expect(k('hint-chip'), findsNothing);
    expect(AnalyticsLogger.instance.recent('hint', 'closed').single['data'], containsPair('via', 'tap'));

    await stop(tester, c);
    expect(k('hint-chip'), findsNothing, reason: 'one a day');

    now = DateTime(2026, 12, 7, 9);
    await stop(tester, c);
    expect(find.text(Hint.quickControls.text(classicTheme)), findsOneWidget);
    expect(shown(Hint.quickControls), 2);
    await tester.tap(k('hint-close'));
    await tester.pump();

    now = DateTime(2026, 12, 8, 9);
    await stop(tester, c);
    expect(find.text(Hint.widgetPages.text(classicTheme)), findsOneWidget, reason: 'told twice: the next one');
    await tester.tap(k('hint-close'));
    await tester.pump();
  });

  testWidgets('never in READY or riding', (tester) async {
    await prefs(settled());
    final c = await boot(tester, state: VehicleState.ready);
    expect(k('hint-chip'), findsNothing);
    expect(c.read(hintWantedProvider), isNull);
    c.read(vehicleProvider.notifier)
      ..setSideStand(false)
      ..setVehicleState(VehicleState.riding)
      ..setSpeed(30);
    await tester.pump(const Duration(seconds: 2));
    expect(k('hint-chip'), findsNothing);
    expect(PrefsService.getInt(PrefsKeys.hintsShown, 0), 0);
  });

  testWidgets('it goes on leaving PARK, after its time, and at a touch elsewhere, counted all the same', (tester) async {
    await prefs(settled());
    final c = await boot(tester);
    expect(k('hint-chip'), findsOneWidget);
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
    await tester.pump();
    expect(k('hint-chip'), findsNothing);
    expect(AnalyticsLogger.instance.recent('hint', 'closed').last['data'], containsPair('via', 'away'));

    now = DateTime(2026, 12, 7, 9);
    await stop(tester, c);
    expect(k('hint-chip'), findsOneWidget);
    await tester.pump(Hints.showFor);
    await tester.pump();
    expect(k('hint-chip'), findsNothing);
    expect(AnalyticsLogger.instance.recent('hint', 'closed').last['data'], containsPair('via', 'timeout'));

    now = DateTime(2026, 12, 8, 9);
    await stop(tester, c);
    expect(find.text(Hint.widgetPages.text(classicTheme)), findsOneWidget);
    await tester.tapAt(const Offset(640, 400));
    await tester.pump();
    expect(k('hint-chip'), findsNothing);
    expect(AnalyticsLogger.instance.recent('hint', 'closed').last['data'], containsPair('via', 'touch'));
    expect(shown(Hint.quickControls), 2);
    expect(shown(Hint.widgetPages), 1);
  });

  testWidgets('while the clock cannot be trusted, tips are three unlocks apart', (tester) async {
    TrustedClock.debugSetLastGood(DateTime(2026, 11, 14, 14));
    now = DateTime(2024, 9, 3, 19);
    await prefs(settled());
    final c = await boot(tester);
    expect(k('hint-chip'), findsOneWidget);
    expect(PrefsService.getInt(PrefsKeys.hintsDay, 0), -1);
    expect(AnalyticsLogger.instance.recent('hint', 'shown').single['data'], containsPair('trusted', false));
    await tester.tap(k('hint-close'));
    await tester.pump();
    for (var i = 1; i < Hints.unlockSpacing; i++) {
      await unlockAgain(tester, c);
      expect(k('hint-chip'), findsNothing, reason: 'unlock $i');
    }
    await unlockAgain(tester, c);
    expect(k('hint-chip'), findsOneWidget);
    expect(PrefsService.getInt(PrefsKeys.hintsUnlocks, -1), 0);
  });

  testWidgets('never in a stop where another prompt came up', (tester) async {
    await prefs({...settled(), PrefsKeys.themeSeen: 'classic'});
    final c = await boot(tester);
    expect(k('theme-offer-card'), findsOneWidget);
    expect(k('hint-chip'), findsNothing);
    await tester.tap(k('theme-offer-not-now'));
    await tester.pump();
    await tester.pump();
    expect(k('hint-chip'), findsNothing, reason: 'the stop has had its card');
    expect(c.read(stopPromptedProvider), isTrue);
    await stop(tester, c);
    expect(k('hint-chip'), findsOneWidget);
  });

  testWidgets('a theme set aside at a stop: the card takes the turn in the frame the tip due changes, without rebuilding the tip twice', (tester) async {
    final other = themeRegistry.firstWhere((t) => t.id != classicTheme.id && !Hint.widgetPages.applies(t));
    expect(Hint.widgetPages.applies(classicTheme), isTrue);
    await prefs({...settled(), PrefsKeys.hintsUsed: (1 << Hint.values.length) - 1 - (1 << Hint.widgetPages.index)});
    ThemeChoice.load().switchTo(other.id).save();
    final c = await boot(tester);
    expect(c.read(activeSkinProvider).id, other.id);
    expect(c.read(hintDueProvider), isNull);
    expect(c.read(promptTurnProvider), isNull);
    c.read(themeWithdrawalProvider.notifier).setAsideNow(other.id, other.name, 'It failed its check.');
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'the tip due changed and the card took the turn in one frame: the tip is rebuilt once');
    await tester.pump(const Duration(seconds: 1));
    expect(c.read(promptTurnProvider), DashPrompt.themeWithdrawn);
    expect(c.read(stopPromptedProvider), isTrue);
    expect(k('hint-chip'), findsNothing);
  });

  testWidgets('none before three calm stops, nor before the welcome tour is seen; the stops are counted once each', (tester) async {
    await prefs({...settled(parks: 0), PrefsKeys.welcomeTourSeen: true});
    final c = await boot(tester);
    expect(PrefsService.getInt(PrefsKeys.hintsParks, -1), 1);
    expect(k('hint-chip'), findsNothing);
    c.read(controlPanelOpenProvider.notifier).open();
    await tester.pump(const Duration(seconds: 1));
    c.read(controlPanelOpenProvider.notifier).close();
    await tester.pump(const Duration(seconds: 1));
    expect(PrefsService.getInt(PrefsKeys.hintsParks, -1), 1, reason: 'one stop, however calm');
    await stop(tester, c);
    expect(k('hint-chip'), findsNothing);
    await stop(tester, c);
    expect(PrefsService.getInt(PrefsKeys.hintsParks, -1), 3);
    expect(k('hint-chip'), findsOneWidget);
    await tester.tap(k('hint-close'));
    await tester.pump();

    PrefsService.setBool(PrefsKeys.welcomeTourSeen, false);
    c.invalidate(welcomeTourProvider);
    now = DateTime(2026, 12, 7, 9);
    await stop(tester, c);
    expect(k('hint-chip'), findsNothing, reason: 'the welcome tour first');
  });

  testWidgets('Show me opens the place, is logged, and does not count as using it', (tester) async {
    await prefs(settled());
    final c = await boot(tester);
    await tester.tap(k('hint-show-me'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(controlPanelOpenProvider), isTrue);
    expect(AnalyticsLogger.instance.recent('hint', 'show_me').single['data'], containsPair('hint', 'quickControls'));
    expect(c.read(hintsProvider).isUsed(Hint.quickControls), isFalse);
  });

  testWidgets('no Show me where there is nothing to open', (tester) async {
    await prefs({...settled(), PrefsKeys.hintsUsed: (1 << Hint.values.length) - 1 & ~(1 << Hint.shadeHold.index)});
    await boot(tester);
    expect(find.text(Hint.shadeHold.text(classicTheme)), findsOneWidget);
    expect(k('hint-show-me'), findsNothing);
    expect(k('hint-close'), findsOneWidget);
  });

  testWidgets('Settings → General → Guides → Tips off: no tip; the tour replay is "Dashboard tour"', (tester) async {
    await prefs({...settled(), PrefsKeys.hintsParks: 0});
    final c = await boot(tester);
    c.read(settingsScreenOpenProvider.notifier).open();
    c.read(settingsSectionProvider.notifier).set(SettingsSection.general);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    final row = k('settings-tips');
    await tester.ensureVisible(row);
    await tester.pump();
    expect(find.descendant(of: k('theme-guide-replay'), matching: find.text('Dashboard tour')), findsOneWidget);
    expect(c.read(hintsOnProvider), isTrue);
    await tester.tap(find.descendant(of: row, matching: find.byType(DashSwitch)));
    await tester.pump();
    expect(c.read(hintsOnProvider), isFalse);
    expect(PrefsService.getBool(PrefsKeys.hintsOn, true), isFalse);
    c.read(settingsScreenOpenProvider.notifier).close();
    PrefsService.setInt(PrefsKeys.hintsParks, Hints.parksFirst);
    c.invalidate(hintsProvider);
    await stop(tester, c);
    expect(k('hint-chip'), findsNothing);
    expect(c.read(hintDueProvider), isNull);
  });

  group('Help → Gestures & shortcuts', () {
    test('the tour, then the holds and taps each theme has', () {
      for (final t in [...themeRegistry, ...hostTestThemes]) {
        final lines = gesturesFor(t);
        expect(lines.take(tourFor(t).length), [for (final l in tourFor(t)) l.text], reason: t.id);
        expect(lines, contains('Hold the Wi-Fi icon: Wi-Fi settings'));
        expect(lines.contains('Hold the brightness key: Settings → Display'),
            !(t.host.shade != null && t.host.quickControls == QuickControlsPull.topPull), reason: '${t.id}: its key is a slider in the shade');
        expect(lines.contains('Swipe Apps down: close it'), t.host.appsEntry.contains(AppsEntry.swipeUp), reason: t.id);
        expect(lines.any((l) => l.contains('beam key')), isFalse);
        expect(gesturesFor(t, beamKey: true).any((l) => l.contains('beam key')), isTrue);
      }
    });

    testWidgets('a fold in Help & updates, for the theme on screen', (tester) async {
      await prefs({...settled(), PrefsKeys.hintsOn: false});
      final c = await boot(tester, theme: themeById('apex'));
      c.read(settingsScreenOpenProvider.notifier).open();
      c.read(settingsSectionProvider.notifier).set(SettingsSection.help);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      final fold = k('fold-gestures');
      await tester.ensureVisible(fold);
      await tester.pump();
      await tester.tap(fold);
      await tester.pump(const Duration(milliseconds: 600));
      final lines = gesturesFor(themeById('apex'));
      for (final (i, l) in lines.indexed) {
        expect(tester.widget<Text>(k('help-gesture-$i')).data, l);
      }
    });
  });

  group('the gestures themselves mark their tip used, once', () {
    int used() => PrefsService.getInt(PrefsKeys.hintsUsed, 0);
    bool isUsed(Hint h) => used() & (1 << h.index) != 0;

    testWidgets('the pull down, a widget page, a hold on Wi-Fi, a step through the warnings', (tester) async {
      await prefs({...settled(), PrefsKeys.hintsOn: false});
      final c = await boot(tester);
      await tester.timedDragFrom(const Offset(640, 30), const Offset(0, 110), const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.read(controlPanelOpenProvider), isTrue);
      expect(isUsed(Hint.quickControls), isTrue);
      c.read(controlPanelOpenProvider.notifier).close();
      await tester.pump(const Duration(milliseconds: 600));

      await tester.longPress(k('status-wifi'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(isUsed(Hint.shadeHold), isTrue);
      c.read(settingsScreenOpenProvider.notifier).close();
      await tester.pump(const Duration(milliseconds: 600));

      await tester.fling(k('wp-0'), const Offset(-200, 0), 1000);
      await tester.pump(const Duration(milliseconds: 600));
      expect(isUsed(Hint.widgetPages), isTrue);

      c.read(vehicleProvider.notifier)
        ..setFault(true)
        ..setFaultCode('P0A1F')
        ..setMcuTemp(106);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(k('alert-counter'));
      await tester.pump();
      expect(isUsed(Hint.alertSwipe), isTrue);

      expect(AnalyticsLogger.instance.recent('hint', 'used').map((e) => (e['data']! as Map)['hint']).toSet(),
          {'quickControls', 'shadeHold', 'widgetPages', 'alertSwipe'});
      final before = used();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(k('alert-counter'));
      await tester.pump();
      expect(used(), before);
      expect(AnalyticsLogger.instance.recent('hint', 'used'), hasLength(4), reason: 'one write and one line a gesture, ever');
    });

    testWidgets('the swipe up into Apps', (tester) async {
      await prefs({...settled(), PrefsKeys.hintsOn: false});
      final c = await boot(tester, theme: themeById('apex'));
      await tester.timedDragFrom(const Offset(640, 740), const Offset(0, -120), const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.read(appLauncherOpenProvider), isTrue);
      expect(isUsed(Hint.appsSheet), isTrue);
    });
  });
}
