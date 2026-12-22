import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/greeting_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/prompt_turn.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/update_offer.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/registry.dart';

import 'dashboard_layout_test.dart' show wcag;
import 'support.dart';

/// The update cards at their longest (a long version name; three-digit
/// days), over every theme on its night and day palette, on both panels:
/// nothing under the text floor, keys at the touch floor, nothing cut
/// short, words readable on the card.
const updateRegions = ['update-title', 'update-notes', 'update-later', 'update-install'];
const nudgeRegions = ['update-nudge-title', 'update-nudge-body', 'update-nudge-later', 'update-nudge-wifi'];
const updateTaps = {'update-notes', 'update-later', 'update-install', 'update-nudge-later', 'update-nudge-wifi', 'update-nudge-download'};

void main() {
  setUpAll(loadDashFonts);
  final longest = OtaRelease(version: '10.10.10-beta.10', build: 1010100, sha256: 'c0ffee', apkUrl: '', notes: 'Notes.');

  for (final theme in themeRegistry) {
    for (final palette in [theme.defaultNight, theme.defaultDay!]) {
      for (final profile in profiles) {
        for (final (name, card, regions, overrides) in [
          ('ready', 'update-card', updateRegions, [updateCardProvider.overrideWithValue(longest), promptTurnProvider.overrideWithValue(DashPrompt.update)]),
          ('stale', 'update-nudge-card', nudgeRegions, [updateNudgeCardProvider.overrideWithValue(365), promptTurnProvider.overrideWithValue(DashPrompt.updateNudge)]),
          (
            'available',
            'update-nudge-card',
            [...nudgeRegions, 'update-nudge-download'],
            [
              updateAvailableCardProvider.overrideWithValue(OtaRelease(version: '10.10.10-beta.10', build: 1010100, sha256: 'c0ffee', apkUrl: '', size: 147003774)),
              promptTurnProvider.overrideWithValue(DashPrompt.updateNudge),
            ],
          ),
        ]) {
          testWidgets('${theme.id}: the $name update card at ${profile.name} on ${palette.id}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: theme, overrides: overrides);
            d.container.read(themeProvider.notifier).setTheme(palette.palette);
            d.vehicle.setVehicleState(VehicleState.parked);
            await tester.pump(GreetingNotifier.showFor);
            await d.settle();
            expect(tester.takeException(), isNull);
            for (final id in regions) {
              expect(d.rect(id), isNotNull, reason: id);
            }
            expect(d.overlaps(regions), isEmpty);
            expect(d.offCanvas([...regions, card]), isEmpty);
            final texts = find.descendant(of: find.byKey(ValueKey(card)), matching: find.byType(RichText)).evaluate();
            final small = [
              for (final t in texts)
                if (((t.widget as RichText).text.style?.fontSize ?? 0) < DashType.floor) (t.widget as RichText).text.toPlainText(),
            ];
            expect(small, isEmpty);
            for (final t in texts) {
              expect((t.renderObject! as RenderParagraph).didExceedMaxLines, isFalse);
            }
            for (final id in regions.where(updateTaps.contains)) {
              final r = d.rect(id)!;
              expect(r.width, greaterThanOrEqualTo(DashTouch.min - 1), reason: '$id width');
              expect(r.height, greaterThanOrEqualTo(DashTouch.control - 1), reason: '$id height');
              expect(find.byKey(ValueKey(id)).hitTestable(), findsOneWidget, reason: id);
            }
            final p = d.container.read(uiThemeProvider);
            expect(wcag(p.bone, p.inkLift), greaterThanOrEqualTo(4.5), reason: 'its words on its card');
          });
        }
      }
    }
  }
}
