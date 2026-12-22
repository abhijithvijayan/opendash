import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/passcode_gate.dart';

import '../../conformance/support.dart' show loadDashFonts;

/// An app the catalogue has withdrawn, on the head unit of a rider who has
/// it: the tile says so and leads to Android's page for removing it.
void main() {
  // The real typeface: the test font's square glyphs make the group chips
  // wider than the sheet once System and Not trusted are both there.
  setUpAll(loadDashFonts);

  late ProviderContainer container;
  late MockPlatformService platform;
  Finder k(String id) => find.byKey(ValueKey(id));
  final bundled = parseCatalog(CatalogStore.bundledJson)!;

  final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
  final revokedJson = jsonEncode({
    ...doc,
    'apps': [
      for (final e in (doc['apps']! as List).cast<Map<String, Object?>>())
        e['id'] == 'weather' ? {...e, 'revoked': true} : e,
    ],
  });

  tearDown(() => CatalogStore.set(mergeCatalog(bundled, bundled)));

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openApps(WidgetTester tester) async {
    CatalogStore.set(mergeCatalog(parseCatalog(revokedJson)!, bundled));
    platform = MockPlatformService()..setInstalled('org.breezyweather');
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServiceProvider.overrideWithValue(platform),
        catalogPublicKeyProvider.overrideWithValue(''),
        bundledCatalogProvider.overrideWithValue(revokedJson),
      ],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    container.read(vehicleProvider.notifier).setLocked(false);
    await settle(tester);
    container.read(appLauncherOpenProvider.notifier).open();
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('apps-group-store')));
    await settle(tester);
    final card = find.byKey(const ValueKey('app-weather'));
    if (card.evaluate().isNotEmpty) await tester.ensureVisible(card);
    await settle(tester);
  }

  testWidgets('revoked tile warns and opens App info after passcode', (tester) async {
    await openApps(tester);
    final tile = k('app-weather');
    expect(find.descendant(of: tile, matching: find.text('No longer safe to keep. Tap to remove')), findsOneWidget);
    expect(find.descendant(of: tile, matching: find.text('Update')), findsNothing);
    expect(find.descendant(of: tile, matching: find.text('Launch')), findsNothing);

    await tester.tap(tile);
    await settle(tester);
    expect(k('revoked-dialog'), findsOneWidget);
    expect(platform.launched, isEmpty, reason: 'the tile does not open the app');

    await tester.tap(find.descendant(of: k('revoked-dialog'), matching: find.text('Remove')));
    await settle(tester);
    expect(k('revoked-dialog'), findsNothing);
    expect(container.read(passcodeGateProvider).open, isTrue);
    expect(platform.openedAppInfo, isEmpty, reason: 'not before the passcode');
    for (final d in [1, 2, 3, 4, 5, 6]) {
      container.read(passcodeGateProvider.notifier).enterDigit(d);
    }
    await settle(tester);
    expect(platform.openedAppInfo, ['org.breezyweather']);
  });

  testWidgets('a revoked app nobody has is not on Apps', (tester) async {
    await openApps(tester);
    platform.setInstalled('org.breezyweather', installed: false);
    container.read(appManagerProvider.notifier).refresh();
    await settle(tester);
    expect(k('app-weather'), findsNothing);
  });

  // The head unit has no Back or Home: App info joins OpenDash's own task,
  // as the other Android pages do, so its back arrow returns to the
  // dashboard. With NEW_TASK it could join a Settings task left open.
  test("App info opens in OpenDash's own task", () {
    final plugin = File('android/app/src/main/kotlin/in/abhijithvijayan/opendash/PlatformPlugin.kt').readAsStringSync();
    final call = RegExp(r'"openAppInfo" -> (\w+)\(').firstMatch(plugin);
    expect(call?.group(1), 'openInOurTask');
  });
}
