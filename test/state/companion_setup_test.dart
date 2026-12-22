import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/companion_setup.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/terms.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A first install from the phone (log 2026-12-05): the terms prompt and
/// Classic were up for 4.5 s before the phone's files arrived.
void main() {
  late MockPlatformService platform;
  Finder k(String id) => find.byKey(ValueKey(id));
  final cover = k('companion-setup-cover');
  final skip = k('companion-setup-skip');
  const termsFile = '{"v":1,"terms":1,"from":"companion"}';
  final themeFile = jsonEncode({'v': 1, 'theme': 'apex', 'from': 'companion'});

  List<Object?> lifted() => [for (final e in AnalyticsLogger.instance.recent('setup', 'cover_lifted')) e['data']];

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    platform = MockPlatformService();
  });
  tearDown(PrefsService.resetForTest);

  /// Started by the phone, unlocked in Park at about 2.7 s.
  Future<ProviderContainer> start(WidgetTester tester, {String? handoff = 'terms,theme'}) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    platform.handoff = handoff;
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(platform)],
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

  testWidgets('covers the terms and the dashboard until the phone\'s files are taken, then lifts at once', (tester) async {
    final c = await start(tester);
    expect(cover, findsOneWidget);
    expect(k('terms-prompt').hitTestable(), findsNothing, reason: 'the terms are not put to the rider meanwhile');
    expect(skip, findsNothing);
    expect(AnalyticsLogger.instance.recent('setup', 'handoff_expected').single['data'], {
      'files': ['terms', 'theme'],
      'cover': true,
    });

    platform.termsPending = termsFile;
    await tester.pump(CompanionSetup.lookEvery);
    expect(c.read(termsPendingProvider), isFalse);
    expect(cover, findsOneWidget, reason: 'the theme is still to come');

    platform.themePending = themeFile;
    await tester.pump(CompanionSetup.lookEvery);
    await tester.pump(CompanionSetup.lookEvery);
    expect(c.read(storedThemeIdProvider), 'apex');
    expect(c.read(companionSetupProvider), isNull);
    expect(cover, findsNothing);
    expect(k('terms-prompt'), findsNothing);
    expect((lifted().single! as Map)['why'], 'taken');
    expect((lifted().single! as Map)['missing'], isEmpty);
  });

  testWidgets('with nothing from the phone: the way out at 8 s, lifted by itself at 15 s, then the terms as before', (tester) async {
    await start(tester);
    await tester.pump(CompanionSetup.skipAfter - const Duration(seconds: 3));
    expect(cover, findsOneWidget);
    expect(skip, findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(skip, findsOneWidget);
    expect(tester.getSize(skip).height, greaterThanOrEqualTo(80));
    await tester.pump(CompanionSetup.giveUpAfter - CompanionSetup.skipAfter);
    expect(cover, findsNothing);
    expect(k('terms-prompt'), findsOneWidget);
    expect(lifted().single, containsPair('why', 'timeout'));
    expect((lifted().single! as Map)['missing'], ['terms', 'theme']);
  });

  testWidgets('"Continue without phone" lifts it; a file that comes later is still taken by the slower look', (tester) async {
    final c = await start(tester);
    await tester.pump(CompanionSetup.skipAfter);
    await tester.tap(skip);
    await tester.pump();
    expect(cover, findsNothing);
    expect(k('terms-prompt'), findsOneWidget);
    expect(lifted().single, containsPair('why', 'rider'));

    platform.termsPending = termsFile;
    await tester.pump(Terms.lookEvery);
    await tester.pump();
    expect(c.read(termsPendingProvider), isFalse);
    expect(k('terms-prompt'), findsNothing);
  });

  testWidgets('a start without the extra is as before: the terms at once', (tester) async {
    final c = await start(tester, handoff: null);
    expect(c.read(companionSetupProvider), isNull);
    expect(cover, findsNothing);
    expect(k('terms-prompt'), findsOneWidget);
    expect(AnalyticsLogger.instance.recent('setup', 'handoff_expected'), isEmpty);
  });

  testWidgets('the extra alone accepts nothing', (tester) async {
    final c = await start(tester, handoff: 'terms');
    await tester.pump(CompanionSetup.giveUpAfter);
    expect(c.read(termsPendingProvider), isTrue);
    expect(k('terms-prompt'), findsOneWidget);
  });

  testWidgets('never while riding: not raised on the move, and ended if the scooter moves off', (tester) async {
    final c = await start(tester, handoff: null);
    c.read(vehicleProvider.notifier)
      ..setVehicleState(VehicleState.ready)
      ..setSideStand(false)
      ..setSpeed(20);
    await tester.pump(const Duration(seconds: 1));
    expect(c.read(ridingLockoutProvider), isTrue);
    platform.handoff = 'terms';
    await c.read(companionSetupProvider.notifier).take();
    await tester.pump();
    expect(c.read(companionSetupProvider), isNull);
    expect(cover, findsNothing);
    expect(AnalyticsLogger.instance.recent('setup', 'handoff_expected').single['data'], {
      'files': ['terms'],
      'cover': false,
      'riding': true,
    });
  });

  testWidgets('a cover that is up ends when the scooter moves off, and does not come back', (tester) async {
    final c = await start(tester);
    expect(cover, findsOneWidget);
    c.read(vehicleProvider.notifier)
      ..setVehicleState(VehicleState.ready)
      ..setSideStand(false)
      ..setSpeed(20);
    await tester.pump(const Duration(seconds: 1));
    expect(c.read(companionSetupProvider), isNull);
    expect(cover, findsNothing);
    expect(lifted().single, containsPair('why', 'riding'));
    c.read(vehicleProvider.notifier)
      ..setSpeed(0)
      ..setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 3));
    expect(cover, findsNothing);
  });

  testWidgets('once per run: a second start with the extra is logged and ignored', (tester) async {
    final c = await start(tester);
    await tester.pump(CompanionSetup.giveUpAfter);
    platform.handoff = 'theme';
    await c.read(companionSetupProvider.notifier).take();
    await tester.pump();
    expect(c.read(companionSetupProvider), isNull);
    expect(AnalyticsLogger.instance.recent('setup', 'handoff_expected').last['data'], {
      'files': ['theme'],
      'cover': false,
      'again': true,
    });
  });

  testWidgets('safety layers stay above it', (tester) async {
    await start(tester);
    final stack = tester.widget<Stack>(find.ancestor(of: cover, matching: find.byType(Stack)).first);
    final order = [for (final w in stack.children) w.runtimeType.toString()];
    expect(order.indexOf('CompanionSetupCover'), lessThan(order.indexOf('SafetyOverlay')));
    expect(order.indexOf('CompanionSetupCover'), lessThan(order.indexOf('AlertOverlay')));
    expect(order.indexOf('CompanionSetupCover'), lessThan(order.indexOf('ErrorOverlay')));
    expect(order.indexOf('CompanionSetupCover'), greaterThan(order.indexOf('TermsPrompt')));
  });
}
