import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/release_notes.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/state/theme_offer.dart';
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/state/whats_new.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/stock.dart';
import '../support/accepted_terms.dart';
import '../themes/classic_layout_fixture.dart';

Future<ProviderContainer> boot(WidgetTester tester, {bool unlock = true, List<Map<String, Object?>>? themes}) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [if (themes != null) catalogThemesProvider.overrideWithValue(themes)],
    child: const OpenDashApp(),
  ));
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

final card = find.byKey(const ValueKey('whats-new-card'));
final list = find.byKey(const ValueKey('whats-new-list'));
final offerCard = find.byKey(const ValueKey('theme-offer-card'));
final chip = find.byKey(const ValueKey('whats-new-return'));

Map<String, Object?> last(String evt) => AnalyticsLogger.instance.recent('whats_new', evt).last['data']! as Map<String, Object?>;

int indexOf(String id) => notesFor(whatsNewVersion)!.items.indexWhere((n) => n.id == id);

/// The lines with somewhere to go here not yet visited.
int leftAfter(ProviderContainer c, Set<String> visited) =>
    notesFor(whatsNewVersion)!.items.where((n) => showMeLabel(n, c.read(showMeHereProvider)) != null && !visited.contains(n.id)).length;

Finder seenOn(String id) => find.descendant(of: find.byKey(ValueKey('whats-new-show-${indexOf(id)}')), matching: find.text('Seen'));

void main() {
  /// As at start: what's new decides before the theme offer does.
  Future<void> prefs(Map<String, Object> v) async {
    SharedPreferences.setMockInitialValues({...acceptedTerms, ...v});
    await PrefsService.init();
    final first = WhatsNew.firstStart();
    WhatsNew.decideSeen();
    ThemeOffer.decideSeen(firstStart: first);
  }

  setUp(() {
    whatsNewVersion = '0.4.0';
    AnalyticsLogger.instance.resetForTest();
  });
  tearDown(() {
    whatsNewVersion = appVersion;
    PrefsService.resetForTest();
  });

  test('an install that ran before has seen no notes; a fresh one has seen this version', () async {
    await prefs({PrefsKeys.usagePingCounted: true});
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), '0');
    await prefs({PrefsKeys.themeSeen: 'classic'});
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), '0');
    await prefs({});
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), whatsNewVersion);
    await prefs({PrefsKeys.whatsNewSeen: '0.3.9', PrefsKeys.usagePingCounted: true});
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), '0.3.9');
  });

  testWidgets('a fresh install gets no notes (nothing was updated), nor a theme card: it has seen every theme it ships with', (tester) async {
    await prefs({});
    await boot(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(card, findsNothing);
    expect(offerCard, findsNothing);
  });

  testWidgets('a version already seen gets no card', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: whatsNewVersion, PrefsKeys.usagePingCounted: true});
    await boot(tester);
    expect(card, findsNothing);
  });

  testWidgets('after an update: not locked, not on the move; at a stop once, in place of the theme card', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0.3.9', PrefsKeys.usagePingCounted: true});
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
    expect(card, findsNothing, reason: 'stopped in READY, the throttle live: no app news');
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 1));
    expect(card, findsOneWidget);
    expect(offerCard, findsNothing);
    expect(find.text('Updated to $whatsNewVersion'), findsOneWidget);
    expect(last('shown'), {'version': whatsNewVersion, 'via': 'card'});

    await tester.tap(find.byKey(const ValueKey('whats-new-dismiss')));
    await tester.pump();
    expect(card, findsNothing);
    expect(last('dismissed'), {'version': whatsNewVersion, 'via': 'card'});
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), whatsNewVersion);
    // The theme it carried is answered as the card's Not now would: the
    // dot on Settings → Display, and no second card.
    expect(AnalyticsLogger.instance.recent('theme', 'offered').single['data'], {'theme': 'apex', 'answer': 'not_now'});
    expect(c.read(themeDotProvider), isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(offerCard, findsNothing);
  });

  testWidgets('the list closes at a lock and the card comes back at the next stop', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester);
    await tester.tap(find.byKey(const ValueKey('whats-new-open')));
    await tester.pump();
    expect(list, findsOneWidget);
    expect(card, findsNothing);
    expect(last('shown'), {'version': whatsNewVersion, 'via': 'list'});

    c.read(vehicleProvider.notifier).setLocked(true);
    await tester.pump(const Duration(seconds: 1));
    expect(list, findsNothing);
    expect(c.read(whatsNewListProvider), isNull);
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), '0');

    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 6));
    expect(card, findsOneWidget);
  });

  testWidgets('riding off closes the list, and it is not lost', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester);
    c.read(whatsNewListProvider.notifier).open(via: 'about');
    await tester.pump();
    expect(list, findsOneWidget);
    c.read(vehicleProvider.notifier)
      ..setSideStand(false)
      ..setSpeed(15);
    await tester.pump(const Duration(seconds: 1));
    expect(list, findsNothing);
    expect(card, findsNothing);
    expect(c.read(whatsNewPendingProvider), isNotNull);
  });

  testWidgets('nothing is opened over the lock screen', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester, unlock: false);
    c.read(whatsNewListProvider.notifier).open(via: 'about');
    await tester.pump();
    expect(c.read(whatsNewListProvider), isNull);
    expect(list, findsNothing);
  });

  testWidgets('the themes line opens the Apex trial', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester);
    await tester.tap(find.byKey(const ValueKey('whats-new-open')));
    await tester.pump();
    final i = indexOf('themes');
    expect(find.descendant(of: find.byKey(ValueKey('whats-new-show-$i')), matching: find.text('Try Apex')), findsOneWidget);
    await tester.ensureVisible(find.byKey(ValueKey('whats-new-show-$i')));
    await tester.tap(find.byKey(ValueKey('whats-new-show-$i')));
    await tester.pump();
    expect(c.read(themeTrialProvider)?.to, 'apex');
    expect(list, findsNothing);
    expect(card, findsNothing);
    expect(chip, findsNothing, reason: 'not over the trial');
    expect(last('action'), {'version': whatsNewVersion, 'item': 'themes'});
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), '0', reason: 'a Show me is a detour, not a close');
    expect(AnalyticsLogger.instance.recent('theme', 'offered').single['data'], {'theme': 'apex', 'answer': 'try'});
    expect(AnalyticsLogger.instance.recent('theme', 'trial').last['data'], containsPair('source', 'whats_new'));

    // The trial ends: the way back is on the dash.
    c.read(themeTrialProvider.notifier).revert('go_back');
    await tester.pump();
    expect(chip, findsOneWidget);
    expect(card, findsNothing);
  });

  for (final (what, entry) in [
    ('beta, to a stable rider', {'id': 'apex', 'name': 'Apex', 'channel': 'beta', 'minOpenDash': 40001}),
    ('withdrawn', {'id': 'apex', 'name': 'Apex', 'withdrawn': true}),
    ('on a channel this build does not know', {'id': 'apex', 'name': 'Apex', 'channel': 'nightly'}),
  ]) {
    testWidgets('the themes line has no Try when the theme may not be picked: $what', (tester) async {
      await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
      final c = await boot(tester, themes: [entry]);
      final themes = notesFor(whatsNewVersion)!.items.firstWhere((n) => n.id == 'themes');
      expect(showMeLabel(themes, c.read(showMeHereProvider)), isNull);
      await tester.tap(find.byKey(const ValueKey('whats-new-open')));
      await tester.pump();
      expect(find.text('Try Apex'), findsNothing);
    });
  }

  testWidgets('each line wears its kind as a word, and the card counts them', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester);
    final items = notesFor(whatsNewVersion)!.items;
    int count(NoteKind k) => items.where((n) => n.kind == k).length;
    for (final k in NoteKind.values) {
      if (count(k) == 0) continue;
      expect(find.descendant(of: card, matching: find.text('${count(k)} ${k.word}')), findsOneWidget, reason: k.word);
    }
    c.read(whatsNewListProvider.notifier).open(via: 'about');
    await tester.pump();
    for (final (i, n) in items.indexed) {
      final tag = find.byKey(ValueKey('whats-new-kind-$i'));
      expect(find.descendant(of: tag, matching: find.text(n.kind.word)), findsOneWidget, reason: n.id);
    }
  });

  testWidgets('every line starts at the same x, whatever its kind, and each tag fits its word', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester);
    c.read(whatsNewListProvider.notifier).open(via: 'about');
    await tester.pump();
    final items = notesFor(whatsNewVersion)!.items;
    expect(items.map((n) => n.kind).toSet().length, greaterThan(1), reason: 'needs two kinds to compare');
    final starts = <double>{};
    final widths = <double>{};
    for (final (i, n) in items.indexed) {
      final tag = find.byKey(ValueKey('whats-new-kind-$i'));
      if (tag.evaluate().isEmpty) continue;
      widths.add(tester.getSize(tag).width);
      starts.add(tester.getTopLeft(find.byKey(ValueKey('whats-new-line-$i'))).dx);
      final word = find.descendant(of: tag, matching: find.text(n.kind.word));
      expect(tester.getSize(word).width, lessThanOrEqualTo(tester.getSize(tag).width - 20), reason: n.kind.word);
    }
    expect(widths, hasLength(1));
    expect(starts, hasLength(1));
  });

  testWidgets('what was seen outlives a restart: the way back, then the ticks', (tester) async {
    await prefs({
      PrefsKeys.whatsNewSeen: '0',
      PrefsKeys.usagePingCounted: true,
      PrefsKeys.whatsNewVisited: '$whatsNewVersion|connectivity',
    });
    await boot(tester);
    await tester.pump(const Duration(milliseconds: 600));
    expect(chip, findsOneWidget);
    expect(card, findsNothing);
    await tester.tap(chip);
    await tester.pump();
    expect(seenOn('connectivity'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('whats-new-close')));
    await tester.pump();
    expect(PrefsService.getString(PrefsKeys.whatsNewVisited, ''), '', reason: 'closed: nothing kept');
  });

  testWidgets('ticks kept for an older version are not shown against a newer one', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true, PrefsKeys.whatsNewVisited: '0.0.1|connectivity'});
    await boot(tester);
    await tester.pump(const Duration(milliseconds: 600));
    expect(chip, findsNothing);
    expect(card, findsOneWidget);
  });

  testWidgets('a Show me opens its place: Settings section, Diagnostics tab', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester);
    c.read(whatsNewListProvider.notifier).open(via: 'about');
    await tester.pump();
    await tester.ensureVisible(find.byKey(ValueKey('whats-new-show-${indexOf('connectivity')}')));
    await tester.tap(find.byKey(ValueKey('whats-new-show-${indexOf('connectivity')}')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(settingsScreenOpenProvider), isTrue);
    expect(c.read(settingsSectionProvider), SettingsSection.connectivity);
    expect(last('action'), {'version': whatsNewVersion, 'item': 'connectivity'});

    c.read(whatsNewListProvider.notifier).open(via: 'about');
    await tester.pump();
    await tester.ensureVisible(find.byKey(ValueKey('whats-new-show-${indexOf('true-range')}')));
    await tester.tap(find.byKey(ValueKey('whats-new-show-${indexOf('true-range')}')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(diagnosticsOpenProvider), isTrue);
    expect(c.read(diagTabProvider), DiagTab.battery);
  });

  testWidgets('a Show me is a detour: closing its place offers the way back, and the list keeps what was seen', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester);
    await tester.tap(find.byKey(const ValueKey('whats-new-open')));
    await tester.pump();
    expect(find.byKey(const ValueKey('whats-new-left')), findsNothing, reason: 'nothing seen yet: no count');
    await tester.ensureVisible(find.byKey(ValueKey('whats-new-show-${indexOf('connectivity')}')));
    await tester.tap(find.byKey(ValueKey('whats-new-show-${indexOf('connectivity')}')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(settingsScreenOpenProvider), isTrue);
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), '0');
    expect(c.read(whatsNewPendingProvider), isNotNull);
    expect(chip, findsNothing, reason: 'not over Settings');
    expect(card, findsNothing);

    c.read(settingsScreenOpenProvider.notifier).close();
    await tester.pump(const Duration(milliseconds: 600));
    expect(chip, findsOneWidget);
    expect(card, findsNothing, reason: 'the way back, not the card again');
    expect(find.descendant(of: chip, matching: find.text("Back to What's new · ${leftAfter(c, {'connectivity'})} to see")), findsOneWidget);

    await tester.tap(chip);
    await tester.pump();
    expect(list, findsOneWidget);
    expect(chip, findsNothing);
    expect(last('return'), {'version': whatsNewVersion, 'left': leftAfter(c, {'connectivity'})});
    expect(seenOn('connectivity'), findsOneWidget);
    expect(seenOn('true-range'), findsNothing);
    expect(tester.widget<Text>(find.byKey(const ValueKey('whats-new-left'))).data, '${leftAfter(c, {'connectivity'})} to see');

    // A second line: Diagnostics this time, and back again.
    await tester.ensureVisible(find.byKey(ValueKey('whats-new-show-${indexOf('true-range')}')));
    await tester.tap(find.byKey(ValueKey('whats-new-show-${indexOf('true-range')}')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(diagnosticsOpenProvider), isTrue);
    expect(chip, findsNothing);
    c.read(diagnosticsOpenProvider.notifier).close();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(chip);
    await tester.pump();
    expect(seenOn('connectivity'), findsOneWidget);
    expect(seenOn('true-range'), findsOneWidget);
    expect(last('return'), {'version': whatsNewVersion, 'left': leftAfter(c, {'connectivity', 'true-range'})});

    // Close: seen, and the way back goes with it.
    await tester.tap(find.byKey(const ValueKey('whats-new-close')));
    await tester.pump();
    expect(list, findsNothing);
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), whatsNewVersion);
    expect(last('dismissed'), {'version': whatsNewVersion, 'via': 'list'});
    await tester.pump(const Duration(seconds: 1));
    expect(chip, findsNothing);
    expect(card, findsNothing);
    expect(c.read(whatsNewVisitProvider), isNull);
  });

  Future<void> showTrip(WidgetTester tester, ProviderContainer c) async {
    c.read(whatsNewListProvider.notifier).open(via: 'card');
    await tester.pump();
    // The trip page is on the dash itself: the way back is there at once.
    await tester.ensureVisible(find.byKey(ValueKey('whats-new-show-${indexOf('trip')}')));
    await tester.tap(find.byKey(ValueKey('whats-new-show-${indexOf('trip')}')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(list, findsNothing);
    expect(chip, findsOneWidget);
  }

  testWidgets('the way back waits for a calm stop in PARK, not over the lock screen, and is offered at two stops at most', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester);
    await showTrip(tester, c);

    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
    await tester.pump(const Duration(seconds: 1));
    expect(chip, findsNothing, reason: 'READY: the throttle is live');
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 1));
    expect(chip, findsOneWidget, reason: 'the second stop');

    c.read(vehicleProvider.notifier).setLocked(true);
    await tester.pump(const Duration(seconds: 1));
    expect(chip, findsNothing);
    c.read(whatsNewListProvider.notifier).reopen();
    await tester.pump();
    expect(list, findsNothing, reason: 'nothing over the lock screen');
    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 6));
    expect(chip, findsNothing, reason: 'a third stop: it has asked enough');
    expect(card, findsNothing);
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), '0');
    expect(PrefsService.getString(PrefsKeys.whatsNewVisited, ''), '$whatsNewVersion|trip|${WhatsNewVisits.stopCap}');

    // The list still knows what was opened, from Settings → About.
    c.read(whatsNewListProvider.notifier).open(via: 'about');
    await tester.pump();
    expect(find.byKey(const ValueKey('whats-new-left')), findsOneWidget);
  });

  testWidgets('one ride ends the way back, and a new Show me brings it again', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester);
    await showTrip(tester, c);

    c.read(vehicleProvider.notifier)
      ..setVehicleState(VehicleState.ready)
      ..setSideStand(false)
      ..setSpeed(20);
    await tester.pump(const Duration(seconds: 1));
    expect(chip, findsNothing);
    c.read(vehicleProvider.notifier)
      ..setSpeed(0)
      ..setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 1));
    expect(chip, findsNothing, reason: 'one ride is enough');
    expect(c.read(whatsNewPendingProvider), isNotNull, reason: 'the notes are not closed by it');

    await showTrip(tester, c);
  });

  testWidgets('a line for something this scooter lacks is left out: DIY mode on MoveOS 4', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester);
    final v = c.read(vehicleProvider.notifier);
    final items = notesFor(whatsNewVersion)!.items;
    final myMode = items.singleWhere((n) => n.id == 'my-mode').text;
    final improved = items.where((n) => n.kind == NoteKind.improved).length;

    v.software.value = stockIdentity('gen1-moveos4-4.6.14');
    await tester.pump();
    expect(find.descendant(of: card, matching: find.text('${improved - 1} IMPROVED')), findsOneWidget);
    c.read(whatsNewListProvider.notifier).open(via: 'about');
    await tester.pump();
    expect(find.text(myMode), findsNothing);
    expect(find.byKey(ValueKey('whats-new-line-${items.length - 1}')), findsNothing, reason: 'one line fewer');

    v.software.value = stockIdentity('gen1-moveos5-5.0.2');
    await tester.pump();
    expect(find.text(myMode), findsOneWidget);
    expect(find.byKey(ValueKey('whats-new-line-${items.length - 1}')), findsOneWidget);
  });

  testWidgets('Settings → About has a row that opens the same list, and Close keeps it seen', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: whatsNewVersion, PrefsKeys.themeSeen: 'classic,apex'});
    final c = await boot(tester);
    c.read(settingsScreenOpenProvider.notifier).open();
    await tester.pump(const Duration(milliseconds: 600));
    c.read(settingsSectionProvider.notifier).set(SettingsSection.help);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    final row = find.byKey(const ValueKey('about-whats-new'));
    expect(find.descendant(of: row, matching: find.text(whatsNewTitle(notesFor(whatsNewVersion)!))), findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pump();
    await tester.tap(row);
    await tester.pump();
    expect(list, findsOneWidget);
    expect(last('shown'), {'version': whatsNewVersion, 'via': 'about'});
    await tester.tap(find.byKey(const ValueKey('whats-new-close')));
    await tester.pump();
    expect(list, findsNothing);
    expect(c.read(settingsScreenOpenProvider), isTrue);
    expect(last('dismissed'), {'version': whatsNewVersion, 'via': 'list'});
    expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), whatsNewVersion);
  });

  testWidgets('an update with no new notes still gets the theme card', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: whatsNewVersion, PrefsKeys.usagePingCounted: true});
    await boot(tester);
    expect(card, findsNothing);
    expect(offerCard, findsOneWidget);
  });

  testWidgets('the trip line on the trip page already: the panel stays put', (tester) async {
    await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
    final c = await boot(tester);
    c.read(widgetPageProvider.notifier).set(2);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    AnalyticsLogger.instance.resetForTest();
    c.read(whatsNewListProvider.notifier).open(via: 'card');
    await tester.pump();
    await tester.ensureVisible(find.byKey(ValueKey('whats-new-show-${indexOf('trip')}')));
    await tester.tap(find.byKey(ValueKey('whats-new-show-${indexOf('trip')}')));
    await tester.pump(const Duration(seconds: 1));
    expect(c.read(widgetPageProvider), 2);
    expect(find.byKey(const ValueKey('trip-this-ride')).hitTestable(), findsOneWidget);
    expect(AnalyticsLogger.instance.recent('ui', 'swipe').where((e) => (e['data'] as Map)['target'] == 'widget-panel'), isEmpty);
  });

  group('the quick controls line', () {
    final shade = find.byKey(const ValueKey('quick-shade'));

    testWidgets('Show me pulls the shade down at a stop, and closing it offers the way back', (tester) async {
      await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
      final c = await boot(tester);
      c.read(whatsNewListProvider.notifier).open(via: 'card');
      await tester.pump();
      await tester.ensureVisible(find.byKey(ValueKey('whats-new-show-${indexOf('quick-controls')}')));
      await tester.tap(find.byKey(ValueKey('whats-new-show-${indexOf('quick-controls')}')));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.read(controlPanelOpenProvider), isTrue);
      expect(shade.hitTestable(), findsOneWidget);
      expect(c.read(settingsScreenOpenProvider), isFalse, reason: 'the shade, not Settings');
      expect(list, findsNothing);
      expect(chip, findsNothing, reason: 'not over the open shade');
      expect(last('action'), {'version': whatsNewVersion, 'item': 'quick-controls'});

      c.read(controlPanelOpenProvider.notifier).close();
      await tester.pump(const Duration(milliseconds: 600));
      expect(chip, findsOneWidget);
      await tester.tap(chip);
      await tester.pump();
      expect(seenOn('quick-controls'), findsOneWidget);
    });

    testWidgets('never on the move, never over the lock screen', (tester) async {
      await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true});
      final c = await boot(tester);
      final line = notesFor(whatsNewVersion)!.items.singleWhere((n) => n.id == 'quick-controls');
      final list = c.read(whatsNewListProvider.notifier);

      list.open(via: 'card');
      c.read(vehicleProvider.notifier)
        ..setSideStand(false)
        ..setSpeed(20);
      await tester.pump(const Duration(seconds: 1));
      list.act(line);
      await tester.pump();
      expect(c.read(controlPanelOpenProvider), isFalse);

      c.read(vehicleProvider.notifier).setSpeed(0);
      await tester.pump(const Duration(seconds: 2));
      list.open(via: 'card');
      c.read(vehicleProvider.notifier).setLocked(true);
      await tester.pump(const Duration(seconds: 1));
      list.act(line);
      await tester.pump();
      expect(c.read(controlPanelOpenProvider), isFalse);
    });
  });

  group("Classic's way back sits in the slot under the trunk", () {
    Rect design(WidgetTester tester, Finder f) {
      final canvas = tester.getRect(find.byWidgetPredicate((w) => w is SizedBox && w.width == 1280 && w.height == 768).first);
      final s = canvas.height / 768;
      final r = tester.getRect(f);
      return Rect.fromLTRB((r.left - canvas.left) / s, (r.top - canvas.top) / s, (r.right - canvas.left) / s, (r.bottom - canvas.top) / s);
    }

    Future<ProviderContainer> visited(WidgetTester tester) async {
      await prefs({PrefsKeys.whatsNewSeen: '0', PrefsKeys.usagePingCounted: true, PrefsKeys.whatsNewVisited: '$whatsNewVersion|connectivity'});
      final c = await boot(tester);
      await tester.pump(const Duration(milliseconds: 600));
      return c;
    }

    testWidgets("in place of the way back to CarPlay, which comes back once the list is closed", (tester) async {
      final c = await visited(tester);
      c.read(projectionResumeProvider.notifier).offer(appCatalog.firstWhere((a) => a.id == 'carplay'));
      await tester.pump(const Duration(milliseconds: 600));
      final projection = find.byKey(const ValueKey('resume-projection'));
      expect(chip, findsOneWidget);
      expect(projection, findsNothing, reason: 'the slot is taken');
      final at = design(tester, chip);
      expect(at.topLeft, const Offset(ClassicLayout.leftColumn, ClassicLayout.resumeTop));
      expect(at.top, greaterThanOrEqualTo(design(tester, find.byKey(const ValueKey('dash-trunk'))).bottom));

      await tester.tap(chip);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('whats-new-close')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(chip, findsNothing);
      expect(projection, findsOneWidget);
    });

    testWidgets('at the top of the dash while the nav bar is up over the slot', (tester) async {
      final c = await visited(tester);
      c.read(vehicleProvider.notifier).setNavDirection('Turn right onto Mahatma Gandhi Road', distance: '350 m');
      c.read(projectionResumeProvider.notifier).offer(appCatalog.firstWhere((a) => a.id == 'carplay'));
      await tester.pump(const Duration(milliseconds: 600));
      final at = design(tester, chip);
      expect(at.bottom, lessThanOrEqualTo(design(tester, find.byKey(const ValueKey('nav-bar'))).top));
      expect(at.center.dx, closeTo(640, 1));
      expect(find.byKey(const ValueKey('resume-projection')), findsOneWidget, reason: 'its slot is free');
    });
  });
}
