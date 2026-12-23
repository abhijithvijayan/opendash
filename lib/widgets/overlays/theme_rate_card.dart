import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'card_actions.dart';
import '../../services/analytics_logger.dart';
import '../../state/active_theme.dart';
import '../../state/theme_rate_ask.dart';
import '../../state/theme_ratings.dart';
import '../../state/theme_state.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';

/// Asks the rider to rate the theme they keep (`themeRateAskShownProvider`):
/// one tap on a star is the vote, as in Customise. Not now asks about this
/// theme again in [ThemeRateAsk.again]; Don't ask again ends it for good.
class ThemeRateCard extends ConsumerStatefulWidget {
  const ThemeRateCard({super.key});

  static String title(String name) => 'Enjoying $name?';
  static const body = 'Rate it for other riders: the theme gallery shows the best-liked themes first. '
      'You can change your rating any time in Settings → Display → Themes.';

  @override
  ConsumerState<ThemeRateCard> createState() => _ThemeRateCardState();
}

class _ThemeRateCardState extends ConsumerState<ThemeRateCard> {
  int _sending = 0;
  String? _error;

  Future<void> _rate(String id, int stars) async {
    HapticFeedback.selectionClick();
    uiTap('theme-rate-star', {'stars': stars});
    setState(() {
      _sending = stars;
      _error = null;
    });
    final error = await ref.read(themeRatingsProvider.notifier).rate(id, stars);
    if (!mounted) return;
    if (error == null) ref.read(themeRateAskProvider.notifier).rated();
    setState(() {
      _sending = 0;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(themeRateAskShownProvider);
    if (id == null) return const SizedBox.shrink();
    final p = ref.watch(uiThemeProvider);
    final name = ref.watch(activeSkinProvider).name;
    final ask = ref.read(themeRateAskProvider.notifier);
    final busy = _sending > 0;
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
              children: [
                for (var star = 1; star <= 5; star++)
                  GestureDetector(
                    key: ValueKey('theme-rate-star-$star'),
                    behavior: HitTestBehavior.opaque,
                    onTap: busy ? null : () => _rate(id, star),
                    child: SizedBox(
                      width: DashTouch.min,
                      height: DashTouch.control,
                      child: Icon(star <= _sending ? Icons.star_rounded : Icons.star_outline_rounded, size: 44, color: busy ? p.ash : p.bone),
                    ),
                  ),
                const SizedBox(width: 16),
                if (busy || _error != null)
                  Expanded(
                    child: Text(
                      busy ? 'Sending…' : _error!,
                      key: const ValueKey('theme-rate-status'),
                      maxLines: 2,
                      style: DashText.caption(DashType.floor, color: p.ash),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            CardActions(
              links: [(id: 'theme-rate-never', label: "Don't ask again", onTap: ask.never)],
              primary: (id: 'theme-rate-later', label: 'Not now', onTap: () => ask.later(id)),
            ),
          ],
        ),
      ),
    );
  }
}
