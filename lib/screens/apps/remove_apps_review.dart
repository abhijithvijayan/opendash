import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/app_surface.dart';
import '../../state/outside_apps.dart';
import '../../state/remove_apps.dart';
import '../../state/theme_state.dart';
import '../../theme/colors.dart';
import '../../theme/dash_theme.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import 'outside_apps_section.dart';

/// What the Not trusted group says first: how many apps OpenDash has not
/// checked, in plain words, and the way to review them. Kept apps are not
/// counted again.
class NotTrustedHeader extends ConsumerWidget {
  const NotTrustedHeader({super.key, required this.apps});
  final List<WarnedApp> apps;

  static String line(int open, int kept) {
    if (open == 0) {
      return kept == 1 ? 'You chose to keep the one app OpenDash hasn\'t checked.' : 'You chose to keep the $kept apps OpenDash hasn\'t checked.';
    }
    final count = open == 1 ? 'One app OpenDash hasn\'t checked.' : '$open apps OpenDash hasn\'t checked.';
    return '$count Some change scooter settings or run while you ride.';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    ref.watch(keptAppsProvider);
    final kept = ref.read(keptAppsProvider.notifier);
    final open = apps.where((w) => !kept.kept(w)).length;
    return Row(
      key: const ValueKey('flagged-header'),
      children: [
        Icon(Icons.warning_rounded, size: 32, color: DashColors.warning),
        const SizedBox(width: 16),
        Expanded(
          child: Text(line(open, apps.length - open), key: const ValueKey('flagged-count'), style: DashText.caption(22, color: theme.bone)),
        ),
        const SizedBox(width: 20),
        ReviewButton(
          key: const ValueKey('flagged-review'),
          label: 'Review and remove…',
          onTap: () => ref.read(removeAppsProvider.notifier).openReview(),
        ),
      ],
    );
  }
}

/// A button of the review, in the sheet's own look: [filled] for its one
/// main action, greyed and dead when [onTap] is null.
class ReviewButton extends ConsumerWidget {
  const ReviewButton({super.key, required this.label, required this.onTap, this.filled = false});
  final String label;
  final VoidCallback? onTap;
  final bool filled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    final on = onTap != null;
    final ink = !on ? theme.ash : (filled ? theme.ink : theme.bone);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: on
          ? () {
              HapticFeedback.lightImpact();
              onTap!();
            }
          : null,
      child: Container(
        height: DashTouch.control,
        constraints: const BoxConstraints(minWidth: DashTouch.min),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(
          color: filled && on ? theme.bone : theme.ink,
          borderRadius: BorderRadius.circular(DashRadius.button),
          border: filled && on ? null : Border.all(color: theme.slate, width: 1.5),
        ),
        child: Center(widthFactor: 1, child: Text(label, style: DashText.value(22, color: ink))),
      ),
    );
  }
}

/// The review: every app OpenDash warns about that Android can remove, why,
/// and a box to tick; none ticked to start with. Remove takes the ticked
/// ones through Android's own "Uninstall?" one at a time.
class RemoveReviewPanel extends ConsumerWidget {
  const RemoveReviewPanel({super.key, required this.surface});
  final AppSurface surface;

  static String progress(RemoveWalk walk) {
    if (walk.running) return 'Removing ${walk.at} of ${walk.total}. Android asks you to confirm each one.';
    final done = [
      if (walk.removed > 0) 'Removed ${walk.removed}.',
      if (walk.stopped == 'cancelled') 'You kept the last one, so OpenDash stopped there.',
      if (walk.stopped == 'stopped') 'Stopped.',
      if (walk.stopped == 'riding' || walk.stopped == 'locked') 'Stopped: remove apps when you are stopped and unlocked.',
      if (walk.stopped == 'timeout') 'Android did not answer, so OpenDash stopped there.',
      if (walk.stopped == 'not_opened') 'Android\'s uninstall did not open.',
    ];
    return done.isEmpty ? 'Nothing was removed.' : done.join(' ');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    final review = ref.watch(removeAppsProvider);
    ref.watch(outsideAppsProvider);
    ref.watch(keptAppsProvider);
    final notifier = ref.read(removeAppsProvider.notifier);
    final kept = ref.read(keptAppsProvider.notifier);
    final listed = notifier.listed;
    final rows = [...listed.where((w) => !kept.kept(w)), ...listed.where(kept.kept)];
    final n = review.selected.length;
    final walking = review.walking;
    return Column(
      key: const ValueKey('remove-review'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ReviewButton(key: const ValueKey('remove-back'), label: 'Back', onTap: walking ? null : notifier.closeReview),
            const SizedBox(width: 20),
            Expanded(
              child: Text('Apps OpenDash hasn\'t checked',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.title(24, color: theme.bone)),
            ),
            const SizedBox(width: 12),
            ReviewButton(key: const ValueKey('remove-select-all'), label: 'Select all', onTap: walking || rows.isEmpty ? null : notifier.selectAll),
            const SizedBox(width: 12),
            if (walking)
              ReviewButton(key: const ValueKey('remove-stop'), label: 'Stop after this one', onTap: notifier.stop)
            else
              ReviewButton(
                key: const ValueKey('remove-selected'),
                label: 'Remove selected ($n)',
                filled: true,
                onTap: n == 0
                    ? null
                    : () => surface == AppSurface.overlay ? notifier.handOverSelected() : notifier.removeSelected(),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          review.walk == null
              ? 'Android asks before it removes each app, and you can say no there. Nothing is removed without that.'
              : progress(review.walk!),
          key: const ValueKey('remove-status'),
          style: DashText.caption(20, color: theme.ash),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: rows.isEmpty
              ? Center(child: Text('Nothing left to review.', key: const ValueKey('remove-empty'), style: DashText.caption(22, color: theme.ash)))
              : ListView(
                  physics: const ClampingScrollPhysics(),
                  children: [
                    for (final (i, w) in rows.indexed) ...[
                      if (i > 0) Divider(color: theme.slate, height: 1, thickness: 1),
                      _Row(
                        app: w,
                        theme: theme,
                        ticked: review.selected.contains(w.app.package),
                        kept: kept.kept(w),
                        enabled: !walking,
                        onTick: () => notifier.toggle(w.app.package),
                        onKeep: () => notifier.keep(w),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.app,
    required this.theme,
    required this.ticked,
    required this.kept,
    required this.enabled,
    required this.onTick,
    required this.onKeep,
  });
  final WarnedApp app;
  final DashTheme theme;
  final bool ticked;
  final bool kept;
  final bool enabled;
  final VoidCallback onTick;
  final VoidCallback onKeep;

  @override
  Widget build(BuildContext context) {
    final pkg = app.app.package;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            key: ValueKey('remove-check-$pkg'),
            behavior: HitTestBehavior.opaque,
            onTap: enabled
                ? () {
                    HapticFeedback.selectionClick();
                    onTick();
                  }
                : null,
            child: SizedBox(
              width: DashTouch.min,
              height: DashTouch.min,
              child: Center(
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: ticked ? theme.bone : theme.ink,
                    borderRadius: BorderRadius.circular(DashRadius.chip),
                    border: Border.all(color: ticked ? theme.bone : theme.ash, width: 2),
                  ),
                  child: ticked ? Icon(Icons.check_rounded, size: 32, color: theme.ink) : null,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Padding(padding: const EdgeInsets.only(top: 12), child: InstalledAppIcon(pkg, label: app.app.label)),
          const SizedBox(width: 16),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.warning_rounded, size: 24, color: DashColors.warning),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(app.app.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.value(22, color: theme.bone)),
                      ),
                      if (kept) ...[
                        const SizedBox(width: 12),
                        Text('You kept it', key: ValueKey('remove-kept-$pkg'), style: DashText.caption(20, color: theme.ash)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(app.reason, key: ValueKey('remove-reason-$pkg'), style: DashText.caption(20, color: theme.bone)),
                  if (app.leavesChanged case final leaves?) ...[
                    const SizedBox(height: 4),
                    Text(leaves, key: ValueKey('remove-leaves-$pkg'), style: DashText.caption(20, color: theme.ash)),
                  ],
                ],
              ),
            ),
          ),
          if (!kept) ...[
            const SizedBox(width: 12),
            ReviewButton(key: ValueKey('remove-keep-$pkg'), label: 'Keep', onTap: enabled ? onKeep : null),
          ],
        ],
      ),
    );
  }
}
