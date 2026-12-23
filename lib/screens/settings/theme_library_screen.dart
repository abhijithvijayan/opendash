import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/active_theme.dart';
import '../../state/ground.dart' show groundsRevisionProvider;
import '../../state/theme_states.dart' show selectableThemesProvider;
import '../../themes/pack/pack_theme.dart';
import '../../state/pack_inbox.dart' show packInboxProvider;
import '../../state/settings_state.dart';
import '../../state/theme_state.dart';
import '../../state/view_keep.dart';
import '../../state/themes_tab.dart';
import '../../services/analytics_logger.dart' show uiTap;
import 'package:flutter/services.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../widgets/overlays/alert_overlay.dart';
import '../../widgets/overlays/call_overlay.dart';
import '../../widgets/theme_card_picture.dart';
import 'sections/more_themes.dart';
import 'sections/theme_picker.dart';
import 'sections/theme_rating.dart';
import 'widgets.dart';

class ThemeLibraryScreen extends ConsumerWidget {
  const ThemeLibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(themeLibraryOpenProvider);
    final shift =
        ref.watch(alertBannerShiftProvider) + ref.watch(callBarShiftProvider);
    return AnimatedPositioned(
      duration: DashMotion.normal,
      curve: Curves.easeOutCubic,
      left: open ? 0 : 1280,
      top: shift,
      width: 1280,
      height: 768 - shift,
      child: ViewKeep(
        id: 'theme-library',
        reset: open,
        child: open ? const _Body() : const SizedBox.shrink(),
      ),
    );
  }
}

/// The installed themes whose cards were last decoded ahead, so a palette's
/// fade does not ask again.
String? _precached;

/// Decodes the Themes page's card pictures while the rider is still here,
/// so the page opens with them in.
void _precacheCards(BuildContext context, WidgetRef ref) {
  final kept = ref.read(storedThemeIdProvider);
  final palette = ref.read(themeProvider);
  final themes = [
    for (final t in ref.read(selectableThemesProvider))
      if (t is PackTheme && !t.systemClassic && !t.galleryTheme) t,
  ];
  final key = '$kept ${palette.isLight} ${ref.read(groundsRevisionProvider)} '
      '${themes.map((t) => t.id).join(',')}';
  if (key == _precached) return;
  _precached = key;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    ThemeCardPicture.precache(context, [
      for (final t in themes)
        (t, t.id == kept ? palette : previewPaletteFor(t, palette)),
    ], ThemeList.wideCard);
  });
}

class ThemeLibraryLink extends ConsumerWidget {
  const ThemeLibraryLink({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skin = ref.watch(activeSkinProvider);
    final palette = ref.watch(themeProvider);
    _precacheCards(context, ref);
    if (ref.watch(themeListFocusProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        Scrollable.ensureVisible(context, alignment: 0.05);
        ref.read(themeListFocusProvider.notifier).done();
      });
    }
    // The kept theme as the dash wears it: its style and accents.
    final preview = palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Themes'),
        SettingsCard(
          key: const ValueKey('theme-library-link'),
          selected: false,
          width: double.infinity,
          height: 120,
          onTap: () => ref.read(themeLibraryOpenProvider.notifier).open(),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(DashRadius.card),
                child: ColoredBox(
                  color: preview.ink,
                  child: SizedBox(
                    width: 128,
                    height: 77,
                    child: ThemeCardPicture(skin, preview, width: 128),
                  ),
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      skin.name,
                      style: DashText.value(22, color: DashColors.bone),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Browse, preview and adjust themes',
                      style: DashText.caption(20, color: DashColors.ash),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 32,
                color: DashColors.ash,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The theme on the dash (owner, 2026-12-23): its picture, name and
/// author, its rating, and one Customise button that opens its styles,
/// accents and background right under the card.
class _CurrentThemeCard extends ConsumerWidget {
  const _CurrentThemeCard({required this.open, required this.onCustomise});
  final bool open;
  final VoidCallback onCustomise;

  static const pictureWidth = ThemeList.wideCard;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skin = ref.watch(activeSkinProvider);
    final palette = ref.watch(themeProvider);
    final author = skin.credits?.author;
    return Container(
      key: const ValueKey('current-theme-card'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: DashColors.inkLift,
        borderRadius: BorderRadius.circular(DashRadius.card),
        border: Border.all(color: DashColors.slate),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(DashRadius.card),
            child: SizedBox(
              width: pictureWidth,
              height: pictureWidth * 0.6,
              child: ThemeCardPicture(skin, palette, width: pictureWidth),
            ),
          ),
          const SizedBox(width: 24),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(skin.name, key: const ValueKey('current-theme-name'), maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.value(30, color: DashColors.bone)),
                Text(
                  author == null || author.isEmpty ? 'On your dash' : 'On your dash · by $author',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashText.caption(20, color: DashColors.ash),
                ),
                const SizedBox(height: 4),
                ThemeRatingRow(themeId: skin.id),
                const SizedBox(height: 8),
                _CustomiseButton(name: skin.name, open: open, onTap: onCustomise),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomiseButton extends StatelessWidget {
  const _CustomiseButton({required this.name, required this.open, required this.onTap});
  final String name;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: const ValueKey('current-theme-customise'),
    behavior: HitTestBehavior.opaque,
    onTap: () {
      HapticFeedback.lightImpact();
      uiTap('current-theme-customise', {'open': !open});
      onTap();
    },
    child: Container(
      height: DashTouch.control,
      constraints: const BoxConstraints(minWidth: DashTouch.min),
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: BoxDecoration(
        color: open ? DashColors.bone : DashColors.slate,
        borderRadius: BorderRadius.circular(DashTouch.control / 2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              'Customise $name',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DashText.caption(22, color: open ? DashColors.ink : DashColors.bone),
            ),
          ),
          const SizedBox(width: 8),
          Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 28, color: open ? DashColors.ink : DashColors.bone),
        ],
      ),
    ),
  );
}

/// The kept theme's styles, accents and background, under its card while
/// Customise is open.
class _CustomisePanel extends StatelessWidget {
  const _CustomisePanel();

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('theme-customise'),
    width: double.infinity,
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.fromLTRB(28, 4, 28, 24),
    decoration: BoxDecoration(
      color: DashColors.inkLift,
      borderRadius: BorderRadius.circular(DashRadius.card),
      border: Border.all(color: DashColors.slate),
    ),
    child: const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [ThemeStyleControls(), ThemeGroundRows()],
    ),
  );
}

/// Your themes: the theme on the dash first, then the rider's themes to try.
class _YoursTab extends ConsumerWidget {
  const _YoursTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(themeCustomiseOpenProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CurrentThemeCard(open: open, onCustomise: ref.read(themeCustomiseOpenProvider.notifier).toggle),
        if (open) const _CustomisePanel(),
        const SizedBox(height: 12),
        const ThemeList(cardWidth: ThemeList.wideCard, heading: 'Your themes · tap to try for 30 seconds'),
      ],
    );
  }
}

/// Get themes: the gallery (or what OpenDash carries), then theme makers.
class _GetTab extends StatelessWidget {
  const _GetTab();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [MoreThemes(), ThemeMakersSection()],
  );
}

class _TabBar extends ConsumerWidget {
  const _TabBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(themesTabProvider);
    final badge = ref.watch(galleryBadgeProvider);
    Widget item(ThemesTab t, String label, String key, {int count = 0}) {
      final on = tab == t;
      return GestureDetector(
        key: ValueKey(key),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          uiTap(key);
          ref.read(themesTabProvider.notifier).select(t);
        },
        child: Container(
          height: DashTouch.control,
          constraints: const BoxConstraints(minWidth: DashTouch.min),
          padding: const EdgeInsets.symmetric(horizontal: 32),
          decoration: BoxDecoration(
            color: on ? DashColors.bone : DashColors.slate,
            borderRadius: BorderRadius.circular(DashTouch.control / 2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: DashText.caption(22, color: on ? DashColors.ink : DashColors.bone)),
              if (count > 0) ...[
                const SizedBox(width: 12),
                Container(
                  key: const ValueKey('themes-tab-badge'),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                  decoration: BoxDecoration(color: on ? DashColors.ink : DashColors.bone, borderRadius: BorderRadius.circular(DashRadius.chip)),
                  child: Text('$count new', style: DashText.caption(20, color: on ? DashColors.bone : DashColors.ink)),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        item(ThemesTab.yours, 'Your themes', 'themes-tab-yours'),
        const SizedBox(width: 12),
        item(ThemesTab.get, 'Get themes', 'themes-tab-get', count: badge),
      ],
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body();

  @override
  Widget build(BuildContext context, WidgetRef ref) => ColoredBox(
    key: const ValueKey('theme-library-body'),
    color: DashColors.ink,
    child: Stack(
      children: [
        Positioned.fill(
          top: DashSpace.overlayTop,
          child: SingleChildScrollView(
            key: const PageStorageKey('theme-library-scroll'),
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(72, 20, 72, 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _TabBar(),
                const SizedBox(height: 16),
                if (ref.watch(themesTabProvider) == ThemesTab.yours) const _YoursTab() else const _GetTab(),
              ],
            ),
          ),
        ),
        if (ref.watch(themeRemoveAskProvider) case final ask?)
          Positioned.fill(
            child: ConfirmCard(
              key: const ValueKey('theme-remove-confirm'),
              width: 520,
              title: 'Remove ${ask.name}?',
              body: 'It is taken off the scooter, with any picture of yours on it. '
                  'If it is the one on your dash, Classic takes its place.',
              primaryLabel: 'Remove',
              onPrimary: () {
                ref.read(themeRemoveAskProvider.notifier).answered('remove');
                ref.read(packInboxProvider.notifier).remove(ask.id);
              },
              secondaryLabel: ConfirmCard.cancelLabel,
              onSecondary: () => ref.read(themeRemoveAskProvider.notifier).answered('cancel'),
            ),
          ),
      ],
    ),
  );
}
