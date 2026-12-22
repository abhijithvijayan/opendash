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

/// Everything about the kept theme, after the themes: its styles, accents,
/// background and the rider's rating.
class _Customise extends ConsumerWidget {
  const _Customise();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skin = ref.watch(activeSkinProvider);
    return Column(
      key: const ValueKey('theme-customise'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 40),
        Container(height: 1.5, color: DashColors.slate),
        const SizedBox(height: 24),
        Text(
          'Customise ${skin.name}',
          key: const ValueKey('theme-customise-title'),
          style: DashText.value(28, color: DashColors.bone),
        ),
        const SizedBox(height: 4),
        Text(
          'Changes apply to the theme you keep, right away.',
          style: DashText.caption(20, color: DashColors.ash),
        ),
        // The rating first: under the styles and the background it was a
        // screen and a half down, and few riders found it (owner, 2026-12-22).
        ThemeRatingPanel(themeId: skin.id, name: skin.name),
        const SizedBox(height: 16),
        const ThemeStyleControls(),
        const ThemeGroundRows(),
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
                Text(
                  'Tap a theme to try it on the dash for 30 seconds. Keep it to save it.',
                  key: const ValueKey('theme-library-intro'),
                  style: DashText.caption(20, color: DashColors.ash),
                ),
                const SizedBox(height: 12),
                const ThemeList(
                  cardWidth: ThemeList.wideCard,
                  heading: 'Your themes',
                ),
                const MoreThemes(),
                const _Customise(),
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
