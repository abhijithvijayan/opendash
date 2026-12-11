import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/active_theme.dart';
import '../../state/settings_state.dart';
import '../../state/theme_state.dart';
import '../../state/view_keep.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../widgets/overlays/alert_overlay.dart';
import '../../widgets/overlays/call_overlay.dart';
import 'sections/more_themes.dart';
import 'sections/theme_picker.dart';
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

class ThemeLibraryLink extends ConsumerWidget {
  const ThemeLibraryLink({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skin = ref.watch(activeSkinProvider);
    final palette = ref.watch(themeProvider);
    if (ref.watch(themeListFocusProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        Scrollable.ensureVisible(context, alignment: 0.05);
        ref.read(themeListFocusProvider.notifier).done();
      });
    }
    final preview = previewPaletteFor(skin, palette);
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
                    child: CustomPaint(painter: previewFor(skin, preview)),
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
                  'Tap a theme to try it on the dash. It is saved only when you keep it.',
                  style: DashText.caption(20, color: DashColors.ash),
                ),
                const SizedBox(height: 12),
                const ThemeList(cardWidth: 300, heading: 'Choose a theme'),
                const SizedBox(height: 24),
                const ThemeStyleControls(),
                const ThemeGroundRows(),
                const MoreThemes(),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
