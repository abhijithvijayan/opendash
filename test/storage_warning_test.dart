import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/storage_wear.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/storage_wear_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/accepted_terms.dart';

/// The one-time card when the head unit's eMMC runs short of spare blocks.
void main() {
  late ProviderContainer container;
  Finder k(String id) => find.byKey(ValueKey(id));
  var wear = const StorageWear();

  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
    AnalyticsLogger.instance.resetForTest();
    StorageWearNotifier.read = () async => wear;
  });
  tearDown(() {
    StorageWearNotifier.read = StorageWear.read;
    PrefsService.resetForTest();
  });

  Future<void> start(WidgetTester tester, StorageWear w) async {
    wear = w;
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(MockPlatformService())],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    container.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(StorageWearNotifier.firstAfter);
    await tester.pump(const Duration(seconds: 5));
  }

  const worn = StorageWear(lifeA: 11, lifeB: 11, preEol: 2);

  testWidgets('spare blocks at warning: the card says so, once; Got it keeps it away', (tester) async {
    await start(tester, worn);
    expect(k('storage-warning'), findsOneWidget);
    expect(find.text('Head unit storage is wearing out'), findsOneWidget);
    await tester.tap(k('storage-warning-ok'));
    await tester.pump();
    expect(k('storage-warning'), findsNothing);
    expect(PrefsService.getInt(PrefsKeys.storageWarned, 0), 2);
    expect(AnalyticsLogger.instance.recent('storage', 'warning_ack'), hasLength(1));
  });

  testWidgets('a level already told is not told again; a worse one is', (tester) async {
    await PrefsService.setInt(PrefsKeys.storageWarned, 2);
    await start(tester, worn);
    expect(k('storage-warning'), findsNothing);
    wear = const StorageWear(preEol: 3);
    await tester.pump(StorageWearNotifier.every);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Head unit storage is nearly worn out'), findsOneWidget);
  });

  testWidgets('past its rated life with normal spare blocks gets no card', (tester) async {
    await start(tester, const StorageWear(lifeA: 11, lifeB: 11, preEol: 1));
    expect(k('storage-warning'), findsNothing);
  });

  testWidgets('Details opens Diagnostics on Storage and counts as told', (tester) async {
    await start(tester, worn);
    await tester.tap(k('storage-warning-details'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(container.read(diagnosticsOpenProvider), isTrue);
    expect(container.read(diagTabProvider), DiagTab.system);
    expect(PrefsService.getInt(PrefsKeys.storageWarned, 0), 2);
  });

  testWidgets('not over the terms: owed until they are accepted', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    await start(tester, worn);
    expect(container.read(storageWarningShownProvider), isNull);
    expect(container.read(storageWarningProvider), 2);
  });

  testWidgets('not while locked', (tester) async {
    wear = worn;
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(MockPlatformService())],
      child: const OpenDashApp(),
    ));
    await tester.pump(StorageWearNotifier.firstAfter + const Duration(seconds: 5));
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    container.read(vehicleProvider.notifier).setLocked(true);
    await tester.pump(const Duration(seconds: 1));
    expect(k('storage-warning'), findsNothing);
    expect(container.read(storageWarningProvider), 2, reason: 'owed, waiting for a calm home');
  });
}
