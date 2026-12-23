import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'card_actions.dart';
import '../../services/analytics_logger.dart';
import '../../state/active_theme.dart';
import '../../state/theme_rate_ask.dart';
import '../../state/theme_state.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';

/// Asks the rider to rate the theme they keep (`themeRateAskShownProvider`):
/// a tap on a star picks the rating, Rate sends it and closes the card at
/// once; the vote goes out behind it ([ThemeRateAsk.rate]). Not now asks about this
/// theme again in [ThemeRateAsk.again]; Don't ask again ends it for this theme.
class ThemeRateCard extends ConsumerStatefulWidget {
  const ThemeRateCard({super.key});

  static String title(String name) => 'Enjoying $name?';
  static const body = 'Rate it for other riders: the theme gallery shows the best-liked themes first. '
      'You can change your rating any time in Settings → Display → Themes.';

  @override
  ConsumerState<ThemeRateCard> createState() => _ThemeRateCardState();
}

class _ThemeRateCardState extends ConsumerState<ThemeRateCard> {
  /// The stars picked, not yet sent: a tap on a star only picks, so a
  /// stray tap is no vote; Rate sends (owner, 2026-12-23).
  int _picked = 0;
  String? _for;

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(themeRateAskShownProvider);
    if (id == null) return const SizedBox.shrink();
    if (_for != id) {
      _for = id;
      _picked = 0;
    }
    final p = ref.watch(uiThemeProvider);
    final name = ref.watch(activeSkinProvider).name;
    final ask = ref.read(themeRateAskProvider.notifier);
    return Positioned(
      left: 200,
      right: 200,
      top: 150,
      child: Container(
        key: const ValueKey('theme-rate-card'),
        padding: const EdgeInsets.all(28),
        decoration: DashModal.card(palette: p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(ThemeRateCard.title(name), key: const ValueKey('theme-rate-title'), maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.value(30, color: p.bone)),
            const SizedBox(height: 10),
            Text(ThemeRateCard.body, key: const ValueKey('theme-rate-body'), style: DashText.caption(22, color: p.bone)),
            const SizedBox(height: 16),
            Row(
              key: const ValueKey('theme-rate-stars'),
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var star = 1; star <= 5; star++)
                  GestureDetector(
                    key: ValueKey('theme-rate-star-$star'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      uiTap('theme-rate-star', {'stars': star});
                      setState(() => _picked = star);
                    },
                    child: SizedBox(
                      width: DashTouch.min,
                      height: DashTouch.control,
                      child: Icon(star <= _picked ? Icons.star_rounded : Icons.star_outline_rounded, size: 44, color: p.bone),
                    ),
                  ),
              ],
            ),
            Text(
              _picked == 0 ? 'Tap a star to pick your rating.' : '$_picked of 5. Tap Rate to send it.',
              key: const ValueKey('theme-rate-picked'),
              style: DashText.caption(DashType.floor, color: p.ash),
            ),
            const SizedBox(height: 12),
            if (_picked == 0)
              CardActions(
                links: [(id: 'theme-rate-never', label: "Don't ask again", onTap: () => ask.never(id))],
                primary: (id: 'theme-rate-later', label: 'Not now', onTap: () => ask.later(id)),
              )
            else
              CardActions(
                links: [
                  (id: 'theme-rate-never', label: "Don't ask again", onTap: () => ask.never(id)),
                  (id: 'theme-rate-later', label: 'Not now', onTap: () => ask.later(id)),
                ],
                // Closes the card at once; the vote goes out behind it.
                primary: (id: 'theme-rate-send', label: 'Rate', onTap: () => unawaited(ask.rate(id, _picked))),
              ),
          ],
        ),
      ),
    );
  }
}
