import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import '../../support/accepted_terms.dart';

/// A version of an app the catalogue holds riders off, on the head unit of
/// a rider who has it: the tile says so, and offers the way back when a
/// release to go back to is offered.
void main() {
  late ProviderContainer container;
  late MockPlatformService platform;
  Finder k(String id) => find.byKey(ValueKey(id));
  final bundled = parseCatalog(CatalogStore.bundledJson)!;
  final browser = appCatalog.firstWhere((a) => a.id == 'browser');

  final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
  final held = jsonEncode({
    ...doc,
    'apps': [
      for (final e in (doc['apps']! as List).cast<Map<String, Object?>>())
        e['id'] == 'browser' ? {...e, 'skipVersions': ['5.306.0']} : e,
    ],
  });

  var heldJson = held;

  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
  });
  tearDown(() {
    PrefsService.resetForTest();
    CatalogStore.set(mergeCatalog(bundled, bundled));
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Release r(String v) => Release(version: v, title: v, prerelease: false, asset: 'duckduckgo-$v-play-release.apk', size: 21000000);

  Future<void> openApps(WidgetTester tester,
      {required List<String> releases, String installed = '5.306.0', bool present = true, bool unreachable = false}) async {
    CatalogStore.set(mergeCatalog(parseCatalog(heldJson)!, bundled));
    platform = MockPlatformService()
      ..setInstalled(browser.package, installed: present)
      ..releasesUnreachable = unreachable
      ..installedInfos[browser.package] =
          ApkInfo(package: browser.package, versionCode: 1, versionName: installed, signer: browser.signer)
      ..releaseLists[browser.releaseUrl] = [for (final v in releases) r(v)];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServiceProvider.overrideWithValue(platform),
        catalogPublicKeyProvider.overrideWithValue(''),
        bundledCatalogProvider.overrideWithValue(heldJson),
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
    final card = find.byKey(const ValueKey('app-browser'));
    if (card.evaluate().isNotEmpty) await tester.ensureVisible(card);
    await settle(tester);
  }

  Finder onTile(String text) => find.descendant(of: k('app-browser'), matching: find.text(text));

  testWidgets('a bad version with a release to go back to: warned, and Go back after a confirm', (tester) async {
    await openApps(tester, releases: ['5.306.0', '5.305.0']);
    container.read(vehicleProvider.notifier).setWifi(false);
    await settle(tester);
    expect(onTile('This version has problems'), findsOneWidget);
    // One word on the row; the version is in the confirm.
    expect(find.descendant(of: k('app-rollback-browser'), matching: find.text('Go back')), findsOneWidget);
    expect(find.descendant(of: k('app-browser'), matching: find.textContaining('5.305.0')), findsNothing);
    expect(onTile('Update'), findsNothing, reason: 'the way back replaces Update');
    expect(find.descendant(of: k('app-browser'), matching: find.textContaining("A fixed version isn't out yet")), findsNothing);

    await tester.tap(k('app-rollback-browser'));
    await settle(tester);
    final dialog = k('rollback-dialog');
    expect(dialog, findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('Go back to 5.305.0')), findsOneWidget);
    for (final line in [
      'Going back removes Browser and its data, then installs 5.305.0.',
      'The download is 21 MB.',
      'You are not on Wi-Fi: the download may fail on mobile data.',
    ]) {
      expect(find.descendant(of: dialog, matching: find.textContaining(line)), findsOneWidget, reason: line);
    }
    expect(platform.uninstallRequests, isEmpty, reason: 'not before the rider says so');

    await tester.tap(find.descendant(of: dialog, matching: find.text('Go back')));
    await settle(tester);
    expect(dialog, findsNothing);
    expect(platform.uninstallRequests, isEmpty, reason: 'the way back is downloaded first');
    await tester.pump(const Duration(seconds: 2));
    expect(platform.uninstallRequests, [browser.package]);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Cancel on the confirm does nothing', (tester) async {
    await openApps(tester, releases: ['5.306.0', '5.305.0']);
    await tester.tap(k('app-rollback-browser'));
    await settle(tester);
    await tester.tap(find.descendant(of: k('rollback-dialog'), matching: find.text('Cancel')));
    await settle(tester);
    expect(k('rollback-dialog'), findsNothing);
    expect(platform.uninstallRequests, isEmpty);
    expect(k('app-rollback-browser'), findsOneWidget);
  });

  testWidgets('no release to go back to: warned, a fixed one is not out yet, and no button', (tester) async {
    await openApps(tester, releases: ['5.306.0']);
    expect(onTile("This version has problems. A fixed version isn't out yet"), findsOneWidget);
    expect(k('app-rollback-browser'), findsNothing);
    expect(find.descendant(of: k('app-browser'), matching: find.textContaining('Go back')), findsNothing);
  });

  testWidgets('GitHub not answering: the warning, no claim about a fix, and Open', (tester) async {
    await openApps(tester, releases: ['5.306.0', '5.305.0'], unreachable: true);
    expect(onTile('This version has problems'), findsOneWidget);
    expect(k('app-rollback-browser'), findsNothing);
    expect(onTile('Open'), findsOneWidget);
  });

  // A hidden app removed for the way back, OpenDash restarted before it was
  // installed again: its tile stays, with Install.
  testWidgets('removed for a way back and not yet installed again: the tile stays, even for a hidden app', (tester) async {
    final hidden = jsonEncode({
      ...doc,
      'apps': [
        for (final e in (doc['apps']! as List).cast<Map<String, Object?>>())
          e['id'] == 'browser' ? {...e, 'skipVersions': ['5.306.0'], 'hidden': true} : e,
      ],
    });
    heldJson = hidden;
    addTearDown(() => heldJson = held);
    PrefsService.setString('${PrefsKeys.appRollback}.browser', '5.305.0');
    await openApps(tester, releases: ['5.306.0', '5.305.0'], present: false);
    expect(k('app-browser'), findsOneWidget);
    expect(onTile('Install'), findsOneWidget);
  });

  // Something owed for an entry since revoked, or dropped from the
  // catalogue (kept only as remembered), keeps no tile, and is let go.
  testWidgets('owed a way back, then revoked: no tile, and the debt is dropped', (tester) async {
    heldJson = jsonEncode({
      ...doc,
      'apps': [
        for (final e in (doc['apps']! as List).cast<Map<String, Object?>>()) e['id'] == 'browser' ? {...e, 'revoked': true} : e,
      ],
    });
    addTearDown(() => heldJson = held);
    PrefsService.setString('${PrefsKeys.appRollback}.browser', '5.305.0');
    await openApps(tester, releases: ['5.306.0', '5.305.0'], present: false);
    expect(k('app-browser'), findsNothing);
    expect(PrefsService.has('${PrefsKeys.appRollback}.browser'), isFalse);
  });

  testWidgets('owed a way back, then dropped from the catalogue: no tile from the remembered entry, and the debt is dropped',
      (tester) async {
    heldJson = jsonEncode({
      ...doc,
      'apps': [
        for (final e in (doc['apps']! as List).cast<Map<String, Object?>>()) if (e['id'] != 'browser') e,
      ],
    });
    addTearDown(() => heldJson = held);
    PrefsService.setString('${PrefsKeys.appEntry}.browser', jsonEncode(browser.toJson()));
    PrefsService.setString('${PrefsKeys.appRollback}.browser', '5.305.0');
    await openApps(tester, releases: ['5.306.0', '5.305.0'], present: false);
    expect(k('app-browser'), findsNothing);
    expect(PrefsService.has('${PrefsKeys.appRollback}.browser'), isFalse);
  });

  testWidgets('a hidden app not installed, with nothing owed: no tile', (tester) async {
    heldJson = jsonEncode({
      ...doc,
      'apps': [
        for (final e in (doc['apps']! as List).cast<Map<String, Object?>>()) e['id'] == 'browser' ? {...e, 'hidden': true} : e,
      ],
    });
    addTearDown(() => heldJson = held);
    await openApps(tester, releases: ['5.306.0', '5.305.0'], present: false);
    expect(k('app-browser'), findsNothing);
  });

  testWidgets('a version that is not held: an ordinary row, folded under Installed', (tester) async {
    await openApps(tester, releases: ['5.306.0', '5.305.0'], installed: '5.305.0');
    expect(k('app-browser'), findsNothing, reason: 'up to date: on the other tabs');
    await tester.ensureVisible(k('apps-store-installed'));
    await settle(tester);
    await tester.tap(k('apps-store-installed'));
    await settle(tester);
    expect(onTile('This version has problems'), findsNothing);
    expect(k('app-rollback-browser'), findsNothing);
    expect(onTile('Open'), findsOneWidget);
  });

  // Android's uninstall dialog, in OpenDash's own task as App info is, and
  // the permission Android 9+ asks of an app that opens it.
  test("the uninstall dialog opens in OpenDash's own task, with its permission declared", () {
    final plugin = File('android/app/src/main/kotlin/in/abhijithvijayan/opendash/PlatformPlugin.kt').readAsStringSync();
    final call = RegExp(r'"requestUninstall" -> (\w+)\(\s*result,\s*Intent\(Intent\.ACTION_DELETE, Uri\.parse\("package:').firstMatch(plugin);
    expect(call?.group(1), 'openInOurTask');
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('<uses-permission android:name="android.permission.REQUEST_DELETE_PACKAGES" />'));
  });
}
