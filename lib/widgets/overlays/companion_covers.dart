import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/analytics_logger.dart';
import '../../state/companion_setup.dart';
import '../../state/prompt_surface.dart';
import '../../state/riding_lockout.dart';
import '../../state/screen_state.dart';
import '../../state/theme_state.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';

/// "Finishing setup from your phone" while the phone's handoffs are on their
/// way (`companionSetupProvider`): over the terms and the dashboard, under
/// every warning and safety layer. Starting up, in Park or charging only,
/// never on the move or at the lock screen.
class CompanionSetupCover extends ConsumerWidget {
  const CompanionSetupCover({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cover = ref.watch(companionSetupProvider);
    final screen = ref.watch(screenStateProvider);
    final visible = cover != null &&
        !ref.watch(ridingLockoutProvider) &&
        ref.watch(ownScreenVisibleProvider) &&
        (screen == ScreenState.booting || screen == ScreenState.parked || screen == ScreenState.charging);
    if (!visible) return const SizedBox.shrink();
    final p = ref.watch(uiThemeProvider);
    return _Cover(
      key: const ValueKey('companion-setup-cover'),
      title: 'Finishing setup from your phone…',
      line: 'OpenDash is taking what you chose in the companion app.',
      action: cover.canSkip
          ? GestureDetector(
              key: const ValueKey('companion-setup-skip'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.lightImpact();
                uiTap('companion-setup-skip', {'waiting': cover.waiting.length});
                ref.read(companionSetupProvider.notifier).skip();
              },
              child: Container(
                height: DashTouch.min,
                padding: const EdgeInsets.symmetric(horizontal: 36),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: p.slate, borderRadius: BorderRadius.circular(DashRadius.card)),
                child: Text('Continue without phone', style: DashText.value(26, color: p.bone)),
              ),
            )
          : null,
    );
  }
}

/// "Updating OpenDash from your phone" for the seconds before the phone
/// stops OpenDash to install over it (`companionUpdatingProvider`).
class CompanionUpdatingCover extends ConsumerWidget {
  const CompanionUpdatingCover({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final screen = ref.watch(screenStateProvider);
    final visible = ref.watch(companionUpdatingProvider) &&
        !ref.watch(ridingLockoutProvider) &&
        screen != ScreenState.locked &&
        screen != ScreenState.sleep;
    if (!visible) return const SizedBox.shrink();
    return const _Cover(
      key: ValueKey('companion-updating-cover'),
      title: 'Updating OpenDash from your phone…',
      line: 'The dashboard closes while it installs and comes back when it is done.',
    );
  }
}

class _Cover extends ConsumerWidget {
  const _Cover({super.key, required this.title, required this.line, this.action});
  final String title;
  final String line;
  final Widget? action;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    // Opaque all over: nothing under it answers a tap.
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: ColoredBox(
          color: p.ink,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, textAlign: TextAlign.center, style: DashText.value(36, color: p.bone)),
                const SizedBox(height: 16),
                Text(line, textAlign: TextAlign.center, style: DashText.caption(22, color: p.ash)),
                if (action != null) ...[
                  const SizedBox(height: 40),
                  action!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
