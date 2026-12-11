import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/analytics_logger.dart';
import '../../state/theme_trial.dart';
import '../../state/strip_edge.dart';
import '../../state/theme_state.dart';
import '../status_bar/status_bar.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../themes/registry.dart';

/// "Keep this theme?" while one is on trial. Core's, drawn above any theme
/// and under every alert and safety layer.
class ThemeTrialBar extends ConsumerWidget {
  const ThemeTrialBar({super.key});

  static const height = 128.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trial = ref.watch(themeTrialProvider);
    if (trial == null) return const SizedBox.shrink();
    final footer = ref.watch(footerSignalsProvider);
    return Positioned(
      left: 160,
      right: 160,
      // A theme on trial with its strip at the bottom shows the strip.
      top: footer ? 94 : null,
      bottom: footer ? null : ref.watch(stripAtBottomProvider) ? 24 + StatusBar.height : 24,
      height: height,
      // A new trial is a new bar, so its timer starts full.
      child: _Bar(key: ValueKey('${trial.from}>${trial.to}'), trial: trial),
    );
  }
}

class _Bar extends ConsumerStatefulWidget {
  const _Bar({super.key, required this.trial});
  final ThemeTrial trial;

  @override
  ConsumerState<_Bar> createState() => _BarState();
}

class _BarState extends ConsumerState<_Bar>
    with SingleTickerProviderStateMixin {
  // The notifier's one-second tick decides when the trial ends; this only
  // draws the time left, smoothly, from where the trial stands.
  late final AnimationController _left;

  @override
  void initState() {
    super.initState();
    final s = widget.trial.secondsLeft;
    _left = AnimationController(
      vsync: this,
      value: s / ThemeTrialNotifier.length,
    )..animateTo(0, duration: Duration(seconds: s));
  }

  @override
  void dispose() {
    _left.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final trial = widget.trial;
    final p = ref.watch(uiThemeProvider);
    final accent = ref.watch(modeAccentProvider);
    final trialNotifier = ref.read(themeTrialProvider.notifier);
    final fromThemeLibrary =
        trial.source == 'picker' || trial.source == 'gallery';
    Widget button(
      String id,
      String label,
      VoidCallback onTap, {
      bool primary = false,
      double width = 180,
    }) => GestureDetector(
      key: ValueKey(id),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        uiTap(id);
        onTap();
      },
      child: Container(
        width: width,
        height: DashTouch.min,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: primary ? p.bone : p.slate,
          borderRadius: BorderRadius.circular(DashRadius.card),
        ),
        child: Text(
          label,
          style: DashText.value(26, color: primary ? p.ink : p.bone),
        ),
      ),
    );
    return Container(
      key: const ValueKey('theme-trial-bar'),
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
                      Text(
                        'Trying ${themeById(trial.to).name}',
                        style: DashText.value(28, color: p.bone),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Keep saves it. Otherwise ${themeById(trial.from).name} returns in ${trial.secondsLeft} s.',
                        key: const ValueKey('theme-trial-countdown'),
                        style: DashText.caption(22, color: p.ash),
                      ),
                    ],
                  ),
                ),
                button(
                  'theme-trial-back',
                  fromThemeLibrary ? 'Back to themes' : 'Go back',
                  trialNotifier.goBack,
                  width: fromThemeLibrary ? 220 : 180,
                ),
                const SizedBox(width: 16),
                button(
                  'theme-trial-keep',
                  'Keep',
                  trialNotifier.keep,
                  primary: true,
                ),
              ],
            ),
          ),
          // The time left, draining from the right along the bar's foot.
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
                  key: const ValueKey('theme-trial-progress'),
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
