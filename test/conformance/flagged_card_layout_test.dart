import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/greeting_state.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/widgets/overlays/flagged_app_card.dart';

import 'dashboard_layout_test.dart' show wcag;
import 'support.dart';

/// The card for an installed app the catalogue flags, with a long reason
/// and what removing it leaves, over every theme on its night and day
/// palette, on both panels, with Keep it counting down and once it may be
/// pressed: nothing under the text floor, keys at the touch floor, nothing
/// cut short or off the glass.
const flaggedRegions = ['flagged-card-title', 'flagged-card-body', 'flagged-card-leaves', 'flagged-card-not-now', 'flagged-card-see', 'flagged-card-keep', 'flagged-card-remove'];
const flaggedTaps = ['flagged-card-not-now', 'flagged-card-see', 'flagged-card-keep', 'flagged-card-remove'];

void main() {
  setUpAll(loadDashFonts);

  const key = 'abababababababababababababababababababababababababababababababab';
  String catalog() {
    final doc = jsonDecode(File('test/fixtures/catalog/bundled.json').readAsStringSync()) as Map<String, Object?>;
    return jsonEncode({
      ...doc,
      'flagged': [
        {
          'id': 'wide',
          'name': 'Mmm Wide Mods Home',
          'reason': ('Mmm wide words ' * 14).trim(),
          'leavesChanged': ('Removing it does not undo what it changed, mmm ' * 3).trim(),
          'severity': 'remove',
          'signers': [key],
        },
      ],
    });
  }

  for (final theme in themeRegistry) {
    for (final palette in [theme.defaultNight, theme.defaultDay!]) {
      for (final profile in profiles) {
        testWidgets('${theme.id}: the flagged-app card at ${profile.name} on ${palette.id}', (tester) async {
          final platform = MockPlatformService()..addLaunchable(const InstalledApp(package: 'com.wide.mods', label: 'Mods', signers: [key]));
          final d = await Dash.boot(tester, profile, theme: theme, overrides: [
            platformServiceProvider.overrideWithValue(platform),
            bundledCatalogProvider.overrideWithValue(catalog()),
          ]);
          d.container.read(themeProvider.notifier).setTheme(palette.palette);
          d.vehicle.setVehicleState(VehicleState.parked);
          await tester.pump(GreetingNotifier.showFor);
          await d.settle();
          // Seen afresh: Keep it counts down from the start.
          d.container.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
          await tester.pump();
          d.container.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
          await d.settle();

          void check(String state) {
            expect(tester.takeException(), isNull);
            for (final id in flaggedRegions) {
              expect(d.rect(id), isNotNull, reason: '$id $state');
            }
            expect(d.overlaps(flaggedRegions), isEmpty, reason: state);
            expect(d.offCanvas([...flaggedRegions, 'flagged-card']), isEmpty, reason: state);
            final small = [
              for (final t in find.descendant(of: find.byKey(const ValueKey('flagged-card')), matching: find.byType(RichText)).evaluate())
                if (((t.widget as RichText).text.style?.fontSize ?? 0) < DashType.floor) (t.widget as RichText).text.toPlainText(),
            ];
            expect(small, isEmpty, reason: state);
            for (final id in flaggedTaps) {
              final r = d.rect(id)!;
              expect(r.width, greaterThanOrEqualTo(DashTouch.min - 1), reason: '$id width $state');
              expect(r.height, greaterThanOrEqualTo(DashTouch.control - 1), reason: '$id height $state');
              expect(find.byKey(ValueKey(id)).hitTestable(), findsOneWidget, reason: '$id $state');
            }
            for (final id in ['flagged-card-title', 'flagged-card-body', 'flagged-card-leaves']) {
              final p = tester.renderObject<RenderParagraph>(find.descendant(of: find.byKey(ValueKey(id)), matching: find.byType(RichText)));
              expect(p.didExceedMaxLines, isFalse, reason: id);
            }
            final card = d.container.read(uiThemeProvider);
            expect(wcag(card.bone, card.inkLift), greaterThanOrEqualTo(4.5), reason: 'its words on its card');
            expect(wcag(card.ash, card.inkLift), greaterThanOrEqualTo(4.5), reason: 'the dimmed Keep it and the links');
          }

          expect(find.textContaining('Keep it · '), findsOneWidget);
          check('counting');
          await tester.pump(FlaggedAppCard.keepHoldRemove);
          await tester.pump(const Duration(seconds: 1));
          expect(find.text('Keep it'), findsOneWidget);
          check('ready');
        });
      }
    }
  }
}
