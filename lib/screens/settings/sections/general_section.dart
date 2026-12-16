import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/analytics_logger.dart';
import '../../../state/active_theme.dart';
import '../../../state/apps_state.dart';
import '../../../state/dash_island.dart';
import '../../../state/format_settings.dart';
import '../../../state/helper_status.dart';
import '../../../state/hints.dart';
import '../../../state/island_guide.dart';
import '../../../state/settings_state.dart';
import '../../../state/shortcut_key.dart';
import '../../../state/control_panel.dart' show ShortcutLock;
import '../../../state/theme_offer.dart';
import '../../../state/whats_new.dart';
import '../../../state/toast_state.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import '../widgets.dart';

/// Set once and left alone: units, the shortcut key, the guides to see
/// again and the tips.
class GeneralSection extends ConsumerWidget {
  const GeneralSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final use24 = ref.watch(use24HourProvider);
    final dateOrder = ref.watch(dateOrderProvider);
    final useMiles = ref.watch(useMilesProvider);
    final useF = ref.watch(useFahrenheitProvider);
    final skin = ref.watch(activeSkinProvider);

    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(text, style: DashText.caption(22, color: DashColors.bone)),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Units & formats'),
        label('Time format'),
        ChipRow<bool>(
          key: const ValueKey('time-format'),
          options: const [false, true],
          value: use24,
          label: (v) => v ? '24-hour' : '12-hour',
          onSelected: ref.read(use24HourProvider.notifier).set,
        ),
        const SizedBox(height: 16),
        label('Lock screen date'),
        ChipRow<DateOrder>(
          key: const ValueKey('date-format'),
          options: DateOrder.values,
          value: dateOrder,
          label: (o) => o.label,
          onSelected: ref.read(dateOrderProvider.notifier).set,
        ),
        const SizedBox(height: 16),
        label('Distance'),
        ChipRow<bool>(
          key: const ValueKey('distance-unit'),
          options: const [false, true],
          value: useMiles,
          label: distanceUnit,
          onSelected: ref.read(useMilesProvider.notifier).set,
        ),
        const SizedBox(height: 16),
        label('Temperature'),
        ChipRow<bool>(
          key: const ValueKey('temp-unit'),
          options: const [false, true],
          value: useF,
          label: tempUnit,
          onSelected: ref.read(useFahrenheitProvider.notifier).set,
        ),
        const SizedBox(height: 12),
        ToggleRow(
          key: const ValueKey('charging-percent-decimal'),
          label: 'Battery decimal',
          caption: 'Show tenths of a percent, like 84.7%, wherever the battery is shown.',
          value: ref.watch(chargingPercentDecimalProvider),
          onChanged: ref.read(chargingPercentDecimalProvider.notifier).set,
        ),
        const SettingsDivider(),
        const SectionHeader('Guides'),
        _GuideRow(
          key: const ValueKey('theme-guide-replay'),
          title: 'Dashboard tour',
          caption: 'Where things are on ${skin.name}.',
          onTap: () {
            ref.read(settingsScreenOpenProvider.notifier).close();
            ref.read(themeGuideProvider.notifier).replay();
          },
        ),
        _GuideRow(
          key: const ValueKey('upgrade-guide-replay'),
          title: 'What changed in 0.6',
          caption: 'A short page for each big change, with a Show me.',
          onTap: ref.read(whatsNewListProvider.notifier).openGuide,
        ),
        const _IslandGuideRow(),
        ToggleRow(
          key: const ValueKey('settings-tips'),
          label: 'Tips',
          caption: 'Now and then at a stop, one line about a swipe or a hold. One a day at most.',
          value: ref.watch(hintsOnProvider),
          onChanged: ref.read(hintsOnProvider.notifier).set,
        ),
      ],
    );
  }
}

class _GuideRow extends StatelessWidget {
  const _GuideRow({super.key, required this.title, required this.caption, required this.onTap, this.captionColor, this.buttonKey});
  final String title;
  final String caption;
  final Color? captionColor;
  final VoidCallback? onTap;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: DashText.caption(22, color: DashColors.bone)),
                  const SizedBox(height: 4),
                  Text(caption, style: DashText.caption(20, color: captionColor ?? DashColors.ash)),
                ],
              ),
            ),
            const SizedBox(width: 20),
            Opacity(
              opacity: onTap == null ? 0.4 : 1,
              child: IgnorePointer(
                ignoring: onTap == null,
                child: PrimaryButton('Replay', key: buttonKey, onTap: onTap ?? () {}),
              ),
            ),
          ],
        ),
      );
}

/// The island guide is drawn by OpenDash Helper, and only by one that knows
/// it (`DashIsland._guide`): without one, Replay would promise a guide that
/// never comes.
class _IslandGuideRow extends ConsumerWidget {
  const _IslandGuideRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final helper = ref.watch(helperStatusProvider);
    final island = ref.read(dashIslandProvider.notifier);
    final ready = island.guideCanShow;
    final missing = helper.installed < 0 && !helper.connected;
    final caption = ready
        ? 'Shows again how to tap, pull, tuck and move the island over an app.'
        : missing
            ? 'Needs OpenDash Helper. Set it up in Help & updates → Updates.'
            : island.helperDraws
                ? 'Needs a newer OpenDash Helper. Update it in Help & updates → Updates.'
                : 'Needs OpenDash Helper switched on. See Help & updates → Updates.';
    return _GuideRow(
      key: const ValueKey('settings-island-guide-row'),
      buttonKey: const ValueKey('settings-island-guide'),
      title: 'Island guide',
      caption: caption,
      captionColor: ready ? null : DashColors.warning,
      onTap: !ready
          ? null
          : () {
              uiTap('settings-island-guide');
              ref.read(islandGuideProvider.notifier).replay();
              ref.read(toastProvider.notifier).show('The guide shows next time the island is over an app');
            },
    );
  }
}

/// The app on the dashboard's shortcut key, from the apps on the head unit,
/// or Lock.
/// The one chosen stays offered even if it has gone: the key offers to get
/// it again.
/// The shortcut key's chooser, under Themes in Settings → Display, where it
/// was in 0.5 and where riders look for it.
class ShortcutChoiceSection extends ConsumerWidget {
  const ShortcutChoiceSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shown = ref.watch(shortcutAppProvider);
    final lock = ref.watch(shortcutIsLockProvider);
    final status = ref.watch(appManagerProvider);
    final choices = ref.watch(shortcutChoicesProvider);
    final tour = ref.watch(activeSkinProvider.select((s) => s.tour));
    final installed = [for (final a in choices) if ((status[a.id]?.present ?? false) || a.id == shown?.id) a];
    if (ref.watch(shortcutFocusProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        // Clear of the toolbar over the top of the list.
        Scrollable.ensureVisible(context, alignment: 0.3);
        ref.read(shortcutFocusProvider.notifier).done();
      });
    }
    final missing = choices.length - installed.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ChipRow<String>(
          key: const ValueKey('shortcut-key-choice'),
          options: [for (final a in installed) a.id, shortcutLock, shortcutNone],
          value: lock ? shortcutLock : shown?.id ?? shortcutNone,
          label: (id) {
            if (id == shortcutNone) return 'None';
            if (id == shortcutLock) return 'Lock';
            final a = choices.firstWhere((a) => a.id == id);
            // Two apps can share a plain name (Brave and DuckDuckGo are both
            // "Browser"): the picker says which.
            final twin = installed.where((o) => o.name == a.name).length > 1;
            return twin ? '${a.name} (${a.appName})' : a.name;
          },
          onSelected: ref.read(shortcutChoiceProvider.notifier).choose,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Text(
            tour?.shortcutKey ?? false
                ? 'One tap on the dashboard, ${tour!.shortcutPlace}. '
                    '${switch ([for (final a in installed) if (a.usableWhileRiding) a.name]) {
                      [] => 'Apps on it open when stopped. ',
                      [final one] => '$one also opens on the move, other apps when stopped. ',
                      final ride => '${_andList(ride)} also open on the move, other apps when stopped. ',
                    }}'
                    'Lock: tap, then tap again within ${ShortcutLock.window.inSeconds} s to lock.'
                : 'This theme has no shortcut key. Your choice is kept for themes that have one.',
            key: const ValueKey('shortcut-key-description'),
            style: DashText.caption(20, color: DashColors.ash),
          ),
        ),
        if (missing > 0)
          TextButtonLink(
            missing == 1 ? 'One more app can go here. Get it in Apps ›' : '$missing more apps can go here. Get them in Apps ›',
            key: const ValueKey('shortcut-key-get-apps'),
            color: DashColors.bone,
            onTap: () {
              uiTap('shortcut-key-get-apps');
              ref.read(appLauncherOpenProvider.notifier).open();
            },
          ),
      ],
    );
  }
}

String _andList(List<String> names) =>
    names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
