import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/screens/diagnostics/storage_tab.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/storage_wear.dart';
import 'package:opendash/state/settings_state.dart';

import 'conformance/support.dart';

/// Diagnostics → Storage.
void main() {
  late ProviderContainer container;
  Finder k(String id) => find.byKey(ValueKey(id));

  setUpAll(loadDashFonts);

  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    StorageTab.readWear = () async => const StorageWear(
          chip: 'GX6BAB',
          made: '01/2023',
          lifeA: 11,
          lifeB: 11,
          preEol: 1,
          dataWrittenBytes: 148130535936,
          uptimeSeconds: 166255,
          ownWrittenBytes: 99229696,
        );
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openStorage(WidgetTester tester) async {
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

  testWidgets('shows the chip, its own wear estimate and the rate since boot', (tester) async {
    await openStorage(tester);
    expect(k('diag-storage'), findsOneWidget);
    expect(find.text('GX6BAB · made 01/2023'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('diag-storage-life')), matching: find.text('Past its rated life')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('diag-storage-gauge')), matching: find.text('Past its rated life')), findsOneWidget);
    expect(find.text('Normal'), findsOneWidget);
    expect(find.text('148.1 GB in 46 h · 77.0 GB a day'), findsOneWidget);
    expect(find.text('99 MB'), findsOneWidget);
  });

  testWidgets('"Read every app" lists writers per hour; apps that ended are named so', (tester) async {
    StorageTab.readWriters = () async => const [
          ProcessWrites('zygote64', 3000000000),
          ProcessWrites('com.olaelectric.dataaggregator', 500000000),
          ProcessWrites('in.abhijithvijayan.opendash', 20000000),
        ];
    await openStorage(tester);
    await tester.ensureVisible(k('diag-storage-read'));
    await tester.pump();
    await tester.tap(k('diag-storage-read'));
    await settle(tester);
    expect(find.text('Apps that ended'), findsOneWidget);
    expect(find.text('3.0 GB'), findsOneWidget);
    expect(find.text('com.olaelectric.dataaggregator'), findsOneWidget);
    expect(find.descendant(of: k('diag-storage'), matching: find.text('OpenDash')), findsOneWidget);
    expect(find.text('20 MB'), findsOneWidget);
  });

  testWidgets('a service that does not answer says so', (tester) async {
    StorageTab.readWriters = () async => null;
    await openStorage(tester);
    await tester.ensureVisible(k('diag-storage-read'));
    await tester.pump();
    await tester.tap(k('diag-storage-read'));
    await settle(tester);
    expect(find.text('Could not read'), findsOneWidget);
  });

  testWidgets('with the real typeface every label is shown whole and the values stand in one column', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    StorageTab.readWriters = () async => const [
          ProcessWrites('com.olaelectric.dataaggregator', 500000000),
          ProcessWrites('/vendor/bin/hw/android.hardware.health@2.1-service', 40000000),
        ];
    await openStorage(tester);
    await tester.ensureVisible(k('diag-storage-read'));
    await tester.pump();
    await tester.tap(k('diag-storage-read'));
    await settle(tester);
    const labels = [
      'Written since the head unit started',
      'Of which OpenDash, since it started',
      'com.olaelectric.dataaggregator',
      '/vendor/bin/hw/android.hardware.health@2.1-service',
    ];
    for (final label in labels) {
      final p = tester.renderObject<RenderParagraph>(find.text(label));
      expect(p.maxLines, isNull, reason: label);
      expect(p.didExceedMaxLines, isFalse, reason: label);
      expect(p.overflow, TextOverflow.clip, reason: label);
    }
    // The longest fixed label keeps to one line.
    expect(tester.getSize(find.text('Written since the head unit started')).height, lessThan(30));
    final lefts = {
      for (final v in ['GX6BAB · made 01/2023', '148.1 GB in 46 h · 77.0 GB a day', '99 MB', '500 MB', '40 MB'])
        tester.getTopLeft(find.text(v)).dx,
    };
    expect(lefts, hasLength(1));
    for (final label in labels) {
      expect(tester.getRect(find.text(label)).right, lessThanOrEqualTo(lefts.single), reason: label);
    }
  });
}
