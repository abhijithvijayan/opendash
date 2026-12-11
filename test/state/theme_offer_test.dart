import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/prompt_turn.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/whats_new.dart';
import 'package:opendash/state/theme_offer.dart';
import 'package:opendash/state/theme_states.dart';
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../themes/host_test_themes.dart';
import '../support/accepted_terms.dart';

Future<ProviderContainer> boot(
  WidgetTester tester, {
  bool unlock = true,
  List<Map<String, Object?>>? themes,
}) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (themes != null) catalogThemesProvider.overrideWithValue(themes),
      ],
      child: const OpenDashApp(),
    ),
  );
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  if (unlock) {
    c.read(vehicleProvider.notifier)
      ..setLocked(false)
      ..setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 6));
  }
  return c;
}

final card = find.byKey(const ValueKey('theme-offer-card'));

void main() {
  /// As at start (`main.dart`).
  void decide() {
    final first = WhatsNew.firstStart();
    WhatsNew.decideSeen();
    ThemeOffer.decideSeen(firstStart: first);
  }

  Future<void> prefs(Map<String, Object> v) async {
    SharedPreferences.setMockInitialValues({...acceptedTerms, ...v});
    await PrefsService.init();
    decide();
  }

  setUp(AnalyticsLogger.instance.resetForTest);
  tearDown(PrefsService.resetForTest);

  testWidgets('Wild Mood is selectable before the catalogue announces it', (tester) async {
    await prefs({PrefsKeys.themeSeen: 'classic,apex'});
    final c = await boot(tester, themes: const [
      {'id': 'classic', 'name': 'Classic'},
      {'id': 'apex', 'name': 'Apex'},
    ]);
    expect(c.read(themeOfferBatchProvider), isNot(contains('wild-mood')));
    expect(c.read(selectableThemesProvider).map((skin) => skin.id), contains('wild-mood'));
  });

  test('an updated install knows only Classic; a fresh one has seen every theme it ships with', () async {
    await prefs({PrefsKeys.usagePingCounted: true});
    expect(PrefsService.getString(PrefsKeys.themeSeen, ''), 'classic');
    expect(ThemeChoice.load().theme, 'classic');
    expect(
      PrefsService.getBool(PrefsKeys.welcomeTourSeen, true),
      isTrue,
      reason: 'no welcome tour for an install that ran before',
    );
    await prefs({});
    expect(PrefsService.getString(PrefsKeys.themeSeen, '').split(','), [
      for (final t in themeRegistry) t.id,
    ]);
    expect(ThemeChoice.load().theme, 'classic');
    expect(PrefsService.getBool(PrefsKeys.welcomeTourSeen, true), isFalse);
  });

  testWidgets(
    'a fresh install starts on Classic: the welcome tour at its first calm stop after the set-up, once, and no theme card',
    (tester) async {
      await prefs({});
      expect(PrefsService.getString(PrefsKeys.themeMoved, 'x'), '');
      // Before the set-up was asked: nothing.
      var c = await boot(tester);
      expect(c.read(welcomeTourWantedProvider), isNull);
      expect(find.byKey(const ValueKey('theme-guide')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      PrefsService.setBool(PrefsKeys.accessWelcomed, true);
      c = await boot(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(c.read(storedThemeIdProvider), 'classic');
      expect(
        c.read(themeOfferProvider),
        isNull,
        reason: 'a fresh install is offered no theme it already has',
      );
      expect(c.read(promptTurnProvider), DashPrompt.welcomeTour);
      expect(find.text('Where things are on Classic'), findsOneWidget);
      final lines = welcomeGuide(classicTheme).lines;
      expect(lines.last.text, 'Other looks: Settings → Display → Theme');
      expect(lines.length, lessThanOrEqualTo(ThemeGuide.most));
      expect(
        tester
            .widget<Text>(
              find.byKey(ValueKey('theme-guide-line-${lines.length - 1}')),
            )
            .data,
        lines.last.text,
      );
      expect(AnalyticsLogger.instance.recent('tour', 'shown'), hasLength(1));
      await tester.tap(find.byKey(const ValueKey('theme-guide-done')));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('theme-guide')), findsNothing);
      expect(card, findsNothing);
      expect(PrefsService.getBool(PrefsKeys.welcomeTourSeen, false), isTrue);
      expect(AnalyticsLogger.instance.recent('tour', 'closed'), hasLength(1));
      // Once: a new stop brings nothing back.
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
      await tester.pump(const Duration(seconds: 1));
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('theme-guide')), findsNothing);
      // Decided once: the next start is not a first one, and changes nothing.
      expect(WhatsNew.firstStart(), isFalse);
      decide();
      expect(PrefsService.getString(PrefsKeys.themeMoved, 'x'), '');
      expect(PrefsService.getBool(PrefsKeys.welcomeTourSeen, false), isTrue);
    },
  );

  testWidgets(
    'the welcome tour comes before a theme card that wants the same stop',
    (tester) async {
      await prefs({});
      PrefsService.setBool(PrefsKeys.accessWelcomed, true);
      // A theme the install did not ship with, as a later update brings.
      PrefsService.setString(PrefsKeys.themeSeen, 'classic');
      final c = await boot(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(c.read(themeOfferWantedProvider), isNotNull);
      expect(c.read(promptTurnProvider), DashPrompt.welcomeTour);
      expect(card, findsNothing);
      await tester.tap(find.byKey(const ValueKey('theme-guide-done')));
      await tester.pump(const Duration(seconds: 1));
      expect(c.read(promptTurnProvider), DashPrompt.themeOffer);
      expect(card, findsOneWidget);
    },
  );

  testWidgets(
    'an updated install on Apex stays on Apex and is told nothing moved',
    (tester) async {
      await prefs({
        PrefsKeys.usagePingCounted: true,
        PrefsKeys.themeSeen: 'classic,apex',
        PrefsKeys.whatsNewSeen: appVersion,
        PrefsKeys.themeChoice: jsonEncode(
          ThemeChoice.defaultsFor(themeById('apex')).toJson(),
        ),
      });
      final c = await boot(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(c.read(storedThemeIdProvider), 'apex');
      expect(find.byKey(const ValueKey('theme-guide')), findsNothing);
    },
  );

  group("Classic's quick controls moved to the top", () {
    final guide = find.byKey(const ValueKey('theme-guide'));

    testWidgets(
      'an updated Classic rider is told once, after the notes, at a calm stop on the dash',
      (tester) async {
        await prefs({PrefsKeys.usagePingCounted: true});
        expect(PrefsService.getString(PrefsKeys.themeMoved, ''), 'classic');
        final c = await boot(tester);
        await tester.pump(const Duration(seconds: 1));
        // The update's notes first; closing them answers the theme card.
        expect(find.byKey(const ValueKey('whats-new-card')), findsOneWidget);
        expect(guide, findsNothing);
        c.read(whatsNewPendingProvider.notifier).dismiss();
        await tester.pump(const Duration(seconds: 1));
        expect(card, findsNothing);
        expect(guide, findsOneWidget);
        expect(find.textContaining('Pull down from the top'), findsOneWidget);
        expect(c.read(storedThemeIdProvider), 'classic');

        // Not on the move, not over the lock screen; back at the next stop.
        c.read(vehicleProvider.notifier)
          ..setSideStand(false)
          ..setSpeed(20);
        await tester.pump(const Duration(seconds: 1));
        expect(guide, findsNothing);
        c.read(vehicleProvider.notifier).setSpeed(0);
        await tester.pump(const Duration(seconds: 3));
        expect(guide, findsNothing, reason: 'stopped in READY');
        c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
        await tester.pump(const Duration(seconds: 1));
        expect(guide, findsOneWidget);
        c.read(vehicleProvider.notifier).setLocked(true);
        await tester.pump(const Duration(seconds: 6));
        expect(guide, findsNothing);
        c.read(vehicleProvider.notifier).setLocked(false);
        await tester.pump(const Duration(seconds: 6));
        expect(guide, findsOneWidget);
        // Not over Settings.
        c.read(settingsScreenOpenProvider.notifier).open();
        await tester.pump(const Duration(seconds: 1));
        expect(guide, findsNothing);
        c.read(settingsScreenOpenProvider.notifier).close();
        await tester.pump(const Duration(seconds: 1));

        await tester.tap(find.byKey(const ValueKey('theme-guide-done')));
        await tester.pump();
        expect(guide, findsNothing);
        expect(PrefsService.getString(PrefsKeys.themeMoved, 'x'), '');
        expect(AnalyticsLogger.instance.recent('theme', 'guide').last['data'], {
          'theme': 'classic',
          'changes': ['quickControls'],
          'moved': true,
        });
        // Told once: the next start says nothing.
        decide();
        expect(PrefsService.getString(PrefsKeys.themeMoved, 'x'), '');
      },
    );

    testWidgets('kept Apex from the card instead: nothing about Classic', (
      tester,
    ) async {
      await prefs({
        PrefsKeys.usagePingCounted: true,
        PrefsKeys.whatsNewSeen: appVersion,
      });
      final c = await boot(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(card, findsOneWidget);
      expect(guide, findsNothing);
      await tester.tap(find.byKey(const ValueKey('theme-offer-try')));
      await tester.pump();
      c.read(themeTrialProvider.notifier).keep();
      await tester.pump();
      c.read(themeGuideProvider.notifier).close();
      await tester.pump(const Duration(seconds: 1));
      expect(guide, findsNothing);
    });
  });

  testWidgets(
    'not on the lock screen, not on the move; at a stop once, and Not now is final',
    (tester) async {
      await prefs({
        PrefsKeys.usagePingCounted: true,
        PrefsKeys.whatsNewSeen: appVersion,
      });
      final c = await boot(tester, unlock: false);
      expect(card, findsNothing);
      c.read(vehicleProvider.notifier)
        ..setLocked(false)
        ..setVehicleState(VehicleState.ready)
        ..setSideStand(false)
        ..setSpeed(20);
      await tester.pump(const Duration(seconds: 6));
      expect(card, findsNothing);
      c.read(vehicleProvider.notifier).setSpeed(0);
      await tester.pump(const Duration(seconds: 1));
      expect(
        card,
        findsNothing,
        reason: 'stopped in READY: not at a red light',
      );
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
      await tester.pump(const Duration(seconds: 1));
      expect(card, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('theme-offer-not-now')));
      await tester.pump();
      expect(card, findsNothing);
      expect(
        AnalyticsLogger.instance.recent('theme', 'offered').single['data'],
        {'theme': 'apex', 'answer': 'not_now'},
      );
      expect(c.read(themeDotProvider), isTrue);
      expect(c.read(themeOfferProvider), isNull);

      // Opening Settings on Display, where the themes are, clears the dot.
      c.read(settingsScreenOpenProvider.notifier).open();
      c.read(settingsSectionProvider.notifier).set(SettingsSection.display);
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.read(themeDotProvider), isFalse);
    },
  );

  testWidgets('only on the dash: not over Settings', (tester) async {
    await prefs({
      PrefsKeys.usagePingCounted: true,
      PrefsKeys.whatsNewSeen: appVersion,
    });
    final c = await boot(tester);
    c.read(settingsScreenOpenProvider.notifier).open();
    await tester.pump(const Duration(seconds: 1));
    expect(card, findsNothing);
    c.read(settingsScreenOpenProvider.notifier).close();
    await tester.pump(const Duration(seconds: 1));
    expect(card, findsOneWidget);
  });

  testWidgets('Try it starts the trial; nothing stored yet', (tester) async {
    await prefs({
      PrefsKeys.usagePingCounted: true,
      PrefsKeys.whatsNewSeen: appVersion,
    });
    final c = await boot(tester);
    await tester.tap(find.byKey(const ValueKey('theme-offer-try')));
    await tester.pump();
    expect(c.read(themeTrialProvider)?.to, 'apex');
    expect(card, findsNothing);
  });

  const classicTour = [
    GuideLine(
      'Pull down from the top: quick controls, Wi-Fi, Bluetooth, brightness',
    ),
    GuideLine('Swipe up from the bottom: your apps'),
    GuideLine('Swipe the right panel: battery, motor, trip'),
    GuideLine('Mode: on the ladder at the left; change it on the handlebar'),
    GuideLine('Shortcut key: choose it in Settings → General'),
  ];

  testWidgets(
    'switching back and forth tours each theme once; a tour that changed since is shown again',
    (tester) async {
      await prefs({
        PrefsKeys.themeSeen: 'classic,apex',
        PrefsKeys.whatsNewSeen: appVersion,
      });
      final c = await boot(tester);
      final trial = c.read(themeTrialProvider.notifier);
      final kept = <String>[];
      for (final to in ['apex', 'classic', 'apex', 'classic', 'apex']) {
        trial.start(to, source: 'test');
        trial.keep();
        await tester.pump();
        if (c.read(themeGuideProvider) != null) kept.add(to);
        c.read(themeGuideProvider.notifier).close();
        await tester.pump();
      }
      expect(kept, ['apex', 'classic']);
      expect(AnalyticsLogger.instance.recent('theme', 'guide'), hasLength(2));

      // Apex's tour as some earlier build said it: told again.
      final guided = jsonDecode(
        PrefsService.getString(PrefsKeys.themeGuided, '{}'),
      ) as Map<String, Object?>;
      PrefsService.setString(
        PrefsKeys.themeGuided,
        jsonEncode({...guided, 'apex': 'an older tour'}),
      );
      trial.start('classic', source: 'test');
      trial.keep();
      trial.start('apex', source: 'test');
      trial.keep();
      await tester.pump();
      expect(c.read(themeGuideProvider)?.theme, 'apex');

      // Settings → Display replays it on demand, however often.
      c.read(themeGuideProvider.notifier).close();
      c.read(themeGuideProvider.notifier).replay();
      expect(c.read(themeGuideProvider)?.theme, 'apex');
    },
  );

  group('the guide is a tour of the theme', () {
    test('Apex after Classic: its essentials in order, what moved marked', () {
      expect(tourFor(themeById('apex'), before: classicTheme.host), const [
        GuideLine(
          'Swipe in from the right edge, or tap its handle: quick controls, Wi-Fi, Bluetooth, brightness',
          moved: true,
        ),
        GuideLine('Swipe up from the bottom, or APPS: your apps', moved: true),
        GuideLine('Swipe the right panel: battery, performance, today'),
        GuideLine('Mode: on the badge; change it on the handlebar'),
        GuideLine('Shortcut key: choose it in Settings → General'),
      ]);
    });

    test('Classic: the same essentials, and nothing marked with nothing to compare', () {
      expect(tourFor(classicTheme), classicTour);
      expect(tourFor(classicTheme, before: classicTheme.host), classicTour);
    });

    test("Classic after its quick controls left the right edge: the pull is marked moved, and no handle is named", () {
      final lines = tourFor(classicTheme, before: ThemeMoved.classicBefore);
      expect(lines, [
        GuideLine(classicTour.first.text, moved: true),
        ...classicTour.skip(1),
      ]);
      expect(
        lines.map((l) => l.text).join(' '),
        allOf(
          isNot(matches(RegExp(r'\bhandle\b'))),
          isNot(contains('right edge')),
        ),
      );
    });

    test('a theme with no tour gets what core places; a long one stops at six, keeping what moved', () {
      expect(tourFor(const BottomStripTheme()).map((l) => l.text), [
        'Status bar: along the bottom, with the clock, Apps and Settings',
        hintFor(HostChange.quickControls, const BottomStripTheme().host),
        'Swipe up from the bottom: your apps',
      ]);
      for (final t in [
        ...themeRegistry,
        const BottomStripTheme(),
        const TopRightPullTheme(),
        const RightEdgeTheme(),
      ]) {
        for (final b in [
          ...themeRegistry,
          const BottomStripTheme(),
          const TopRightPullTheme(),
          const RightEdgeTheme(),
        ]) {
          final lines = tourFor(t, before: b.host);
          expect(
            lines.length,
            lessThanOrEqualTo(ThemeGuide.most),
            reason: '${b.id} → ${t.id}',
          );
          expect(
            lines.where((l) => l.moved).length,
            t.host.changesFrom(b.host).length,
            reason: '${b.id} → ${t.id}',
          );
        }
      }
    });
  });

  testWidgets('Settings → General replays the tour on Classic as on Apex', (
    tester,
  ) async {
    await prefs({
      PrefsKeys.themeSeen: 'classic,apex',
      PrefsKeys.whatsNewSeen: appVersion,
    });
    final c = await boot(tester);
    c.read(settingsScreenOpenProvider.notifier).open();
    c.read(settingsSectionProvider.notifier).set(SettingsSection.general);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    final row = find.byKey(const ValueKey('theme-guide-replay'));
    await tester.ensureVisible(row);
    await tester.pump();
    expect(
      find.descendant(of: row, matching: find.text('Dashboard tour')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row,
        matching: find.text('Where things are on Classic.'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.descendant(of: row, matching: find.text('Replay')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(AnalyticsLogger.instance.recent('theme', 'guide'), isNotEmpty);
    expect(c.read(themeGuideProvider)?.lines, classicTour);
    expect(find.text('Where things are on Classic'), findsOneWidget);
    for (final (i, l) in classicTour.indexed) {
      expect(
        tester.widget<Text>(find.byKey(ValueKey('theme-guide-line-$i'))).data,
        l.text,
      );
    }
    expect(find.byKey(const ValueKey('theme-guide-moved-0')), findsNothing);
  });

  testWidgets(
    'after Keep, the guide tours the theme, marks what moved, and Got it closes it',
    (tester) async {
      await prefs({
        PrefsKeys.themeSeen: 'classic,apex',
        PrefsKeys.whatsNewSeen: appVersion,
      });
      final c = await boot(tester);
      c.read(themeTrialProvider.notifier).start('apex', source: 'test');
      c.read(themeTrialProvider.notifier).keep();
      await tester.pump();
      final guide = c.read(themeGuideProvider)!;
      expect(
        guide.lines,
        tourFor(themeById('apex'), before: classicTheme.host),
      );
      expect(find.byKey(const ValueKey('theme-guide')), findsOneWidget);
      for (final (i, line) in guide.lines.indexed) {
        expect(
          find.byKey(ValueKey('theme-guide-moved-$i')),
          line.moved ? findsOneWidget : findsNothing,
          reason: line.text,
        );
      }
      await tester.tap(find.byKey(const ValueKey('theme-guide-done')));
      await tester.pump();
      expect(c.read(themeGuideProvider), isNull);
      expect(AnalyticsLogger.instance.recent('theme', 'guide').single['data'], {
        'theme': 'apex',
        'changes': [
          for (final change in hostChanges('classic', 'apex')) change.name,
        ],
        'replay': false,
      });
    },
  );

  test('the guide for a theme whose choices match says nothing', () {
    expect(const HostChoices().changesFrom(const HostChoices()), isEmpty);
  });

  group('only selectable themes are offered', () {
    // Every other theme seen: these are about Apex's catalogue entry.
    final seenButApex = [
      for (final t in themeRegistry)
        if (t.id != 'apex') t.id,
    ].join(',');
    const apexBeta = [
      {'id': 'apex', 'name': 'Apex', 'channel': 'beta', 'minOpenDash': 40001},
    ];

    testWidgets(
      'a beta theme is not offered to a stable rider; it is once they join beta',
      (tester) async {
        await prefs({
          PrefsKeys.usagePingCounted: true,
          PrefsKeys.whatsNewSeen: appVersion,
          PrefsKeys.themeSeen: seenButApex,
        });
        final c = await boot(tester, themes: apexBeta);
        await tester.pump(const Duration(seconds: 1));
        expect(c.read(themeOfferProvider), isNull);
        expect(card, findsNothing);
        c.read(otaProvider.notifier).setBeta(true);
        await tester.pump(const Duration(seconds: 1));
        expect(c.read(themeOfferProvider), 'apex');
        expect(card, findsOneWidget);
      },
    );

    testWidgets('a withdrawn theme is not offered', (tester) async {
      await prefs({
        PrefsKeys.usagePingCounted: true,
        PrefsKeys.whatsNewSeen: appVersion,
        PrefsKeys.themeSeen: seenButApex,
      });
      final c = await boot(
        tester,
        themes: const [
          {'id': 'apex', 'name': 'Apex', 'withdrawn': true},
        ],
      );
      await tester.pump(const Duration(seconds: 1));
      expect(c.read(themeOfferProvider), isNull);
    });

    testWidgets('the current theme is never offered, beta or not', (
      tester,
    ) async {
      await prefs({
        PrefsKeys.usagePingCounted: true,
        PrefsKeys.whatsNewSeen: appVersion,
        PrefsKeys.themeSeen: seenButApex,
        PrefsKeys.updateBeta: true,
        PrefsKeys.themeChoice: jsonEncode(
          ThemeChoice.defaultsFor(themeById('apex')).toJson(),
        ),
      });
      final c = await boot(tester, themes: apexBeta);
      await tester.pump(const Duration(seconds: 1));
      expect(c.read(storedThemeIdProvider), 'apex');
      expect(c.read(themeOfferProvider), isNull);
      c.read(otaProvider.notifier).setBeta(false);
      await tester.pump(const Duration(seconds: 1));
      expect(c.read(themeOfferProvider), isNull);
    });
  });
}
