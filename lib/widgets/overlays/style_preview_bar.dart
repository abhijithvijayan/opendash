import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/analytics_logger.dart';
import '../../state/active_theme.dart';
import '../../state/strip_edge.dart';
import '../../state/theme_state.dart';
import '../status_bar/status_bar.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';

/// "Showing Glacier Dark" over "Kept for the night · Light returns in 12 s" while a style of the other half of the
/// day is previewed with Appearance on Auto, in the theme trial bar's place
/// and manner, with one key to bring Auto's side back now.
class StylePreviewBar extends ConsumerWidget {
  const StylePreviewBar({super.key});

  static const height = 112.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(stylePreviewProvider);
    if (preview == null) return const SizedBox.shrink();
    return Positioned(
      left: 240,
      right: 240,
      bottom: ref.watch(stripAtBottomProvider) ? 24 + StatusBar.height : 24,
      height: height,
      // A new pick is a new bar, so its drain starts full.
      child: _Bar(key: ValueKey(preview.run), preview: preview),
    );
  }
}

class _Bar extends ConsumerStatefulWidget {
  const _Bar({super.key, required this.preview});
  final StylePreview preview;

  @override
  ConsumerState<_Bar> createState() => _BarState();
}

class _BarState extends ConsumerState<_Bar> with SingleTickerProviderStateMixin {
  // The notifier's tick decides when the preview ends; this only draws the
  // time left, smoothly.
  late final AnimationController _left;

  @override
  void initState() {
    super.initState();
    final s = widget.preview.secondsLeft;
    _left = AnimationController(vsync: this, value: s / StylePreviewNotifier.length)
      ..animateTo(0, duration: Duration(seconds: s));
  }

  @override
  void dispose() {
    _left.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview;
    final p = ref.watch(uiThemeProvider);
    final accent = ref.watch(modeAccentProvider);
    return Container(
      key: const ValueKey('style-preview-bar'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.inkLift,
        borderRadius: BorderRadius.circular(DashRadius.card),
        border: Border.all(color: p.slate, width: 2),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // The name alone on its line: with the count beside it
                      // a long name pushed the seconds off the bar's end.
                      Text(
                        'Showing ${styleName(ref.watch(activeSkinProvider), preview.style)}',
                        key: const ValueKey('style-preview-name'),
                        style: DashText.value(28, color: p.bone),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${preview.light ? 'Kept for the day' : 'Kept for the night'} · ${preview.returning} returns in ${preview.secondsLeft} s',
                        key: const ValueKey('style-preview-countdown'),
                        style: DashText.caption(22, color: p.ash),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  key: const ValueKey('style-preview-end'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    uiTap('style-preview-end');
                    ref.read(stylePreviewProvider.notifier).end('rider');
                  },
                  child: Container(
                    width: 180,
                    height: DashTouch.min,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: p.slate, borderRadius: BorderRadius.circular(DashRadius.card)),
                    child: Text('${preview.returning} now', style: DashText.value(26, color: p.bone)),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 6,
            child: ColoredBox(
              color: p.slate,
              child: AnimatedBuilder(
                animation: _left,
                builder: (_, _) => FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: _left.value,
                  child: ColoredBox(color: accent),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
