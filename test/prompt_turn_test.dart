import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/prompt_turn.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One prompt at a time (`promptTurnProvider`). On the owner's scooter
/// (2026-12-01, a fresh install) the terms and "Set up OpenDash" were both
/// up after the first unlock, one over the other.
void main() {
  late MockPlatformService platform;
  Finder k(String id) => find.byKey(ValueKey(id));

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    platform = MockPlatformService()..defaultHome = false;
    AccessNotifier.debugAskAfterUnlock = true;
  });

  tearDown(() {
    AccessNotifier.debugAskAfterUnlock = false;
    PrefsService.resetForTest();
  });

  Future<ProviderContainer> unlockParked(WidgetTester tester, {List overrides = const []}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(platform), ...overrides],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    return c;
  }

  testWidgets('a fresh install: only the terms after the first unlock; once accepted, the set-up', (tester) async {
    final c = await unlockParked(tester);
    expect(k('terms-prompt'), findsOneWidget);
    expect(k('access-prompt'), findsNothing);
    expect(c.read(promptTurnProvider), DashPrompt.terms);
    expect(c.read(accessProvider).request, isNull, reason: 'not asked behind the terms');
    expect(AnalyticsLogger.instance.recent('access', 'ask'), isEmpty, reason: 'the log says only what was put to the rider');
    expect(PrefsService.getBool(PrefsKeys.accessWelcomed, false), isFalse);

    await tester.drag(k('terms-text'), const Offset(0, -3000));
    await tester.pump();
    await tester.tap(k('terms-accept'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    expect(k('terms-prompt'), findsNothing);
    expect(k('access-prompt'), findsOneWidget);
    expect(find.text('Set up OpenDash'), findsOneWidget);
    expect(c.read(promptTurnProvider), DashPrompt.access);
    expect(AnalyticsLogger.instance.recent('access', 'ask'), hasLength(1));
  });

  testWidgets('an access prompt asked for while the terms are up is not put up behind them, nor logged as asked', (tester) async {
    final c = await unlockParked(tester);
    await c.read(accessProvider.notifier).review();
    await tester.pump();
    expect(c.read(accessProvider).request, isNull);
    expect(k('access-prompt'), findsNothing);
    expect(AnalyticsLogger.instance.recent('access', 'ask'), isEmpty);
    expect(AnalyticsLogger.instance.recent('access', 'held'), hasLength(1));
  });

  testWidgets('the terms are drawn only on their turn', (tester) async {
    await unlockParked(tester, overrides: [promptTurnProvider.overrideWithValue(null)]);
    expect(k('terms-prompt'), findsNothing);
  });

  test('the order: terms, the set-up, what the scooter does, then the app\'s own cards', () {
    expect(DashPrompt.values, [
      DashPrompt.terms,
      DashPrompt.access,
      DashPrompt.uncheckedScooter,
      DashPrompt.firmwareChanged,
      DashPrompt.themeWithdrawn,
      DashPrompt.themeGuide,
      DashPrompt.flaggedApp,
      DashPrompt.storageWarning,
      DashPrompt.update,
      DashPrompt.notice,
      DashPrompt.whatsNew,
      DashPrompt.updateNudge,
      DashPrompt.welcomeTour,
      DashPrompt.themeOffer,
      DashPrompt.galleryOffer,
      DashPrompt.community,
      DashPrompt.themeRating,
      DashPrompt.themeMoved,
      DashPrompt.hint,
    ]);
  });

  test('the first that wants the screen has it; each answered brings up the next', () {
    final wanting = DashPrompt.values.toSet();
    final c = ProviderContainer(overrides: [promptWantsProvider.overrideWith((ref, p) => wanting.contains(p))]);
    addTearDown(c.dispose);
    for (final p in DashPrompt.values) {
      c.invalidate(promptWantsProvider);
      expect(c.read(promptTurnProvider), p);
      for (final q in DashPrompt.values) {
        expect(c.read(promptHeldProvider(q)), q.index > p.index, reason: '$q while $p is up');
      }
      wanting.remove(p);
    }
    c.invalidate(promptWantsProvider);
    expect(c.read(promptTurnProvider), isNull);
  });

  test('every prompt in the turn is drawn only on its turn', () {
    // Where each one is drawn, and what it reads to be up.
    const drawn = {
      DashPrompt.terms: ('lib/widgets/overlays/terms_prompt.dart', 'DashPrompt.terms'),
      DashPrompt.access: ('lib/widgets/overlays/access_prompt_overlay.dart', 'DashPrompt.access'),
      DashPrompt.uncheckedScooter: ('lib/widgets/overlays/unchecked_scooter_dialog.dart', 'DashPrompt.uncheckedScooter'),
      DashPrompt.firmwareChanged: ('lib/widgets/overlays/firmware_overlays.dart', 'DashPrompt.firmwareChanged'),
      DashPrompt.themeWithdrawn: ('lib/widgets/overlays/theme_offer_card.dart', 'DashPrompt.themeWithdrawn'),
      DashPrompt.themeGuide: ('lib/widgets/overlays/theme_offer_card.dart', 'themeGuideShownProvider'),
      DashPrompt.flaggedApp: ('lib/widgets/overlays/flagged_app_card.dart', 'flaggedCardShownProvider'),
      DashPrompt.storageWarning: ('lib/widgets/overlays/storage_warning_card.dart', 'storageWarningShownProvider'),
      DashPrompt.update: ('lib/widgets/overlays/update_card.dart', 'DashPrompt.update'),
      DashPrompt.notice: ('lib/widgets/overlays/notice_card.dart', 'noticeShownProvider'),
      DashPrompt.whatsNew: ('lib/widgets/overlays/whats_new_card.dart', 'whatsNewTurnProvider'),
      DashPrompt.updateNudge: ('lib/widgets/overlays/update_card.dart', 'DashPrompt.updateNudge'),
      DashPrompt.welcomeTour: ('lib/widgets/overlays/theme_offer_card.dart', 'welcomeTourShownProvider'),
      DashPrompt.themeOffer: ('lib/widgets/overlays/theme_offer_card.dart', 'themeOfferShownProvider'),
      DashPrompt.galleryOffer: ('lib/widgets/overlays/theme_offer_card.dart', 'galleryOfferShownProvider'),
      DashPrompt.community: ('lib/widgets/overlays/community_card.dart', 'communityAskShownProvider'),
      DashPrompt.themeRating: ('lib/widgets/overlays/theme_rate_card.dart', 'themeRateAskShownProvider'),
      DashPrompt.themeMoved: ('lib/widgets/overlays/theme_offer_card.dart', 'themeMovedShownProvider'),
      DashPrompt.hint: ('lib/widgets/overlays/hint_chip.dart', 'hintShownProvider'),
    };
    expect(drawn.keys.toSet(), DashPrompt.values.toSet());
    final state = [
      for (final f in ['lib/state/theme_offer.dart', 'lib/state/flagged_prompt.dart', 'lib/state/storage_wear_state.dart', 'lib/state/whats_new.dart', 'lib/state/notices_state.dart', 'lib/state/hints.dart', 'lib/state/gallery_state.dart', 'lib/state/community_ask.dart', 'lib/state/theme_rate_ask.dart'])
        File(f).readAsStringSync(),
    ].join('\n');
    for (final MapEntry(key: p, value: (file, reads)) in drawn.entries) {
      expect(File(file).readAsStringSync(), contains(reads), reason: '$p in $file');
      if (!reads.startsWith('DashPrompt.')) {
        expect(state, contains('DashPrompt.${p.name}'), reason: '$reads goes by the turn');
      }
    }
  });
}
