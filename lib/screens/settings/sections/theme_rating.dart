import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/theme_ratings.dart';
import '../../../theme/colors.dart';
import '../../../theme/tokens.dart';
import '../../../theme/typography.dart';
import '../widgets.dart' show SectionHeader;

/// Whether [themeId] can be rated here at all: only a theme the server
/// takes a vote for.
bool ratable(ThemeRatingsState ratings, String themeId) =>
    themeRatingsEnabled && ratings.rated.contains(ratingIdOf(themeId));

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
        Text(
          '${summary.average.toStringAsFixed(1)} · ${summary.count} '
          '${summary.count == 1 ? 'rating' : 'ratings'}',
          style: style,
        ),
      ],
    );
  }
}

/// Under the kept theme: one tap on a star is the rider's vote, and a
/// later tap changes it.
class ThemeRatingPanel extends ConsumerStatefulWidget {
  const ThemeRatingPanel({super.key, required this.themeId, required this.name});
  final String themeId;
  final String name;

  @override
  ConsumerState<ThemeRatingPanel> createState() => _ThemeRatingPanelState();
}

class _ThemeRatingPanelState extends ConsumerState<ThemeRatingPanel> {
  int _sending = 0;
  String? _status;
  bool _error = false;

  @override
  void didUpdateWidget(covariant ThemeRatingPanel old) {
    super.didUpdateWidget(old);
    if (old.themeId != widget.themeId) {
      _sending = 0;
      _status = null;
      _error = false;
    }
  }

  Future<void> _rate(int stars) async {
    HapticFeedback.selectionClick();
    setState(() {
      _sending = stars;
      _status = null;
      _error = false;
    });
    final error = await ref
        .read(themeRatingsProvider.notifier)
        .rate(widget.themeId, stars);
    if (!mounted) return;
    setState(() {
      _sending = 0;
      _error = error != null;
      _status = error ?? 'Thanks. You can change it any time.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final ratings = ref.watch(themeRatingsProvider);
    if (!ratable(ratings, widget.themeId)) return const SizedBox.shrink();
    final id = ratingIdOf(widget.themeId);
    final mine = ratings.votes[id];
    final shown = _sending > 0 ? _sending : mine ?? 0;
    final busy = _sending > 0 || ratings.submitting;
    final summary = ratings.summaries[id];
    return Column(
      key: const ValueKey('theme-rating'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        SectionHeader(mine == null ? 'Rate ${widget.name}' : 'Your rating'),
        Row(
          children: [
            for (var star = 1; star <= 5; star++)
              GestureDetector(
                key: ValueKey('rate-star-$star'),
                behavior: HitTestBehavior.opaque,
                onTap: busy ? null : () => _rate(star),
                child: SizedBox(
                  width: DashTouch.control,
                  height: DashTouch.control,
                  child: Icon(
                    star <= shown
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    size: 40,
                    color: busy && star <= shown
                        ? DashColors.ash
                        : DashColors.bone,
                  ),
                ),
              ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                busy
                    ? 'Sending…'
                    : summary == null
                    ? (ratings.loading
                          ? 'Loading ratings…'
                          : ratings.error != null
                          ? 'Ratings are not reachable now'
                          : 'No ratings yet')
                    : 'Riders: ${summary.average.toStringAsFixed(1)} from '
                          '${summary.count} '
                          '${summary.count == 1 ? 'rating' : 'ratings'}',
                style: DashText.caption(DashType.floor, color: DashColors.ash),
              ),
            ),
          ],
        ),
        if (_status case final s?)
          Text(
            s,
            key: const ValueKey('theme-rating-status'),
            style: DashText.caption(
              DashType.floor,
              color: _error ? DashColors.warning : DashColors.bone,
            ),
          ),
        Text(
          'One vote per scooter and phone. Nothing about your scooter is sent.',
          style: DashText.caption(DashType.floor, color: DashColors.ash),
        ),
      ],
    );
  }
}
