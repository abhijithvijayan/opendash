import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/widgets/overlays/qr_card_dialog.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/greeting_state.dart';
import 'package:opendash/state/notices_state.dart';
import 'package:opendash/state/official_build.dart';
import 'package:opendash/state/flagged_prompt.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/outside_apps.dart';
import 'package:opendash/state/remove_apps.dart';
import 'package:opendash/services/platform_service.dart' show InstalledApp;
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/prompt_turn.dart';
import 'package:opendash/state/qr_card.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/accepted_terms.dart';

/// A notice from the signed catalogue: up only at a calm stop in Park, on
/// its turn, one per stop, under every safety layer.
void main() {
  Finder k(String id) => find.byKey(ValueKey(id));
  final card = k('notice-card');

  const once = {'id': 'news', 'kind': 'info', 'title': 'New in OpenDash', 'body': 'Something to read.'};
  const fix = {
    'id': 'lock-bug',
    'kind': 'update',
    'title': 'Update OpenDash: lock screen fix',
    'body': 'This version can leave the lock screen stuck.',
    'action': {'type': 'update', 'label': 'Open Updates'},
    'repeat': 'untilVersion',
    'fixedIn': '9.0.0',
  };
  const link = {
    'id': 'donate',
    'kind': 'support',
    'title': 'Help keep OpenDash going',
    'body': 'A donation pays for test hardware.',
    'action': {'type': 'link', 'label': 'Donate', 'url': 'https://example.org/donate?ref=dash'},
  };

  String catalogWith(List<Map<String, Object?>> notices, {List<Map<String, Object?>>? flagged}) {
    final doc = jsonDecode(File('test/fixtures/catalog/bundled.json').readAsStringSync()) as Map<String, Object?>;
    return jsonEncode({...doc, 'notices': notices, 'flagged': ?flagged});
  }

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
    TrustedClock.resetForTest();
  });
  tearDown(PrefsService.resetForTest);

  Future<ProviderContainer> start(WidgetTester tester, List<Map<String, Object?>> notices,
      {bool unlock = true, MockPlatformService? platform, List<Map<String, Object?>>? flagged, List<Override> extra = const []}) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServiceProvider.overrideWithValue(platform ?? MockPlatformService()),
        bundledCatalogProvider.overrideWithValue(catalogWith(notices, flagged: flagged)),
        ...extra,
      ],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    if (unlock) {
      c.read(vehicleProvider.notifier)
        ..setLocked(false)
        ..setVehicleState(VehicleState.parked);
      await tester.pump(GreetingNotifier.showFor + const Duration(seconds: 1));
    }
    return c;
  }

  Future<void> leaveAndPark(WidgetTester tester, ProviderContainer c) async {
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
    await tester.pump(const Duration(seconds: 2));
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 2));
  }

  List<Map<String, Object?>> log(String evt) => [
        for (final e in AnalyticsLogger.instance.recent('notices', evt)) (e['data'] as Map).cast<String, Object?>(),
      ];

  testWidgets('nothing in the catalogue: nothing shown', (tester) async {
    final c = await start(tester, const []);
    expect(card, findsNothing);
    expect(c.read(promptTurnProvider), isNot(DashPrompt.notice));
  });

  testWidgets('parked and unlocked: the card, who it is from, its words, its buttons; logged by id only', (tester) async {
    await start(tester, const [fix]);
    expect(card, findsOneWidget);
    expect(find.text('Update OpenDash: lock screen fix'), findsOneWidget);
    expect(find.text('From the OpenDash project · Update'), findsOneWidget);
    expect(k('notice-dismiss'), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget, reason: 'it comes back: not "Got it"');
    expect(find.text('Open Updates'), findsOneWidget);
    expect(tester.getSize(k('notice-action')).height, greaterThanOrEqualTo(DashTouch.control));
    expect(tester.getSize(k('notice-action')).width, greaterThanOrEqualTo(DashTouch.min));
    expect(log('shown'), [{'id': 'lock-bug', 'surface': 'dash'}]);
    await tester.pump(const Duration(seconds: 30));
    expect(log('shown'), hasLength(1), reason: 'once each time it comes up');
  });

  testWidgets('never while locked', (tester) async {
    final c = await start(tester, const [once], unlock: false);
    c.read(vehicleProvider.notifier).setLocked(true);
    await tester.pump(const Duration(seconds: 2));
    expect(card, findsNothing);
    expect(c.read(noticeWantedProvider), isNull);
  });

  testWidgets('not in READY, not on the move: it waits for Park', (tester) async {
    final c = await start(tester, const [once]);
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
    await tester.pump(const Duration(seconds: 2));
    expect(card, findsNothing);
    c.read(vehicleProvider.notifier)
      ..setSideStand(false)
      ..setSpeed(25);
    await tester.pump(const Duration(seconds: 2));
    expect(card, findsNothing);
    c.read(vehicleProvider.notifier).setSpeed(0);
    await tester.pump(const Duration(seconds: 5));
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 2));
    expect(card, findsOneWidget);
  });

  testWidgets('not while our own screen is behind another app', (tester) async {
    final c = await start(tester, const [once]);
    c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
    await tester.pump();
    expect(c.read(noticeWantedProvider), isNull);
    c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
    await tester.pump();
    expect(card, findsOneWidget);
  });

  testWidgets('a safety alert takes the screen: the card goes and the banner is up', (tester) async {
    final c = await start(tester, const [once]);
    expect(card, findsOneWidget);
    c.read(vehicleProvider.notifier)
      ..setFault(true)
      ..setFaultCode('P0A1F');
    await tester.pump(const Duration(seconds: 1));
    expect(card, findsNothing);
    expect(k('alert-banner'), findsOneWidget);
  });

  testWidgets('not over a page the rider opened, and not over a prompt ahead of it', (tester) async {
    final c = await start(tester, const [once]);
    c.read(settingsScreenOpenProvider.notifier).open();
    await tester.pump(const Duration(seconds: 1));
    expect(card, findsNothing);
    c.read(settingsScreenOpenProvider.notifier).close();
    await tester.pump(const Duration(seconds: 1));
    expect(card, findsOneWidget);
  });

  testWidgets('waits behind the terms', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    final c = await start(tester, const [once]);
    expect(c.read(promptTurnProvider), DashPrompt.terms);
    expect(card, findsNothing);
    expect(c.read(noticeWantedProvider)?.id, 'news', reason: 'owed, on its turn later');
  });

  testWidgets('Got it on a once notice: gone for good, kept on the head unit', (tester) async {
    final c = await start(tester, const [once]);
    await tester.tap(k('notice-dismiss'));
    await tester.pump();
    expect(card, findsNothing);
    expect(log('dismissed'), [{'id': 'news', 'surface': 'dash'}]);
    expect(jsonDecode(PrefsService.getString(PrefsKeys.noticesSeen, '[]')), ['news']);
    await leaveAndPark(tester, c);
    expect(card, findsNothing);
  });

  testWidgets('untilVersion: Later puts it away for this stop; it is back at the next Park', (tester) async {
    final c = await start(tester, const [fix]);
    await tester.tap(k('notice-dismiss'));
    await tester.pump();
    expect(card, findsNothing);
    await tester.pump(const Duration(minutes: 2));
    expect(card, findsNothing, reason: 'not again in the same stop');
    await leaveAndPark(tester, c);
    expect(card, findsOneWidget);
    expect(PrefsService.getString(PrefsKeys.noticesSeen, '[]'), '[]');
  });

  testWidgets('one per stop, the most important first; the next waits for the next Park', (tester) async {
    final c = await start(tester, const [once, link, fix]);
    expect(find.text('Update OpenDash: lock screen fix'), findsOneWidget);
    await tester.tap(k('notice-dismiss'));
    await tester.pump(const Duration(seconds: 2));
    expect(card, findsNothing);
    await leaveAndPark(tester, c);
    expect(find.text('Update OpenDash: lock screen fix'), findsOneWidget, reason: 'untilVersion, back again');
    await tester.tap(k('notice-dismiss'));
    await tester.pump();
    await leaveAndPark(tester, c);
    // Still first: it repeats until fixed.
    expect(find.text('Update OpenDash: lock screen fix'), findsOneWidget);
  });

  testWidgets('the update action opens OpenDash\'s own Updates and looks for one', (tester) async {
    final c = await start(tester, const [fix]);
    await tester.tap(k('notice-action'));
    await tester.pump();
    expect(c.read(otaScreenOpenProvider), isTrue);
    expect(log('action'), [{'id': 'lock-bug', 'type': 'update', 'surface': 'dash'}]);
    expect(AnalyticsLogger.instance.recent('selfupdate', 'check'), isNotEmpty);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a link opens as a QR code; neither the address nor the text reaches the log', (tester) async {
    final c = await start(tester, const [link]);
    await tester.tap(k('notice-action'));
    await tester.pump();
    final qr = c.read(qrCardProvider)!;
    expect(qr.url, 'https://example.org/donate?ref=dash');
    expect(qr.title, 'Help keep OpenDash going');
    expect(qr.shown, 'example.org/donate');
    expect(card, findsNothing);
    expect(log('action'), [{'id': 'donate', 'type': 'link', 'surface': 'dash'}]);
    final all = jsonEncode(AnalyticsLogger.instance.recentDump().toList());
    expect(all, isNot(contains('example.org')));
    expect(all, isNot(contains('Help keep')));
    expect(all, isNot(contains('test hardware')));
  });

  testWidgets('a qr: the code on the card with its caption; a link button to the same address is left off', (tester) async {
    const url = 'https://example.org/new-board';
    await start(tester, const [
      {
        'id': 'board',
        'kind': 'info',
        'title': 'A new hardware project',
        'body': 'Something to buy.',
        'action': {'type': 'link', 'label': 'Open', 'url': url},
        'qr': {'url': url, 'caption': 'Scan to see it'},
      },
    ]);
    expect(card, findsOneWidget);
    expect(k('notice-qr'), findsOneWidget);
    expect(find.text('Scan to see it'), findsOneWidget);
    final painter = (tester.widget<CustomPaint>(find.descendant(of: k('notice-qr'), matching: find.byType(CustomPaint))).painter as QrPainter);
    expect(painter.data, url);
    expect(tester.getSize(k('notice-qr')).width, greaterThanOrEqualTo(140));
    expect(k('notice-action'), findsNothing, reason: 'the code already is the link');
    expect(k('notice-dismiss'), findsOneWidget);
    expect(log('shown'), [{'id': 'board', 'surface': 'dash', 'qr': true}]);
    expect(jsonEncode(AnalyticsLogger.instance.recentDump().toList()), isNot(contains('example.org')));
  });

  testWidgets('a qr beside another action: both', (tester) async {
    await start(tester, [
      {...fix, 'qr': {'url': 'https://example.org/changes'}},
    ]);
    expect(k('notice-qr'), findsOneWidget);
    expect(find.text(kNoticeQrCaption), findsOneWidget);
    expect(k('notice-action'), findsOneWidget);
    expect(k('notice-dismiss'), findsOneWidget);
  });

  testWidgets('dates on a clock that cannot be trusted: not shown', (tester) async {
    TrustedClock.configure(firmwareBuildMs: DateTime.now().millisecondsSinceEpoch, elapsedRealtimeMs: 0);
    final c = await start(tester, const [{...once, 'from': '2020-01-01'}]);
    expect(card, findsNothing);
    expect(c.read(noticeWantedProvider), isNull);
  });

  testWidgets('aimed at a generation: never on a scooter not known yet (the mock)', (tester) async {
    await start(tester, const [{...once, 'generations': [1, 2, 3]}]);
    expect(card, findsNothing);
  });

  group('show and ifFlagged', () {
    const mod = {'id': 'test-mod', 'name': 'Test Mod', 'reason': 'Not from OpenDash.', 'packagePrefixes': ['org.example.testmod']};
    const modNotice = {
      'id': 'test-mod-here',
      'kind': 'warning',
      'title': 'Test Mod is on your scooter',
      'body': 'Remove it.',
      'ifFlagged': 'test-mod',
      'show': 'both',
      'action': {'type': 'review', 'label': 'Review'},
    };
    // The app's own removal card (flagged_prompt.dart) out of the way.
    final noPrompt = <Override>[flaggedPromptProvider.overrideWithBuild((ref, notifier) => const [])];
    MockPlatformService withMod() => MockPlatformService()..addLaunchable(const InstalledApp(package: 'org.example.testmod', label: 'Test Mod'));

    testWidgets('a phone notice never on the dash; a both notice is', (tester) async {
      await start(tester, [{...once, 'id': 'phone-only', 'show': 'phone', 'minVersion': '0.6.0-beta.7'}]);
      expect(card, findsNothing);
    });

    testWidgets('a both notice is shown here and, once answered, written for the companion', (tester) async {
      final p = MockPlatformService();
      await start(tester, const [{...once, 'show': 'both'}], platform: p);
      expect(card, findsOneWidget);
      await tester.tap(k('notice-dismiss'));
      await tester.pump(const Duration(seconds: 1));
      expect(jsonDecode(p.noticesHandled.last), {'v': 1, 'handled': ['news']});
      expect(log('dismissed').single, {'id': 'news', 'surface': 'dash'});
    });

    testWidgets('a dash-only notice answered is not written for the companion', (tester) async {
      final p = MockPlatformService();
      await start(tester, const [once], platform: p);
      await tester.tap(k('notice-dismiss'));
      await tester.pump(const Duration(seconds: 1));
      expect(p.noticesHandled.map(jsonDecode), everyElement({'v': 1, 'handled': <String>[]}));
    });

    testWidgets('one the companion handled is not asked here', (tester) async {
      final p = MockPlatformService()..noticesPending = jsonEncode({'v': 1, 'handled': ['news', 'Not An Id', 3]});
      final c = await start(tester, const [{...once, 'show': 'both'}], platform: p);
      await c.read(noticesProvider.notifier).takeCompanion();
      await tester.pump(const Duration(seconds: 1));
      expect(card, findsNothing);
      expect(p.noticesPending, isNull, reason: 'read once, then cleared');
      expect(log('imported').last, {'surface': 'phone', 'count': 1});
    });

    testWidgets('a critical one the companion says it handled is still asked here', (tester) async {
      final p = MockPlatformService()..noticesPending = jsonEncode({'v': 1, 'handled': ['news']});
      final c = await start(tester, [{...once, 'kind': 'critical', 'show': 'both'}], platform: p);
      await c.read(noticesProvider.notifier).takeCompanion();
      await tester.pump(const Duration(seconds: 1));
      expect(card, findsOneWidget);
      expect(c.read(noticesProvider).seen, isNot(contains('news')));
      expect(log('imported').last, {'surface': 'phone', 'count': 0, 'kept_critical': 1});
    });

    testWidgets('ifFlagged: not without the app', (tester) async {
      await start(tester, const [modNotice], flagged: const [mod]);
      expect(card, findsNothing);
    });

    testWidgets('ifFlagged with the app: shown; Review opens Review and remove with that app ticked', (tester) async {
      final c = await start(tester, const [modNotice], platform: withMod(), flagged: const [mod], extra: noPrompt);
      expect(card, findsOneWidget);
      expect(find.text('Review'), findsOneWidget);
      await tester.tap(k('notice-action'));
      await tester.pump(const Duration(seconds: 1));
      expect(c.read(appLauncherOpenProvider), isTrue);
      expect(c.read(removeAppsProvider).open, isTrue);
      expect(c.read(removeAppsProvider).selected, {'org.example.testmod'});
      expect(c.read(noticesProvider).seen, contains('test-mod-here'));
    });

    testWidgets('ifFlagged: handled while the app stays, forgotten once it goes, so it comes back with it', (tester) async {
      final p = withMod();
      final c = await start(tester, const [modNotice], platform: p, flagged: const [mod], extra: noPrompt);
      await tester.tap(k('notice-dismiss'));
      await tester.pump(const Duration(seconds: 1));
      await c.read(outsideAppsProvider.notifier).refresh();
      await leaveAndPark(tester, c);
      expect(card, findsNothing, reason: 'handled while the app is here');
      await p.requestUninstall('org.example.testmod');
      await tester.pump(const Duration(seconds: 1));
      await c.read(outsideAppsProvider.notifier).refresh();
      await tester.pump();
      expect(c.read(noticesProvider).seen, isNot(contains('test-mod-here')));
      expect(log('forgotten').single, {'id': 'test-mod-here', 'surface': 'dash', 'why': 'app_gone'});
      p.addLaunchable(const InstalledApp(package: 'org.example.testmod', label: 'Test Mod'));
      await c.read(outsideAppsProvider.notifier).refresh();
      await leaveAndPark(tester, c);
      expect(card, findsOneWidget, reason: 'the app came back');
    });

    testWidgets('a kept app does not bring its notice', (tester) async {
      final c = await start(tester, const [modNotice], platform: withMod(), flagged: const [mod], unlock: false);
      await c.read(outsideAppsProvider.notifier).refresh();
      c.read(keptAppsProvider.notifier).keep(c.read(outsideAppsProvider).warned.single);
      c.read(vehicleProvider.notifier)
        ..setLocked(false)
        ..setVehicleState(VehicleState.parked);
      await tester.pump(GreetingNotifier.showFor + const Duration(seconds: 1));
      expect(card, findsNothing);
    });
  
    // An unofficial build (catalogWithheldProvider) loses the app list and
    // the gallery, never what the catalogue tells riders: notices are how a
    // clone's riders are reached, and a flagged app is a safety matter.
    testWidgets('an unofficial build still gets notices and flagged-app warnings', (tester) async {
      final unofficial = <Override>[unofficialBuildProvider.overrideWith((ref) async => true)];
      var c = await start(tester, const [fix], extra: unofficial);
      expect(c.read(catalogWithheldProvider), isTrue);
      expect(card, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      c = await start(tester, const [modNotice], platform: withMod(), flagged: const [mod], extra: unofficial);
      expect(c.read(catalogWithheldProvider), isTrue);
      expect(c.read(flaggedPromptPendingProvider), contains('test-mod'));
    });

    testWidgets('the app\'s own removal card goes first: no second card for the same app', (tester) async {
      final c = await start(tester, const [modNotice], platform: withMod(), flagged: const [mod]);
      expect(c.read(flaggedPromptPendingProvider), contains('test-mod'));
      expect(card, findsNothing);
    });

    testWidgets('an answer to the app\'s own card, Keep it included, handles the notice', (tester) async {
      final c = await start(tester, const [modNotice], platform: withMod(), flagged: const [mod], extra: [
        flaggedPromptProvider.overrideWithBuild((ref, notifier) => const []),
        flaggedPromptAnsweredProvider.overrideWithValue(const {'test-mod'}),
      ]);
      await tester.pump(const Duration(seconds: 1));
      expect(card, findsNothing);
      expect(c.read(noticesProvider).seen, contains('test-mod-here'));
      expect(log('handled').single, {'id': 'test-mod-here', 'surface': 'dash', 'via': 'flagged_prompt'});
    });
});
}
