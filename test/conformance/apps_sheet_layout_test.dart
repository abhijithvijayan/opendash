import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/screens/apps/apps_sheet.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/app_surface.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/outside_apps.dart';
import 'package:opendash/state/remove_apps.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/registry.dart';

import 'support.dart';

/// The Apps sheet on both panels, in every theme's night and day palette,
/// over the dash and over another app: nothing under the text floor, off
/// the canvas or on another target, and every target a full one.
void main() {
  setUpAll(loadDashFonts);

  const header = ['apps-sheet-close', 'apps-sheet-search', 'apps-group-all', 'apps-group-store', 'apps-page-next', 'apps-page-prev'];
  const keys = [...header, 'apps-group-ride', 'apps-group-music', 'apps-group-tools', 'apps-sheet-dashboard', 'apps-sheet-back'];

  Future<void> check(Dash d, {required bool overApp}) async {
    final t = d.tester;
    expect(t.takeException(), isNull);
    expect(d.textUnder(DashType.floor), isEmpty);
    expect(d.offCanvas([...keys, 'apps-sheet']), isEmpty);
    expect(d.overlaps(keys), isEmpty);
    for (final k in header) {
      final r = d.rect(k);
      expect(r, isNotNull, reason: k);
      expect(r!.width, greaterThanOrEqualTo(DashTouch.min - 0.5), reason: k);
      expect(r.height, greaterThanOrEqualTo(DashTouch.control - 0.5), reason: k);
    }
    final tile = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('apps-tile-')).first;
    final id = (t.widget(tile).key! as ValueKey<String>).value;
    expect(d.rect(id)!.width, greaterThanOrEqualTo(AppsSheet.icon), reason: id);
    if (overApp) {
      for (final k in ['apps-sheet-dashboard', 'apps-sheet-back']) {
        expect(d.rect(k)!.width, greaterThanOrEqualTo(DashTouch.min - 0.5), reason: k);
        expect(d.rect(k)!.height, greaterThanOrEqualTo(DashTouch.min - 0.5), reason: k);
      }
    }
  }

  for (final theme in themeRegistry) {
    for (final palette in [theme.defaultNight, ?theme.defaultDay]) {
      for (final profile in profiles) {
        testWidgets('the Apps sheet over the dash at ${profile.name}, ${theme.name} ${palette.id}', (tester) async {
          final d = await Dash.boot(tester, profile, theme: theme);
          d.container.read(themeProvider.notifier).show(palette.palette);
          await d.settle();
          d.container.read(appLauncherOpenProvider.notifier).open();
          await d.settle();
          await check(d, overApp: false);
          await tester.tap(find.byKey(const ValueKey('apps-group-store')));
          await d.settle();
          expect(tester.takeException(), isNull);
          expect(d.textUnder(DashType.floor), isEmpty);
        });
      }
    }
  }

  // The bundled catalogue's flagged signer, on two apps with long names.
  const modKey = '8eacef7f8f6d2cca324061da35d5f656e9debd17a3a01cbaed9e7b6c37808ba2';
  const reviewKeys = ['flagged-review', 'remove-back', 'remove-select-all', 'remove-selected'];

  MockPlatformService flaggedPlatform() => MockPlatformService()
      ..addLaunchable(const InstalledApp(package: 'com.mod.home', label: 'A home screen with a very long name indeed', signers: [modKey]))
      ..addLaunchable(const InstalledApp(package: 'com.mod.player', label: 'Player', signers: [modKey]));

  List<Override> flaggedOverrides() {
    final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
    final json = jsonEncode({
      ...doc,
      'flagged': [
        {
          'id': 's1mods',
          'name': 'S1 Mods',
          'reason': 'Not from OpenDash. Its apps switch the scooter to service mode and take over the home screen from OpenDash.',
          'leavesChanged': 'Removing it does not undo service mode: the scooter stays in it.',
          'signers': [modKey],
        },
      ],
    });
    return [
      platformServiceProvider.overrideWithValue(flaggedPlatform()),
      catalogPublicKeyProvider.overrideWithValue(''),
      bundledCatalogProvider.overrideWithValue(json),
    ];
  }

  Future<void> withFlagged(Dash d) async {
    await d.container.read(outsideAppsProvider.notifier).refresh();
    await d.settle();
  }

  void checkReview(Dash d) {
    final t = d.tester;
    expect(t.takeException(), isNull);
    expect(d.textUnder(DashType.floor), isEmpty);
    final keys = [
      ...reviewKeys.skip(1),
      for (final p in ['com.mod.home', 'com.mod.player']) ...['remove-check-$p', 'remove-keep-$p'],
    ];
    expect(d.offCanvas([...keys, 'apps-sheet']), isEmpty);
    expect(d.overlaps(keys), isEmpty);
    for (final k in keys) {
      final r = d.rect(k);
      expect(r, isNotNull, reason: k);
      expect(r!.width, greaterThanOrEqualTo(DashTouch.min - 0.5), reason: k);
      expect(r.height, greaterThanOrEqualTo(DashTouch.control - 0.5), reason: k);
    }
    for (final p in ['com.mod.home', 'com.mod.player']) {
      expect(d.rect('remove-check-$p')!.height, greaterThanOrEqualTo(DashTouch.min - 0.5));
    }
  }

  final skin = themeRegistry.first;
  for (final palette in [skin.defaultNight, ?skin.defaultDay]) {
    for (final profile in profiles) {
      testWidgets('Not trusted and its review at ${profile.name}, ${skin.name} ${palette.id}', (tester) async {
        final d = await Dash.boot(tester, profile, theme: skin, overrides: flaggedOverrides());
        d.container.read(themeProvider.notifier).show(palette.palette);
        await withFlagged(d);
        d.container.read(appLauncherOpenProvider.notifier).open();
        await d.settle();
        await tester.tap(find.byKey(const ValueKey('apps-group-notTrusted')));
        await d.settle();
        expect(tester.takeException(), isNull);
        expect(d.textUnder(DashType.floor), isEmpty);
        final review = d.rect('flagged-review')!;
        expect(review.width, greaterThanOrEqualTo(DashTouch.min - 0.5));
        expect(review.height, greaterThanOrEqualTo(DashTouch.control - 0.5));
        expect(d.offCanvas(['flagged-review', 'flagged-count']), isEmpty);
        expect(d.overlaps(['flagged-review', 'flagged-count']), isEmpty);
        await tester.tap(find.byKey(const ValueKey('apps-group-all')));
        await d.settle();
        const grid = ['apps-remove-hint', 'apps-page-prev', 'apps-page-next', 'apps-page-dot-0'];
        expect(d.rect('apps-remove-hint'), isNotNull);
        expect(d.textUnder(DashType.floor), isEmpty);
        expect(d.offCanvas(grid), isEmpty);
        expect(d.overlaps(grid), isEmpty);
        await tester.tap(find.byKey(const ValueKey('apps-group-notTrusted')));
        await d.settle();
        await tester.tap(find.byKey(const ValueKey('flagged-review')));
        await d.settle();
        checkReview(d);
        d.container.read(removeAppsProvider.notifier).selectAll();
        await d.settle();
        checkReview(d);
      });
    }
  }

  for (final profile in profiles) {
    testWidgets('the review over another app at ${profile.name}', (tester) async {
      final d = await Dash.boot(tester, profile, overrides: flaggedOverrides());
      await withFlagged(d);
      d.container.read(appSurfaceProvider.notifier).set(AppSurface.overlay);
      await d.settle();
      d.container.read(removeAppsProvider.notifier).openReview();
      await d.settle();
      checkReview(d);
    });
  }

  for (final profile in profiles) {
    testWidgets('the Apps sheet over another app at ${profile.name}', (tester) async {
      // Something can press Android's Back (the Back service or the helper):
      // the sheet's Back is shown.
      final d = await Dash.boot(tester, profile, overrides: [platformServiceProvider.overrideWithValue(MockPlatformService())]);
      d.container.read(appSurfaceProvider.notifier).set(AppSurface.overlay);
      await d.settle();
      expect(find.byType(OverlayAppsSheet), findsOneWidget);
      await check(d, overApp: true);
    });
  }

  // An outside app with a guide (Google Maps): its tile carries a second
  // line, at the floor, inside the tile.
  for (final palette in [skin.defaultNight, ?skin.defaultDay]) {
    for (final profile in profiles) {
      testWidgets('the how-to tile at ${profile.name}, ${skin.name} ${palette.id}', (tester) async {
        final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
        final json = jsonEncode({
          ...doc,
          'apps': [
            ...(doc['apps']! as List),
            {
              'id': 'google-maps',
              'name': 'Google Maps',
              'package': 'com.google.android.apps.maps',
              'description': 'd',
              'signer': 'f0fd6c5b410f25cb25c3b53346c8972fae30f8ee7411df910480ad6b2d60db83',
              'usableWhileRiding': true,
              'icon': 'map',
              'howTo': 'https://t.me/opendash_official/18/52',
            },
          ],
        });
        final d = await Dash.boot(tester, profile, theme: skin, overrides: [
          catalogPublicKeyProvider.overrideWithValue(''),
          bundledCatalogProvider.overrideWithValue(json),
        ]);
        d.container.read(themeProvider.notifier).show(palette.palette);
        d.container.read(appLauncherOpenProvider.notifier).open();
        await d.settle();
        await tester.tap(find.byKey(const ValueKey('apps-group-ride')));
        await d.settle();
        expect(tester.takeException(), isNull);
        expect(d.textUnder(DashType.floor), isEmpty);
        final tile = d.rect('apps-tile-google-maps')!;
        final caption = d.rect('apps-tile-how-to-google-maps')!;
        expect(tile.width, greaterThanOrEqualTo(AppsSheet.icon));
        expect(tile.contains(caption.topLeft) && tile.contains(caption.bottomRight - const Offset(0.5, 0.5)), isTrue, reason: '$caption in $tile');
        expect(d.offCanvas(['apps-tile-google-maps', 'apps-tile-how-to-google-maps']), isEmpty);
      });
    }
  }
}
