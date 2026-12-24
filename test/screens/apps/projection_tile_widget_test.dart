import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/apps/apps_sheet.dart';
import 'package:opendash/screens/settings/settings_look.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/app_icon_cache.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/app_surface.dart';
import 'package:opendash/state/apps_sheet_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/official_build.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';

import '../../conformance/support.dart' show loadDashFonts;
import '../../helpers/replaced_catalog.dart';
import '../../helpers/test_icons.dart';

Finder k(String id) => find.byKey(ValueKey(id));

/// The frozen catalogue with OpenAuto and OpenPlay, each replacing the
/// copy that came before it, as catalog/catalog.json says since 2026-12-24.
String _catalog() {
  final doc = jsonDecode(replacedCatalogJson()) as Map<String, Object?>;
  final apps = [
    for (final a in (doc['apps']! as List).cast<Map<String, Object?>>())
      if (a['id'] == 'carplay') {...a, 'name': 'DiPlay', 'appName': '', 'hidden': true, 'replacedBy': 'openplay'} else a,
  ];
  return jsonEncode({
    ...doc,
    'apps': [
      {
        'id': 'openplay',
        'name': 'CarPlay',
        'appName': 'OpenPlay',
        'package': _openPlayPackage,
        'icon': 'carplay',
        'description': "Your iPhone's maps, music and calls on this screen",
        'releaseUrl': 'https://github.com/abhijithvijayan/opendash-play/releases',
        'signer': kReleaseCertSha256,
        'license': 'GPL-3.0',
        'asset': r'opendash-play-.*\.apk',
        'requiresPhone': 'Needs an iPhone',
        'projection': true,
        'recommended': true,
      },
      ...apps,
    ],
  });
}

const _openPlayPackage = 'in.abhijithvijayan.opendash.play';

/// OpenDash's own projection apps on Apps before they are installed
/// (owner, 2026-12-24): a tile that says so, a card that offers the
/// install, progress on the tile while it runs.
void main() {
  setUpAll(loadDashFonts);

  late String json;
  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    json = _catalog();
    CatalogStore.debugUseBundled(json);
  });
  tearDown(() => CatalogStore.debugUseBundled(File('test/fixtures/catalog/bundled.json').readAsStringSync()));

  Future<(ProviderContainer, MockPlatformService)> pump(
    WidgetTester t, {
    bool headunit = false,
    bool openAuto = false,
    bool withheld = false,
    Appearance look = Appearance.dark,
  }) async {
    t.view.physicalSize = const Size(1280, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final platform = MockPlatformService()..recent = const RecentRead(apps: []);
    if (headunit) platform.addLaunchable(const InstalledApp(package: headunitPackage, label: 'Headunit Revived'));
    if (openAuto) platform.addLaunchable(const InstalledApp(package: openAutoPackage, label: 'OpenAuto'));
    await t.pumpWidget(ProviderScope(
      overrides: [
        platformServiceProvider.overrideWithValue(platform),
        appIconDecoderProvider.overrideWithValue(testIconDecoder),
        catalogPublicKeyProvider.overrideWithValue(''),
        bundledCatalogProvider.overrideWithValue(json),
        if (withheld) unofficialBuildProvider.overrideWith((ref) async => true),
      ],
      child: const MaterialApp(
        home: SettingsLookScope(child: SizedBox(width: 1280, height: 768, child: AppsSheet(surface: AppSurface.dash))),
      ),
    ));
    final c = ProviderScope.containerOf(t.element(find.byType(AppsSheet)));
    c.read(vehicleProvider.notifier).setLocked(false);
    c.read(dayNightStylesProvider.notifier).setAppearance(look, source: 'test');
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    await c.read(appManagerProvider.notifier).refresh();
    await t.pump(const Duration(milliseconds: 100));
    return (c, platform);
  }

  List<String> actions() => [for (final e in AnalyticsLogger.instance.recent('apps', 'projection_tile')) (e['data']! as Map)['action'] as String];

  void floors(WidgetTester t, Finder within) {
    for (final e in find.descendant(of: within, matching: find.byType(Text)).evaluate()) {
      final style = DefaultTextStyle.of(e).style.merge((e.widget as Text).style);
      expect(style.fontSize, greaterThanOrEqualTo(DashType.floor), reason: '"${(e.widget as Text).data}"');
    }
  }

  void touch(WidgetTester t, String key) {
    final size = t.getSize(k(key));
    expect(size.height, greaterThanOrEqualTo(DashTouch.control), reason: key);
    expect(size.width, greaterThanOrEqualTo(DashTouch.min), reason: key);
  }

  test('only OpenDash-signed projection apps, as the catalogue offers them, are offered from a tile', () {
    final auto = appCatalog.firstWhere((a) => a.id == 'openauto');
    expect(offeredFromTile(auto, build: 99999, beta: false), isTrue);
    expect(offeredFromTile(appCatalog.firstWhere((a) => a.id == 'openplay'), build: 99999, beta: false), isTrue);
    expect(offeredFromTile(appCatalog.firstWhere((a) => a.id == 'android-auto'), build: 99999, beta: false), isFalse, reason: 'not ours, and hidden');
    expect(offeredFromTile(appCatalog.firstWhere((a) => a.id == 'maps'), build: 99999, beta: false), isFalse, reason: 'not projection');
    final later = CatalogApp.fromJson({...auto.toJson(), 'minOpenDash': 100000});
    expect(offeredFromTile(later, build: 99999, beta: false), isFalse, reason: 'not for this build');
  });

  for (final look in [Appearance.light, Appearance.dark]) {
    group(look.name, () {
      testWidgets('both tiles are in All and Ride before installation, marked and captioned at the floors', (t) async {
        final (c, _) = await pump(t, look: look);
        expect(c.read(uiThemeProvider).isLight, look == Appearance.light);
        for (final id in ['openauto', 'openplay']) {
          expect(k('apps-tile-$id'), findsOneWidget, reason: id);
          expect(find.descendant(of: k('apps-tile-install-$id'), matching: find.text('Tap to install'), matchRoot: true), findsOneWidget);
          expect(k('apps-tile-get-$id'), findsOneWidget);
          floors(t, k('apps-tile-$id'));
        }
        await t.tap(k('apps-group-ride'));
        await t.pump();
        expect(k('apps-tile-openauto'), findsOneWidget);
        expect(k('apps-tile-openplay'), findsOneWidget);
      });

      testWidgets('a tap opens the card: what it does, whose it is, Install and Not now at the floors', (t) async {
        final (_, platform) = await pump(t, look: look);
        await t.tap(k('apps-tile-openauto'));
        await t.pump();
        expect(platform.launched, isEmpty);
        expect(find.text('Android Auto (OpenAuto)'), findsOneWidget);
        expect(find.text("Your Android phone's maps, music and calls on this screen."), findsOneWidget);
        expect(find.text('Made for this scooter by the developer behind OpenDash.'), findsOneWidget);
        expect(k('projection-older'), findsNothing, reason: 'no older copy here');
        touch(t, 'projection-install');
        touch(t, 'projection-not-now');
        floors(t, k('projection-card'));
        expect(actions(), ['shown_card']);
      });
    });
  }

  testWidgets('with Headunit Revived on the scooter the card says it replaces it and both can stay', (t) async {
    await pump(t, headunit: true);
    expect(k('apps-mark-replaced-android-auto'), findsOneWidget);
    await t.tap(k('apps-tile-openauto'));
    await t.pump();
    expect(find.text("It replaces Headunit Revived; you can keep both until you've tried it."), findsOneWidget);
  });

  testWidgets('Not now closes the card and nothing is downloaded', (t) async {
    final (_, platform) = await pump(t);
    await t.tap(k('apps-tile-openplay'));
    await t.pump();
    expect(find.text('CarPlay (OpenPlay)'), findsOneWidget);
    await t.tap(k('projection-not-now'));
    await t.pump();
    expect(k('projection-card'), findsNothing);
    await t.pump(const Duration(seconds: 2));
    expect(platform.downloads, 0);
    expect(actions(), ['shown_card', 'not_now']);
  });

  testWidgets('Install closes the card, stays on All and the tile shows the download, then installing', (t) async {
    final (c, platform) = await pump(t);
    final auto = appCatalog.firstWhere((a) => a.id == 'openauto');
    platform.releaseLists[auto.releaseUrl] = const [Release(version: '1.0', title: '1.0', prerelease: false, asset: 'opendash-auto-1.0.apk', size: 20000000)];
    platform.downloadBytes['openauto.apk'] = 8000000;
    c.listen(appDownloadProgressProvider, (_, _) {});
    await t.tap(k('apps-tile-openauto'));
    await t.pump();
    await t.tap(k('projection-install'));
    await t.pump();
    expect(k('projection-card'), findsNothing);
    await t.pump(const Duration(milliseconds: 600));
    expect(c.read(appManagerProvider)['openauto'], AppStatus.downloading);
    expect(k('apps-store-section-todo'), findsNothing, reason: 'not taken to the Store');
    expect(find.descendant(of: k('apps-tile-install-openauto'), matching: find.text('Downloading 40%'), matchRoot: true), findsOneWidget);
    expect(k('apps-tile-progress-openauto'), findsOneWidget);
    expect(k('apps-tile-get-openauto'), findsNothing);
    expect(platform.downloads, 1);
    expect(actions(), ['shown_card', 'install']);
    await t.pump(const Duration(milliseconds: 400));
    if (c.read(appManagerProvider)['openauto'] == AppStatus.installing) {
      expect(find.descendant(of: k('apps-tile-install-openauto'), matching: find.text('Installing…'), matchRoot: true), findsOneWidget);
    }
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('installed, it is a plain tile that opens the app', (t) async {
    await pump(t, openAuto: true);
    expect(k('apps-tile-openauto'), findsOneWidget);
    expect(k('apps-tile-install-openauto'), findsNothing);
    expect(k('apps-tile-install-openplay'), findsOneWidget, reason: 'the other is still offered');
    await t.tap(k('apps-tile-openauto'));
    await t.pump();
    expect(k('projection-card'), findsNothing);
    expect(actions(), isEmpty);
  });

  testWidgets('an unofficial build keeps the old sheet: no tile for an app not installed', (t) async {
    await pump(t, withheld: true);
    expect(k('apps-tile-openauto'), findsNothing);
    expect(k('apps-tile-openplay'), findsNothing);
  });
}
