import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/theme_rate_ask.dart';
import 'package:opendash/state/greeting_state.dart';
import 'package:opendash/state/prompt_turn.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/registry.dart';

import 'dashboard_layout_test.dart' show wcag;
import 'support.dart';

/// The rate-this-theme card over every theme on its night and day palette,
/// on both panels: nothing under the text floor, the stars and keys at the
/// touch floor, nothing cut short.
const rateRegions = ['theme-rate-title', 'theme-rate-body', 'theme-rate-stars', 'theme-rate-picked', 'theme-rate-never', 'theme-rate-later'];
const rateTaps = {'theme-rate-never', 'theme-rate-later', 'theme-rate-star-1', 'theme-rate-star-5'};

void main() {
  setUpAll(loadDashFonts);

  for (final theme in themeRegistry) {
    for (final palette in [theme.defaultNight, theme.defaultDay!]) {
      for (final profile in profiles) {
        testWidgets('${theme.id}: the rate card at ${profile.name} on ${palette.id}', (tester) async {
          final d = await Dash.boot(tester, profile, theme: theme, overrides: [
            themeRateAskShownProvider.overrideWithValue(theme.id),
            promptTurnProvider.overrideWithValue(DashPrompt.themeRating),
          ]);
          d.container.read(themeProvider.notifier).setTheme(palette.palette);
          d.vehicle.setVehicleState(VehicleState.parked);
          await tester.pump(GreetingNotifier.showFor);
          await d.settle();
          expect(tester.takeException(), isNull);
          for (final id in rateRegions) {
            expect(d.rect(id), isNotNull, reason: id);
          }
          expect(d.overlaps(rateRegions), isEmpty);
          expect(d.offCanvas([...rateRegions, 'theme-rate-card']), isEmpty);
          final texts = find.descendant(of: find.byKey(const ValueKey('theme-rate-card')), matching: find.byType(RichText)).evaluate();
          final small = [
            for (final t in texts)
              if (((t.widget as RichText).text.style?.fontSize ?? 0) < DashType.floor) (t.widget as RichText).text.toPlainText(),
          ];
          expect(small, isEmpty);
          for (final t in texts) {
            expect((t.renderObject! as RenderParagraph).didExceedMaxLines, isFalse);
          }
          for (final id in rateTaps) {
            final r = d.rect(id)!;
            expect(r.width, greaterThanOrEqualTo(DashTouch.min - 1), reason: '$id width');
            expect(r.height, greaterThanOrEqualTo(DashTouch.control - 1), reason: '$id height');
            expect(find.byKey(ValueKey(id)).hitTestable(), findsOneWidget, reason: id);
          }
          // A star picked: Rate comes in, everything still fits.
          await tester.tap(find.byKey(const ValueKey('theme-rate-star-4')));
          await d.settle();
          final picked = [...rateRegions, 'theme-rate-send'];
          for (final id in picked) {
            expect(d.rect(id), isNotNull, reason: id);
          }
          expect(d.overlaps(picked), isEmpty);
          expect(d.offCanvas([...picked, 'theme-rate-card']), isEmpty);
          for (final id in const ['theme-rate-send', 'theme-rate-later', 'theme-rate-never']) {
            expect(d.rect(id)!.height, greaterThanOrEqualTo(DashTouch.control - 1), reason: id);
            expect(find.byKey(ValueKey(id)).hitTestable(), findsOneWidget, reason: id);
          }
          final p = d.container.read(uiThemeProvider);
          expect(wcag(p.bone, p.inkLift), greaterThanOrEqualTo(4.5), reason: 'its words on its card');
        });
      }
    }
  }
}
