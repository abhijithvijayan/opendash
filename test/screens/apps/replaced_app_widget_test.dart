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
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/replaced_apps.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/theme_pack/color_maths.dart';

import '../../conformance/support.dart' show loadDashFonts;
import '../../helpers/replaced_catalog.dart';
import '../../helpers/test_icons.dart';

const _modKey = 'abababababababababababababababababababababababababababababababab';

Finder k(String id) => find.byKey(ValueKey(id));

/// A replaced app on the scooter, as Apps shows it: marked on its tile,
/// asked about before it opens, on a light and a dark palette.
void main() {
  setUpAll(loadDashFonts);

  late String json;
  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    json = replacedCatalogJson();
    CatalogStore.debugUseBundled(json);
  });
  tearDown(() => CatalogStore.debugUseBundled(File('test/fixtures/catalog/bundled.json').readAsStringSync()));

  Future<(ProviderContainer, MockPlatformService)> pump(WidgetTester t, {bool both = false, Appearance look = Appearance.dark}) async {
    t.view.physicalSize = const Size(1280, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final platform = MockPlatformService()
      ..recent = const RecentRead(apps: [])
      ..addLaunchable(const InstalledApp(package: headunitPackage, label: 'Headunit Revived'))
      ..addLaunchable(const InstalledApp(package: 'com.asjohn720.auto', label: 'S1 Auto', signers: [_modKey]));
    if (both) platform.addLaunchable(const InstalledApp(package: openAutoPackage, label: 'OpenAuto'));
    await t.pumpWidget(ProviderScope(
      overrides: [
        platformServiceProvider.overrideWithValue(platform),
        appIconDecoderProvider.overrideWithValue(testIconDecoder),
        catalogPublicKeyProvider.overrideWithValue(''),
        bundledCatalogProvider.overrideWithValue(jsonEncode({
          ...jsonDecode(json) as Map<String, Object?>,
          'flagged': [
            {'id': 's1mods', 'name': 'S1 Mods', 'reason': 'Not from OpenDash.', 'signers': [_modKey], 'packagePrefixes': ['com.asjohn720.']},
          ],
        })),
      ],
      child: const MaterialApp(
        home: SettingsLookScope(child: SizedBox(width: 1280, height: 768, child: AppsSheet(surface: AppSurface.dash))),
      ),
    ));
    final c = ProviderScope.containerOf(t.element(find.byType(AppsSheet)));
    c.read(vehicleProvider.notifier).setLocked(false);
    c.read(dayNightStylesProvider.notifier).setAppearance(look, source: 'test');
    c.read(appLauncherOpenProvider.notifier).open();
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    await c.read(appManagerProvider.notifier).refresh();
    await t.pump(const Duration(milliseconds: 100));
    return (c, platform);
  }

  List<String> actions() => [for (final e in AnalyticsLogger.instance.recent('apps', 'replaced_card')) (e['data']! as Map)['action'] as String];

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

  Color fill(WidgetTester t, String key) => ((t.widget<Container>(find.descendant(of: k(key), matching: find.byType(Container)).first).decoration) as BoxDecoration).color!;

  for (final look in [Appearance.light, Appearance.dark]) {
    group(look.name, () {
      testWidgets('the tile says Replaced in the caution colour, readable; the warned copy says Not trusted in red', (t) async {
        final (c, _) = await pump(t, look: look);
        final theme = c.read(uiThemeProvider);
        expect(theme.isLight, look == Appearance.light);
        expect(find.descendant(of: k('apps-mark-replaced-android-auto'), matching: find.text('Replaced')), findsOneWidget);
        expect(fill(t, 'apps-mark-replaced-android-auto'), theme.warning);
        expect(contrast(theme.ink, theme.warning), greaterThanOrEqualTo(4.5));
        floors(t, k('apps-mark-replaced-android-auto'));
        expect(find.descendant(of: k('apps-mark-warn-com.asjohn720.auto'), matching: find.text('Not trusted')), findsOneWidget);
        expect(fill(t, 'apps-mark-warn-com.asjohn720.auto'), theme.critical);
        expect(contrast(theme.ink, theme.critical), greaterThanOrEqualTo(4.5));
        floors(t, k('apps-tile-android-auto'));
      });

      testWidgets('a tap asks first: why, nothing removed unless chosen, Get / Open / Remove at the floors', (t) async {
        final (_, platform) = await pump(t, look: look);
        await t.tap(k('apps-tile-android-auto'));
        await t.pump();
        expect(platform.launched, isEmpty);
        expect(find.text('Headunit Revived is replaced'), findsOneWidget);
        expect(find.textContaining('made for this scooter'), findsOneWidget);
        expect(find.textContaining('Nothing is removed unless you choose'), findsOneWidget);
        expect(find.text('Get Android Auto (OpenAuto)'), findsOneWidget);
        expect(find.text('Open Headunit Revived'), findsOneWidget);
        expect(find.text('Remove Headunit Revived'), findsOneWidget);
        for (final b in ['replaced-get', 'replaced-open', 'replaced-remove']) {
          touch(t, b);
        }
        floors(t, k('replaced-card'));
        expect(actions(), ['shown']);
      });
    });
  }

  testWidgets('with both installed the old tile keeps its mark, the new one has none, and Remove leads', (t) async {
    final (_, platform) = await pump(t, both: true);
    expect(k('apps-mark-replaced-android-auto'), findsOneWidget);
    expect(k('apps-tile-openauto'), findsOneWidget);
    expect(k('apps-mark-replaced-openauto'), findsNothing);
    await t.tap(k('apps-tile-android-auto'));
    await t.pump();
    expect(find.text('Get Android Auto (OpenAuto)'), findsNothing);
    expect(find.textContaining('Android Auto (OpenAuto) is installed'), findsOneWidget);
    expect(t.getTopLeft(k('replaced-remove')).dy, lessThan(t.getTopLeft(k('replaced-open')).dy), reason: 'Remove first');
    await t.tap(k('replaced-remove'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(platform.uninstallRequests, [headunitPackage]);
    expect(actions(), ['shown', 'remove']);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('Get takes the rider to OpenAuto in the Store and starts its install; once it is in, Remove is offered', (t) async {
    final (c, platform) = await pump(t);
    await t.tap(k('apps-tile-android-auto'));
    await t.pump();
    await t.tap(k('replaced-get'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(c.read(appsFocusProvider), 'openauto');
    expect(k('app-openauto'), findsOneWidget, reason: 'its Store row');
    expect(platform.uninstallRequests, isEmpty);
    // Android's installer put it on the scooter.
    platform.addLaunchable(const InstalledApp(package: openAutoPackage, label: 'OpenAuto'));
    await c.read(appManagerProvider.notifier).refresh();
    await t.pump();
    expect(c.read(replacedCardProvider)?.old.id, 'android-auto');
    expect(find.text('Remove Headunit Revived'), findsOneWidget);
    expect(find.text('Get Android Auto (OpenAuto)'), findsNothing);
    expect(actions(), ['shown', 'get', 'offer_remove']);
  });

  testWidgets('Open opens it this time, and its tile opens it straight for a week', (t) async {
    final (c, _) = await pump(t);
    await t.tap(k('apps-tile-android-auto'));
    await t.pump();
    await t.tap(k('replaced-open'));
    await t.pump();
    expect(c.read(replacedCardProvider), isNull);
    expect(c.read(replacedCardProvider.notifier).openedRecently('android-auto'), isTrue);
    c.read(appLauncherOpenProvider.notifier).open();
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(k('apps-tile-android-auto'));
    await t.pump();
    expect(k('replaced-card'), findsNothing);
    expect(actions(), ['shown', 'open', 'skipped']);
  });

  testWidgets('the Store row says what replaced it, and a tap there asks too', (t) async {
    final (c, _) = await pump(t);
    await t.tap(k('apps-group-store'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.ensureVisible(k('apps-store-installed'));
    await t.pump();
    await t.tap(k('apps-store-installed'));
    await t.pump();
    final row = k('app-android-auto');
    await t.ensureVisible(row);
    expect(find.descendant(of: row, matching: find.text('Replaced by OpenAuto. Tap to see why')), findsOneWidget);
    await t.tap(row);
    await t.pump();
    expect(c.read(replacedCardProvider)?.old.id, 'android-auto');
  });
}
