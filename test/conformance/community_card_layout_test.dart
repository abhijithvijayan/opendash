import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/community_ask.dart';
import 'package:opendash/state/greeting_state.dart';
import 'package:opendash/state/prompt_turn.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/registry.dart';

import 'dashboard_layout_test.dart' show wcag;
import 'support.dart';

/// The community card over every theme on its night and day palette, on
/// both panels: nothing under the text floor, keys at the touch floor,
/// nothing cut short, the code whole on the card.
const communityRegions = ['community-code', 'community-title', 'community-body', 'community-never', 'community-later', 'community-joined'];
const communityTaps = {'community-never', 'community-later', 'community-joined'};

void main() {
  setUpAll(loadDashFonts);

  for (final theme in themeRegistry) {
    for (final palette in [theme.defaultNight, theme.defaultDay!]) {
      for (final profile in profiles) {
        testWidgets('${theme.id}: the community card at ${profile.name} on ${palette.id}', (tester) async {
          final d = await Dash.boot(tester, profile, theme: theme, overrides: [
            communityAskShownProvider.overrideWithValue('https://t.me/opendash_official'),
            promptTurnProvider.overrideWithValue(DashPrompt.community),
          ]);
          d.container.read(themeProvider.notifier).setTheme(palette.palette);
          d.vehicle.setVehicleState(VehicleState.parked);
          await tester.pump(GreetingNotifier.showFor);
          await d.settle();
          expect(tester.takeException(), isNull);
          for (final id in communityRegions) {
            expect(d.rect(id), isNotNull, reason: id);
          }
          expect(d.overlaps(communityRegions), isEmpty);
          expect(d.offCanvas([...communityRegions, 'community-card']), isEmpty);
          final texts = find.descendant(of: find.byKey(const ValueKey('community-card')), matching: find.byType(RichText)).evaluate();
          final small = [
            for (final t in texts)
              if (((t.widget as RichText).text.style?.fontSize ?? 0) < DashType.floor) (t.widget as RichText).text.toPlainText(),
          ];
          expect(small, isEmpty);
          for (final t in texts) {
            expect((t.renderObject! as RenderParagraph).didExceedMaxLines, isFalse);
          }
          for (final id in communityTaps) {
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
