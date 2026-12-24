import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/release_notes.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/gallery_state.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/island_guide.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/qr_card.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/whats_new.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../conformance/support.dart' show loadDashFonts;
import '../support/accepted_terms.dart';

/// Riders coming from 0.4 or 0.5 to the release before 0.6 stable, or
/// later: a page per change in place of one update's short list.
void main() {
  setUpAll(loadDashFonts);
  setUp(AnalyticsLogger.instance.resetForTest);
  tearDown(() {
    whatsNewVersion = appVersion;
    PrefsService.resetForTest();
  });

  group('who gets the guide', () {
    test('a rider from 0.4, 0.5 or before any notes, on the release that carries it or later', () {
      for (final seen in ['0', '0.4.0', '0.5.0', '0.5.0-beta.8']) {
        for (final version in [upgradeGuideFirst, '0.6.0', '0.6.1', '0.6.3', '0.6.4']) {
          expect(upgradeGuideFor(seen, version), upgradeGuide, reason: '$seen → $version');
        }
      }
    });

    test('not a rider who already had a 0.6 beta, and not the betas that came before the guide', () {
      expect(upgradeGuideFor('0.6.0-beta.1', '0.6.0'), isNull);
      expect(upgradeGuideFor('0.6.0-beta.8', upgradeGuideFirst), isNull);
      expect(upgradeGuideFor('0.5.0', '0.6.0-beta.8'), isNull, reason: 'beta.8 keeps its own notes');
      // A 0.6 rider gets 0.6.3's own notes, not the guide again.
      expect(upgradeGuideFor('0.6.0', '0.6.3'), isNull);
      expect(upgradeGuideFor('0.6.2', '0.6.3'), isNull);
      expect(upgradeGuideFor('0.6.3', '0.6.4'), isNull);
    });

    test('every page has a title for a 7-inch screen and two lines under it', () {
      expect(upgradeGuide.guide, isTrue);
      expect(upgradeGuide.items.length, inInclusiveRange(6, 12));
      for (final n in upgradeGuide.items) {
        expect(n.text.length, lessThanOrEqualTo(34), reason: n.id);
        expect(n.detail, isNotNull, reason: n.id);
        expect(n.detail!.length, lessThanOrEqualTo(170), reason: n.id);
      }
      expect({for (final n in upgradeGuide.items) n.id}.length, upgradeGuide.items.length, reason: 'ids are unique');
    });
  });

  Future<ProviderContainer> boot(WidgetTester tester, {required String seen}) async {
    whatsNewVersion = upgradeGuideFirst;
    SharedPreferences.setMockInitialValues({...acceptedTerms, PrefsKeys.whatsNewSeen: seen, PrefsKeys.usagePingCounted: true});
    await PrefsService.init();
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 3));
    c.read(vehicleProvider.notifier)
      ..setLocked(false)
      ..setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 6));
    return c;
  }

  Finder k(String key) => find.byKey(ValueKey(key));
  String text(WidgetTester t, String key) => t.widget<Text>(k(key)).data!;

  // A 0.4 rider was told "since 0.5" (upgrade from 0.4.0 on api29_test, 2026-12-12).
  testWidgets('from 0.4 the guide says since 0.4', (tester) async {
    final c = await boot(tester, seen: '0.4.0');
    expect(c.read(whatsNewPendingProvider), upgradeGuide);
    expect(text(tester, 'whats-new-title'), "What's changed since 0.4");
  });

  testWidgets('from 0.5: the card, then a page at a time with Next, Back and Done', (tester) async {
    final c = await boot(tester, seen: '0.5.0');
    expect(c.read(whatsNewPendingProvider), upgradeGuide);
    expect(text(tester, 'whats-new-title'), "What's changed since 0.5");
    expect(c.read(islandGuideProvider), isNotNull, reason: 'the island page is shown on the island: its guide again');
    await tester.tap(k('whats-new-open'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('whats-new-guide'), findsOneWidget);
    expect(text(tester, 'whats-new-guide-page'), '1 of ${upgradeGuide.items.length}');
    expect(text(tester, 'whats-new-guide-title'), upgradeGuide.items.first.text);
    expect(k('whats-new-guide-back'), findsNothing, reason: 'nothing before the first page');
    await tester.tap(k('whats-new-guide-next'));
    await tester.pump();
    expect(text(tester, 'whats-new-guide-page'), '2 of ${upgradeGuide.items.length}');
    await tester.tap(k('whats-new-guide-back'));
    await tester.pump();
    expect(text(tester, 'whats-new-guide-page'), '1 of ${upgradeGuide.items.length}');
    for (var i = 1; i < upgradeGuide.items.length; i++) {
      await tester.tap(k('whats-new-guide-next'));
      await tester.pump();
    }
    expect(k('whats-new-guide-next'), findsNothing);
    await tester.tap(k('whats-new-guide-done'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('whats-new-guide'), findsNothing);
    expect(c.read(whatsNewPendingProvider), isNull, reason: 'seen');
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), upgradeGuideFirst);
  });

  testWidgets('a Show me goes there, and the way back returns to the same page', (tester) async {
    final c = await boot(tester, seen: '0.4.0');
    c.read(whatsNewListProvider.notifier).open(via: 'list');
    await tester.pump(const Duration(milliseconds: 600));
    final apps = upgradeGuide.items.indexWhere((n) => n.showMe == ShowMe.store);
    for (var i = 0; i < apps; i++) {
      await tester.tap(k('whats-new-guide-next'));
      await tester.pump();
    }
    await tester.tap(k('whats-new-show-$apps'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(appLauncherOpenProvider), isTrue);
    // On the Store itself: the guide used to open Apps on All (owner, 2026-12-22).
    expect(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('apps-store-')), findsWidgets);
    c.read(appLauncherOpenProvider.notifier).close();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Back to the guide'), findsOneWidget);
    await tester.tap(k('whats-new-return'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(text(tester, 'whats-new-guide-page'), '${apps + 1} of ${upgradeGuide.items.length}');
    expect(find.descendant(of: k('whats-new-show-$apps'), matching: find.text('Seen')), findsOneWidget);
  });

  testWidgets('Settings search: its Show me opens Settings with the cursor in the search box', (tester) async {
    final c = await boot(tester, seen: '0.5.0');
    c.read(whatsNewListProvider.notifier).open(via: 'list');
    await tester.pump(const Duration(milliseconds: 600));
    final i = upgradeGuide.items.indexWhere((n) => n.showMe == ShowMe.search);
    c.read(guidePageProvider.notifier).set(i);
    await tester.pump();
    await tester.tap(k('whats-new-show-$i'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(settingsScreenOpenProvider), isTrue);
    final field = tester.widget<EditableText>(find.descendant(of: k('settings-search-field'), matching: find.byType(EditableText)));
    expect(field.focusNode.hasFocus, isTrue);
    c.read(settingsScreenOpenProvider.notifier).close();
    await tester.pump(const Duration(seconds: 1));
  });

  // Lock has its page with the quick controls since 0.6.0, where it is.
  testWidgets('quick controls and Lock: its Show me opens the quick controls', (tester) async {
    final c = await boot(tester, seen: '0.5.0');
    c.read(whatsNewListProvider.notifier).open(via: 'list');
    await tester.pump(const Duration(milliseconds: 600));
    final i = upgradeGuide.items.indexWhere((n) => n.showMe == ShowMe.quickControls);
    c.read(guidePageProvider.notifier).set(i);
    await tester.pump();
    await tester.tap(k('whats-new-show-$i'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(controlPanelOpenProvider), isTrue);
  });

  // On a fresh 0.6 the only theme may be Classic: Themes still offers the
  // gallery, so the page always has its Show me.
  testWidgets('the themes page shows the Themes page, whatever is installed', (tester) async {
    final c = await boot(tester, seen: '0.5.0');
    c.read(whatsNewListProvider.notifier).open(via: 'list');
    await tester.pump(const Duration(milliseconds: 600));
    final i = upgradeGuide.items.indexWhere((n) => n.id == 'g-themes');
    c.read(guidePageProvider.notifier).set(i);
    await tester.pump();
    await tester.tap(find.byKey(ValueKey('whats-new-show-$i')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(themeLibraryOpenProvider), isTrue);
  });

  testWidgets('Diagnostics, updates and the phone app: each Show me opens on what its page says', (tester) async {
    final c = await boot(tester, seen: '0.5.0');
    for (final (show, key) in [(ShowMe.diagnostics, 'diag-overview'), (ShowMe.updates, 'opendash-card')]) {
      c.read(whatsNewListProvider.notifier).open(via: 'list');
      await tester.pump(const Duration(milliseconds: 600));
      final i = upgradeGuide.items.indexWhere((n) => n.showMe == show);
      c.read(guidePageProvider.notifier).set(i);
      await tester.pump();
      await tester.tap(k('whats-new-show-$i'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(k(key).hitTestable(), findsOneWidget, reason: '$show');
      c.read(diagnosticsOpenProvider.notifier).close();
      c.read(otaScreenOpenProvider.notifier).close();
      await tester.pump(const Duration(seconds: 1));
    }
    c.read(whatsNewListProvider.notifier).open(via: 'list');
    await tester.pump(const Duration(milliseconds: 600));
    final phone = upgradeGuide.items.indexWhere((n) => n.showMe == ShowMe.companion);
    c.read(guidePageProvider.notifier).set(phone);
    await tester.pump();
    await tester.tap(k('whats-new-show-$phone'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(qrCardProvider)?.id, 'companion');
  });

  // The guide has a page for the gallery; its card right after asked again
  // (upgrade from 0.4.0 on api29_test, 2026-12-16).
  testWidgets('closing or skipping the guide answers the gallery card, and its dot stays', (tester) async {
    final c = await boot(tester, seen: '0.4.0');
    PrefsService.setString(PrefsKeys.galleryBatch, 'paper,chrono');
    PrefsService.setBool(PrefsKeys.galleryDot, true);
    c
      ..invalidate(galleryOfferProvider)
      ..invalidate(galleryDotProvider);
    expect(c.read(galleryOfferProvider), ['paper', 'chrono']);
    c.read(whatsNewPendingProvider.notifier).dismiss();
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(galleryOfferProvider), isEmpty);
    expect(PrefsService.getString(PrefsKeys.galleryBatch, ''), '');
    expect(c.read(galleryDotProvider), isTrue);
  });

  testWidgets('Settings, General, Guides: the guide again, from its first page, for any rider', (tester) async {
    final c = await boot(tester, seen: upgradeGuideFirst);
    expect(c.read(whatsNewPendingProvider), isNull);
    c.read(guidePageProvider.notifier).set(4);
    c.read(whatsNewListProvider.notifier).openGuide();
    await tester.pump(const Duration(milliseconds: 600));
    expect(text(tester, 'whats-new-heading'), "What's new in 0.6");
    expect(text(tester, 'whats-new-guide-page'), '1 of ${upgradeGuide.items.length}');
    await tester.tap(k('whats-new-close'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('whats-new-guide'), findsNothing);
  });

  testWidgets('a rider who had a 0.6 beta gets the usual notes, not the guide', (tester) async {
    final c = await boot(tester, seen: '0.6.0-beta.8');
    expect(c.read(whatsNewPendingProvider)?.guide ?? false, isFalse);
  });
}
