import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/screens/diagnostics/memory_tab.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/head_unit_memory.dart';
import 'package:opendash/services/memory_stats.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/settings_state.dart';

import 'conformance/support.dart';

void main() {
  late ProviderContainer container;
  Finder k(String id) => find.byKey(ValueKey(id));

  // The real typeface for the whole file: the tab-row check measures it,
  // and loading it inside a test leaves a frame scheduled.
  setUpAll(loadDashFonts);

  setUp(() {
    MemoryStats.instance.resetForTest();
    AnalyticsLogger.instance.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openMemory(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(MockPlatformService())],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    container.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    container.read(settingsScreenOpenProvider.notifier).open();
    await settle(tester);
    await tester.tap(k('section-diagnostics'));
    await settle(tester);
    container.read(diagTabProvider.notifier).set(DiagTab.system);
    await settle(tester);
  }

  void seed() {
    final s = MemoryStats.instance;
    for (var i = 0; i < 40; i++) {
      s.add(i * 15000000, {
        'rss_mb': 200 + i * 10,
        'system_mem_total_mb': 2845,
        'system_mem_available_mb': 1400 - i * 20,
        'swap_free_mb': 600,
        'swap_mb': 0,
        'threads': 61,
        'fds': 92,
      });
    }
    s.setMap(0, {'anon_mb': 420, 'malloc_mb': 90, 'java_mb': 6, 'file_mb': 140});
  }

  testWidgets('shows OpenDash now and at most, whose it is, and the head unit', (tester) async {
    seed();
    await openMemory(tester);
    expect(k('diag-memory'), findsOneWidget);
    expect(find.text('590 MB'), findsNWidgets(3), reason: 'the bar, now, and the most so far');
    expect(find.text('Most since it started'), findsOneWidget);
    expect(find.textContaining('Dart 420'), findsOneWidget);
    expect(find.text('620 MB of 2845 MB'), findsOneWidget);
    expect(find.text('Lowest so far'), findsOneWidget);
    expect(k('diag-memory-chart'), findsOneWidget);
  });

  testWidgets('"Read every app" lists the head unit by process, OpenDash by name', (tester) async {
    MemoryTab.readHeadUnit = () async => const HeadUnitMemory(
          processes: [ProcessMemory('in.abhijithvijayan.opendash', 973120), ProcessMemory('system', 182400)],
          totalKb: 2913184,
          freeKb: 133120,
          usedKb: 2400000,
          lostKb: 650240,
        );
    addTearDown(() => MemoryTab.readHeadUnit = () async => null);
    seed();
    await openMemory(tester);
    await tester.ensureVisible(k('diag-memory-read'));
    await tester.tap(k('diag-memory-read'));
    await settle(tester);
    expect(find.text('OpenDash'), findsWidgets);
    expect(find.text('950 MB'), findsOneWidget);
    expect(find.text('635 MB'), findsOneWidget, reason: 'lost RAM: kernel and graphics');
  });

  testWidgets('a service that does not answer says so', (tester) async {
    MemoryTab.readHeadUnit = () async => null;
    seed();
    await openMemory(tester);
    await tester.ensureVisible(k('diag-memory-read'));
    await tester.tap(k('diag-memory-read'));
    await settle(tester);
    expect(find.text('Could not read'), findsOneWidget);
  });

  testWidgets('Safe Mode opened by a memory loop says why and offers Report Issue', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(MockPlatformService())],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    container.read(crashRecoveryProvider.notifier).enterSafeMode(why: 'OpenDash ran out of memory and restarted itself 3 times in 6 hours (last at 870 MB). Please report it.');
    await settle(tester);
    expect(k('safe-why'), findsOneWidget);
    expect(k('safe-report'), findsOneWidget);
    container.read(crashRecoveryProvider.notifier).retry();
    await settle(tester);
    container.read(crashRecoveryProvider.notifier).enterSafeMode();
    await settle(tester);
    expect(k('safe-why'), findsNothing, reason: 'a crash-count Safe Mode keeps its old look');
    expect(k('safe-report'), findsNothing);
  });

}
