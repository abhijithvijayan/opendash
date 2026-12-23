import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/theme_ratings.dart';
import '../../../theme/colors.dart';
import '../../../theme/tokens.dart';
import '../../../theme/typography.dart';
import '../../../services/analytics_logger.dart' show uiTap;
import '../widgets.dart' show PrimaryButton;

/// Whether [themeId] can be rated here at all: only a theme the server
/// takes a vote for.
bool ratable(ThemeRatingsState ratings, String themeId) =>
    RatingGate.on() && ratings.rated.contains(ratingIdOf(themeId));

abstract final class RatingGate {
  /// [themeRatingsEnabled]: a build without the usage address cannot rate;
  /// tests and screenshots stand in for a release.
  @visibleForTesting
  static bool Function() on = () => themeRatingsEnabled;
}

/// "★ 4.3 · 12 ratings" under a theme card; nothing for a theme no one can
/// rate or no one has.
class RatingLine extends ConsumerWidget {
  const RatingLine(this.themeId, {super.key});
  final String themeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ratings = ref.watch(themeRatingsProvider);
    // Nothing is rated yet (or the ratings have not come): no card has the
    // line. Once any has, every card keeps the line's height, so the cards
    // of a row stay level whether or not each is rated (owner, 2026-12-21).
    if (ratings.summaries.isEmpty) return const SizedBox.shrink();
    final style = DashText.caption(DashType.floor, color: DashColors.ash);
    final summary = ratable(ratings, themeId) ? ratings.summaries[ratingIdOf(themeId)] : null;
    if (summary == null) {
      return Text(ratable(ratings, themeId) ? 'No ratings yet' : ' ', key: ValueKey('rating-none-$themeId'), maxLines: 1, style: style);
    }
    return Row(
      key: ValueKey('rating-line-$themeId'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.star_rounded, size: 20, color: DashColors.bone),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            '${summary.average.toStringAsFixed(1)} · ${summary.count} '
            '${summary.count == 1 ? 'rating' : 'ratings'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ],
    );
  }
}

/// On the card of the theme on the dash (owner, 2026-12-23): a tap on a
/// star picks, Rate sends the pick, so a stray tap is no vote. The rider's
/// vote can be changed any time the same way. Nothing for a theme that
/// cannot be rated.
class ThemeRatingRow extends ConsumerStatefulWidget {
  const ThemeRatingRow({super.key, required this.themeId});
  final String themeId;

  @override
  ConsumerState<ThemeRatingRow> createState() => _ThemeRatingRowState();
}

class _ThemeRatingRowState extends ConsumerState<ThemeRatingRow> {
  int _picked = 0;
  bool _sending = false;
  String? _status;
  bool _error = false;

  @override
  void didUpdateWidget(covariant ThemeRatingRow old) {
    super.didUpdateWidget(old);
    if (old.themeId != widget.themeId) {
      _picked = 0;
      _sending = false;
      _status = null;
      _error = false;
    }
  }

  Future<void> _send(int stars) async {
    setState(() {
      _sending = true;
      _status = null;
      _error = false;
    });
    final error = await ref.read(themeRatingsProvider.notifier).rate(widget.themeId, stars);
    if (!mounted) return;
    setState(() {
      _sending = false;
      _error = error != null;
      _status = error ?? 'Thanks. You can change it any time.';
      if (error == null) _picked = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ratings = ref.watch(themeRatingsProvider);
    if (!ratable(ratings, widget.themeId)) return const SizedBox.shrink();
    final id = ratingIdOf(widget.themeId);
    final mine = ratings.votes[id];
    final shown = _picked > 0 ? _picked : mine ?? 0;
    final pending = _picked > 0 && _picked != mine;
    final summary = ratings.summaries[id];
    final riders = summary == null
        ? (ratings.loading ? 'Loading ratings…' : ratings.error != null ? 'Ratings are not reachable now' : 'No ratings yet')
        : 'Riders: ${summary.average.toStringAsFixed(1)} from ${summary.count} ${summary.count == 1 ? 'rating' : 'ratings'}';
    final line = _sending
        ? 'Sending…'
        : _status ?? (pending ? '$_picked of 5. Tap Rate to send it.' : mine != null ? 'Your rating: $mine of 5 · $riders' : 'Tap a star to rate · $riders');
    return Column(
      key: const ValueKey('theme-rating'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var star = 1; star <= 5; star++)
              GestureDetector(
                key: ValueKey('rate-star-$star'),
                behavior: HitTestBehavior.opaque,
                onTap: _sending
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        uiTap('theme-rating-star', {'stars': star});
                        setState(() {
                          _picked = star;
                          _status = null;
                        });
                      },
                child: SizedBox(
                  width: DashTouch.min,
                  height: DashTouch.control,
                  child: Icon(star <= shown ? Icons.star_rounded : Icons.star_outline_rounded, size: 40, color: _sending ? DashColors.ash : DashColors.bone),
                ),
              ),
            if (pending && !_sending) ...[
              const SizedBox(width: 12),
              PrimaryButton('Rate', key: const ValueKey('current-theme-rate'), onTap: () => _send(_picked)),
            ],
          ],
        ),
        Text(
          line,
          key: const ValueKey('theme-rating-line'),
          maxLines: 2,
          style: DashText.caption(DashType.floor, color: _error ? DashColors.warning : DashColors.ash),
        ),
      ],
    );
  }
}
