// A finger held on a theme's pages while the theme is swapped (Go back on a
// trial, 2026-12-22) lifted onto a disposed pager that read `ref`: the error
// card came up on a parked scooter, the third time since 2026-11-16.
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/error_state.dart';
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/widgets/panel/widget_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';
import '../helpers/apex.dart';
import '../support/accepted_terms.dart';

Future<ProviderContainer> boot(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  c.read(vehicleProvider.notifier)
    ..setLocked(false)
    ..setVehicleState(VehicleState.ready);
  await tester.pump(const Duration(seconds: 6));
  return c;
}

void main() {
  setUpAll(loadDashFonts);
  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  testWidgets('a swipe on a theme\'s pages that ends after Go back swapped the theme throws nothing', (tester) async {
    final c = await boot(tester);
    expect(c.read(themeTrialProvider.notifier).start('apex', source: 'card'), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(activeSkinProvider).id, 'apex');
    final panel = find.byKey(const ValueKey(apexPanelId));
    expect(panel, findsOneWidget);

    final finger = await tester.startGesture(tester.getCenter(panel));
    await tester.pump(const Duration(milliseconds: 50));
    c.read(themeTrialProvider.notifier).goBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(panel, findsNothing);

    await finger.moveBy(const Offset(-300, 0));
    await finger.up();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a swipe on Classic\'s widget panel that ends after a trial swapped Classic out throws nothing', (tester) async {
    final c = await boot(tester);
    expect(c.read(activeSkinProvider).id, 'classic');
    final panel = find.byType(WidgetPanel);
    expect(panel, findsOneWidget);

    final finger = await tester.startGesture(tester.getCenter(panel));
    await tester.pump(const Duration(milliseconds: 50));
    expect(c.read(themeTrialProvider.notifier).start('apex', source: 'card'), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(panel, findsNothing);

    await finger.moveBy(const Offset(-300, 0));
    await finger.up();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  group('error handlers', () {
    late ProviderContainer c;
    late FlutterExceptionHandler? flutterBefore;
    late ErrorCallback? platformBefore;

    setUp(() {
      flutterBefore = FlutterError.onError;
      platformBefore = PlatformDispatcher.instance.onError;
      FlutterError.onError = (_) {};
      c = ProviderContainer();
      installErrorHandlers(c);
    });
    tearDown(() {
      FlutterError.onError = flutterBefore;
      PlatformDispatcher.instance.onError = platformBefore;
      c.dispose();
    });

    // As the scooter's log of 2026-12-22 had it, with the frame it never kept.
    final staleStack = StackTrace.fromString(
      '#0      ConsumerStatefulElement._assertNotDisposed (package:flutter_riverpod/src/core/consumer.dart:471:7)\n'
      '#1      ConsumerStatefulElement.read (package:flutter_riverpod/src/core/consumer.dart:563:5)\n'
      '#2      _PagesState._onUp (package:opendash/themes/engine/core_kit.dart:1287:21)\n'
      '#3      RenderPointerListener.handleEvent (package:flutter/src/rendering/proxy_box.dart:3044:29)\n'
      '#4      GestureBinding.dispatchEvent (package:flutter/src/gestures/binding.dart:493:22)',
    );
    final staleError = StateError('Using "ref" when a widget is about to or has been unmounted is unsafe.');

    test('a stale ref in a pointer event is logged with its caller, and no crash', () async {
      FlutterError.onError!(FlutterErrorDetails(
        exception: staleError,
        stack: staleStack,
        library: 'gesture library',
        context: ErrorDescription('while dispatching a pointer event'),
      ));
      await Future<void>.delayed(Duration.zero);

      expect(c.read(appErrorProvider), isNull);
      expect(c.read(crashRecoveryProvider).consecutiveCrashes, 0);
      expect(AnalyticsLogger.instance.recent('error', 'flutter'), isEmpty);
      final data = AnalyticsLogger.instance.recent('error', 'stale_ref').single['data']! as Map<String, Object?>;
      expect(data['app_frames'], ['#2 _PagesState._onUp (package:opendash/themes/engine/core_kit.dart:1287:21)']);
      expect(data['context'], 'while dispatching a pointer event');
    });

    test('a stale ref from a timer or future is no crash either', () async {
      expect(PlatformDispatcher.instance.onError!(staleError, staleStack), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(appErrorProvider), isNull);
      expect(AnalyticsLogger.instance.recent('error', 'stale_ref'), hasLength(1));
    });

    test('the same message without Riverpod\'s frame is still an error', () async {
      final stack = StackTrace.fromString('#0      _thing (package:opendash/state/media_state.dart:10:3)');
      FlutterError.onError!(FlutterErrorDetails(exception: staleError, stack: stack));
      await Future<void>.delayed(Duration.zero);
      expect(c.read(appErrorProvider), isNotNull);
      final data = AnalyticsLogger.instance.recent('error', 'flutter').single['data']! as Map<String, Object?>;
      expect(data['app_frames'], ['#0 _thing (package:opendash/state/media_state.dart:10:3)']);
    });

    test('another Bad state through Riverpod is still an error', () async {
      PlatformDispatcher.instance.onError!(StateError('boom'), StackTrace.fromString(
        '#0      ProviderElement.read (package:flutter_riverpod/src/core/element.dart:10:3)\n'
        '#1      _go (package:opendash/state/media_state.dart:10:3)',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(c.read(appErrorProvider), 'boom');
      expect(AnalyticsLogger.instance.recent('error', 'stale_ref'), isEmpty);
    });

    test('the app frames survive the log\'s string cut, one per entry', () {
      final deep = StackTrace.fromString([
        for (var i = 0; i < 30; i++) '#$i      f$i (package:${i.isEven ? 'flutter/src/x' : 'opendash/state/a_long_file_name_$i'}.dart:$i:1)',
      ].join('\n'));
      final frames = appFrames(deep)!;
      expect(frames, hasLength(12));
      expect(frames.first, '#1 f1 (package:opendash/state/a_long_file_name_1.dart:1:1)');
      expect(frames.every((f) => f.length <= AnalyticsLogger.maxStringLength), isTrue);
    });
  });
}
