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
import 'package:opendash/state/dash_island.dart';
import 'package:opendash/state/terms.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late MockPlatformService platform;

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    platform = MockPlatformService();
  });

  tearDown(PrefsService.resetForTest);

  ProviderContainer make() {
    final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
    addTearDown(c.dispose);
    return c;
  }

  test('declining makes the stock dashboard the rider\'s choice until they accept', () {
    final c = make();
    expect(c.read(stockChosenProvider), isFalse);
    c.read(termsPendingProvider.notifier).decline();
    expect(c.read(stockChosenProvider), isTrue);
    final again = make();
    expect(again.read(stockChosenProvider), isTrue, reason: 'kept across a restart');
    again.read(termsPendingProvider.notifier).accept();
    expect(again.read(stockChosenProvider), isFalse);
    expect(PrefsService.getBool(PrefsKeys.termsDeclined, false), isFalse);
  });

  group('the companion\'s file', () {
    test('only its version is read, and only from the shape it writes', () {
      expect(companionTermsVersion('{"v":1,"terms":1,"from":"companion"}'), 1);
      expect(companionTermsVersion('{"v":1,"terms":3}'), 3);
      expect(companionTermsVersion('{"v":2,"terms":1}'), isNull);
      expect(companionTermsVersion('{"v":1,"terms":"1"}'), isNull);
      expect(companionTermsVersion('{"v":1,"terms":0}'), isNull);
      expect(companionTermsVersion('[1]'), isNull);
      expect(companionTermsVersion('not json'), isNull);
    });

    test('accepting in the companion counts here, and the file is removed', () async {
      platform.termsPending = '{"v":1,"terms":$kTermsVersion,"from":"companion"}';
      final c = make();
      expect(c.read(termsPendingProvider), isTrue);
      await c.read(termsPendingProvider.notifier).look();
      expect(c.read(termsPendingProvider), isFalse);
      expect(platform.termsPendingCleared, 1);
      expect(PrefsService.getInt(PrefsKeys.termsAccepted, 0), kTermsVersion);
      expect(PrefsService.getString(PrefsKeys.termsAcceptedVia, ''), 'companion');
      expect(AnalyticsLogger.instance.recent('terms', 'accepted').single['data'], containsPair('via', 'companion'));
    });

    test('an older text, or anything unreadable, is removed and does not count', () async {
      for (final raw in ['{"v":1,"terms":${kTermsVersion - 1}}', 'garbage']) {
        platform.termsPending = raw;
        final c = make();
        await c.read(termsPendingProvider.notifier).look();
        expect(c.read(termsPendingProvider), isTrue, reason: raw);
        expect(platform.termsPending, isNull, reason: raw);
      }
      expect(PrefsService.has(PrefsKeys.termsAccepted), isFalse);
    });
  });

  test('accepted on the dash: kept with where, and asked again only for a new version', () async {
    final c = make();
    c.read(termsPendingProvider.notifier).accept();
    expect(c.read(termsPendingProvider), isFalse);
    expect(PrefsService.getString(PrefsKeys.termsAcceptedVia, ''), 'dash');
    expect(make().read(termsPendingProvider), isFalse, reason: 'a restart does not ask again');
    await PrefsService.setInt(PrefsKeys.termsAccepted, kTermsVersion - 1);
    expect(make().read(termsPendingProvider), isTrue, reason: 'a changed text is asked again');
  });

  test('declining unlocks nothing', () {
    final c = make();
    c.read(termsPendingProvider.notifier).decline();
    expect(c.read(termsPendingProvider), isTrue);
    expect(AnalyticsLogger.instance.recent('terms', 'declined'), hasLength(1));
  });

  test('with no settings store there is no prompt: it could not keep its answer', () {
    PrefsService.resetForTest();
    expect(make().read(termsPendingProvider), isFalse);
  });

  group('on the dashboard', () {
    late ProviderContainer container;
    Finder k(String key) => find.byKey(ValueKey(key));
    VehicleNotifier v() => container.read(vehicleProvider.notifier);

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
    }

    Future<void> pumpParked(WidgetTester tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [platformServiceProvider.overrideWithValue(platform)],
        child: const OpenDashApp(),
      ));
      await tester.pump();
      container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
      await tester.pump(const Duration(seconds: 2));
      v().setLocked(false);
      await settle(tester);
    }

    testWidgets('one plain line on top says what the terms come to', (tester) async {
      await pumpParked(tester);
      final summary = find.descendant(of: k('terms-prompt'), matching: find.byKey(const ValueKey('terms-summary')));
      expect(summary, findsOneWidget);
      expect(tester.widget<Text>(summary).data, 'Unofficial dashboard. Use at your own risk. Keep the stock dashboard handy.');
      expect(tester.getTopLeft(summary).dy, lessThan(tester.getTopLeft(k('terms-text')).dy));
    });

    testWidgets('covers the parked dashboard; "I accept" works only once it is all read', (tester) async {
      await pumpParked(tester);
      expect(k('terms-prompt'), findsOneWidget);
      expect(container.read(dashIslandProvider), isNull);

      await tester.tap(k('terms-accept'));
      await settle(tester);
      expect(k('terms-prompt'), findsOneWidget, reason: 'not read to the end yet');
      expect(find.text('Scroll to read all'), findsOneWidget);

      await tester.drag(k('terms-text'), const Offset(0, -3000));
      await settle(tester);
      expect(find.text('I accept'), findsOneWidget);
      await tester.tap(k('terms-accept'));
      await settle(tester);
      expect(k('terms-prompt'), findsNothing);
      expect(PrefsService.getString(PrefsKeys.termsAcceptedVia, ''), 'dash');
    });

    testWidgets('never in READY or riding, so never at a red light; back once parked', (tester) async {
      await pumpParked(tester);
      v().setVehicleState(VehicleState.parked);
      await settle(tester);
      expect(k('terms-prompt'), findsOneWidget);
      v().setVehicleState(VehicleState.ready);
      await settle(tester);
      expect(k('terms-prompt'), findsNothing, reason: 'READY: about to ride');
      v().setSpeed(30);
      await settle(tester);
      expect(k('terms-prompt'), findsNothing);
      v().setSpeed(0);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(k('terms-prompt'), findsNothing, reason: 'stopped in traffic, still READY');
      v().setVehicleState(VehicleState.parked);
      await settle(tester);
      expect(k('terms-prompt'), findsOneWidget);
    });

    testWidgets('"Decline" asks first; going back keeps the terms, confirming opens the stock dashboard', (tester) async {
      await pumpParked(tester);
      await tester.tap(k('terms-decline'));
      await settle(tester);
      expect(find.textContaining('The stock dashboard will open instead'), findsOneWidget);
      expect(AnalyticsLogger.instance.recent('terms', 'declined'), isEmpty, reason: 'nothing declined yet');

      await tester.tap(k('terms-decline-back'));
      await settle(tester);
      expect(k('terms-text'), findsOneWidget, reason: 'back on the terms, to accept them');

      await tester.tap(k('terms-decline'));
      await settle(tester);
      await tester.tap(k('terms-decline-confirm'));
      await settle(tester);
      expect(AnalyticsLogger.instance.recent('terms', 'declined'), hasLength(1));
      expect(container.read(termsPendingProvider), isTrue);
      expect(PrefsService.has(PrefsKeys.termsAccepted), isFalse);
    });
  });
}
