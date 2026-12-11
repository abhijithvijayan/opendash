import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/flagged_prompt.dart';
import 'package:opendash/state/greeting_state.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/prompt_turn.dart';
import 'package:opendash/widgets/overlays/flagged_app_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/accepted_terms.dart';

const modKey = 'abababababababababababababababababababababababababababababababab';
const mod = InstalledApp(package: 'com.mod.a', label: 'A home', signers: [modKey]);

String catalogWith({String? severity}) {
  final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
  return jsonEncode({
    ...doc,
    'flagged': [
      {
        'id': 's1mods',
        'name': 'S1 Mods',
        'reason': 'Switches the scooter to service mode.',
        'leavesChanged': 'Removing it does not undo service mode.',
        'severity': ?severity,
        'signers': [modKey],
      },
    ],
  });
}

/// The removal card for an installed app the catalogue flags.
void main() {
  late ProviderContainer c;
  late MockPlatformService platform;
  Finder k(String id) => find.byKey(ValueKey(id));

  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
    AnalyticsLogger.instance.resetForTest();
  });
  tearDown(PrefsService.resetForTest);

  Future<void> start(WidgetTester tester, {String? severity}) async {
    platform = MockPlatformService()..addLaunchable(mod);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServiceProvider.overrideWithValue(platform),
        bundledCatalogProvider.overrideWithValue(catalogWith(severity: severity)),
      ],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    c.read(vehicleProvider.notifier).setLocked(false);
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    await tester.pump(GreetingNotifier.showFor);
    await tester.pump(const Duration(seconds: 1));
  }

  String keepLabel(WidgetTester tester) =>
      (tester.widget<Text>(find.descendant(of: k('flagged-card-keep'), matching: find.byType(Text)))).data!;

  testWidgets('in PARK: the catalogue\'s name, its reason and what removing it leaves, with Remove, Not now, See in Apps', (tester) async {
    await start(tester);
    expect(k('flagged-card'), findsOneWidget);
    expect(c.read(promptTurnProvider), DashPrompt.flaggedApp);
    expect(find.text('Remove S1 Mods?'), findsOneWidget);
    expect(find.text('Switches the scooter to service mode. Keep it only if you rely on it.'), findsOneWidget);
    expect(find.text('Removing it does not undo service mode.'), findsOneWidget);
    for (final id in ['flagged-card-remove', 'flagged-card-not-now', 'flagged-card-see', 'flagged-card-keep']) {
      expect(k(id), findsOneWidget, reason: id);
    }
    expect(AnalyticsLogger.instance.recent('flagged', 'shown').single['data'], {'id': 's1mods', 'count': 1, 'severity': 'warn'});
  });

  testWidgets('never in READY or riding', (tester) async {
    await start(tester);
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
    await tester.pump(const Duration(seconds: 1));
    expect(k('flagged-card'), findsNothing);
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    c.read(vehicleProvider.notifier).setSpeed(25);
    await tester.pump(const Duration(seconds: 1));
    expect(k('flagged-card'), findsNothing);
    expect(c.read(flaggedPromptProvider), hasLength(1), reason: 'owed, waiting for PARK');
    c.read(vehicleProvider.notifier).setSpeed(0);
    await tester.pump(const Duration(seconds: 1));
    expect(k('flagged-card'), findsNothing, reason: 'stopped in READY');
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 4));
    expect(k('flagged-card'), findsOneWidget);
  });

  testWidgets('Remove is one tap to Android\'s dialog', (tester) async {
    await start(tester);
    await tester.tap(k('flagged-card-remove'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(platform.uninstallRequests, ['com.mod.a']);
    expect(k('flagged-card'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('Keep it waits 5 s for a warn flag: dimmed and counting, a tap does nothing; then it keeps', (tester) async {
    await start(tester);
    expect(keepLabel(tester), startsWith('Keep it · '));
    expect(k('flagged-card-keep-bar'), findsOneWidget);
    await tester.tap(k('flagged-card-keep'));
    await tester.pump();
    expect(k('flagged-card'), findsOneWidget);
    expect(AnalyticsLogger.instance.recent('flagged', 'keep_early'), hasLength(1));
    await tester.pump(FlaggedAppCard.keepHoldWarn);
    await tester.pump(const Duration(seconds: 1));
    expect(keepLabel(tester), 'Keep it');
    expect(k('flagged-card-keep-bar'), findsNothing);
    await tester.tap(k('flagged-card-keep'));
    await tester.pump();
    expect(k('flagged-card'), findsNothing);
    expect(AnalyticsLogger.instance.recent('flagged', 'action').single['data'], containsPair('action', 'keep'));
  });

  testWidgets('a remove flag waits 10 s', (tester) async {
    await start(tester, severity: 'remove');
    await tester.pump(FlaggedAppCard.keepHoldWarn + const Duration(seconds: 1));
    expect(keepLabel(tester), startsWith('Keep it · '));
    await tester.pump(FlaggedAppCard.keepHoldRemove - FlaggedAppCard.keepHoldWarn);
    await tester.pump(const Duration(seconds: 1));
    expect(keepLabel(tester), 'Keep it');
  });

  testWidgets('the countdown starts over when the card is hidden or the scooter leaves PARK', (tester) async {
    await start(tester);
    await tester.pump(const Duration(seconds: 4));
    c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
    await tester.pump(const Duration(seconds: 3));
    c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
    await tester.pump(const Duration(seconds: 2));
    expect(keepLabel(tester), startsWith('Keep it · '), reason: 'started over when seen again');
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
    await tester.pump(const Duration(seconds: 1));
    expect(k('flagged-card'), findsNothing);
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    await tester.pump(const Duration(seconds: 4));
    expect(k('flagged-card'), findsOneWidget);
    expect(keepLabel(tester), startsWith('Keep it · '));
    await tester.pump(const Duration(seconds: 2));
    expect(keepLabel(tester), 'Keep it');
  });
}
