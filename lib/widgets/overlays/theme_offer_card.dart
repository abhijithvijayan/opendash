import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card_actions.dart';
import '../../services/prefs_service.dart';
import '../../state/gallery_state.dart';
import '../../state/prompt_turn.dart';
import '../../state/theme_offer.dart';
import '../../state/theme_state.dart';
import '../../state/theme_states.dart';
import '../../state/theme_trial.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../themes/registry.dart';
import '../../screens/settings/sections/theme_picker.dart' show previewPaletteFor;
import '../theme_card_picture.dart';

/// One card, once, for a theme an update brought: only while unlocked,
/// proven stopped and with nothing else asking (`themeOfferShownProvider`).
class ThemeOfferCard extends ConsumerWidget {
  const ThemeOfferCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(themeOfferShownProvider);
    if (id == null) return const SizedBox.shrink();
    final batch = ref.watch(themeOfferBatchProvider);
    if (batch.length > 1) return _ThemesOfferCard(batch);
    final theme = themeById(id);
    // Taken off this rider's dash, and now back: not new to them.
    final back = PrefsService.getString(PrefsKeys.themeWithdrawnShown, '').split(',').contains(id);
    final p = ref.watch(uiThemeProvider);
    final offer = ref.read(themeOfferProvider.notifier);
    return Positioned(
      left: 240,
      right: 240,
      top: 150,
      child: Container(
        key: const ValueKey('theme-offer-card'),
        padding: const EdgeInsets.all(28),
        decoration: DashModal.card(palette: p),
        child: Row(
          children: [
            Container(
              width: 190,
              height: 114,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: previewPaletteFor(theme, p).ink, borderRadius: BorderRadius.circular(DashRadius.card)),
              child: ThemeCardPicture(theme, previewPaletteFor(theme, p), width: 190),
            ),
            const SizedBox(width: 28),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(back ? '${theme.name} is back' : 'New theme: ${theme.name}', key: const ValueKey('theme-offer-title'), style: DashText.value(30, color: p.bone)),
                  const SizedBox(height: 6),
                  Text('Try it for ${ThemeTrialNotifier.length} seconds. Your dash stays as it is unless you keep it.', style: DashText.caption(20, color: p.ash)),
                  if (theme.credits != null) ...[
                    const SizedBox(height: 4),
                    Text('by ${theme.credits!.author} · ${theme.credits!.license}', style: DashText.caption(DashType.floor, color: p.ash)),
                    if (theme.credits!.note != null)
                      Text(theme.credits!.note!.split('. ').first, maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(DashType.floor, color: p.ash)),
                  ],
                  const SizedBox(height: 20),
                  CardActions(
                    links: [(id: 'theme-offer-not-now', label: 'Not now', onTap: offer.notNow)],
                    primary: (id: 'theme-offer-try', label: 'Try it', onTap: offer.tryIt),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Several new themes at once (an update that brought them together): one
/// card, their pictures, and the way to where they can be looked at and
/// tried one after another.
class _ThemesOfferCard extends ConsumerWidget {
  const _ThemesOfferCard(this.ids);
  final List<String> ids;

  static const _shown = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    final offer = ref.read(themeOfferProvider.notifier);
    final themes = [for (final id in ids) themeById(id)];
    final names = [for (final t in themes) t.name];
    final list = names.length == 2 ? names.join(' and ') : '${names.take(names.length - 1).join(', ')} and ${names.last}';
    return Positioned(
      left: 200,
      right: 200,
      top: 130,
      child: Container(
        key: const ValueKey('theme-offer-card'),
        padding: const EdgeInsets.all(28),
        decoration: DashModal.card(palette: p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${themes.length} new themes', key: const ValueKey('theme-offer-title'), style: DashText.value(30, color: p.bone)),
            const SizedBox(height: 6),
            Text('$list. Look at them in Settings and try any for ${ThemeTrialNotifier.length} seconds.',
                maxLines: 2, overflow: TextOverflow.ellipsis, style: DashText.caption(20, color: p.ash)),
            const SizedBox(height: 18),
            Row(children: [
              for (final (i, t) in themes.take(_shown).indexed) ...[
                if (i > 0) const SizedBox(width: 12),
                Container(
                  key: ValueKey('theme-offer-thumb-${t.id}'),
                  width: 190,
                  height: 114,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(color: previewPaletteFor(t, p).ink, borderRadius: BorderRadius.circular(DashRadius.card)),
                  child: ThemeCardPicture(t, previewPaletteFor(t, p), width: 190),
                ),
              ],
            ]),
            if (themes.length > _shown) ...[
              const SizedBox(height: 8),
              Text('and ${themes.length - _shown} more', style: DashText.caption(DashType.floor, color: p.ash)),
            ],
            const SizedBox(height: 20),
            CardActions(
              links: [(id: 'theme-offer-not-now', label: 'Not now', onTap: offer.notNow)],
              primary: (id: 'theme-offer-see', label: 'See them', onTap: offer.seeAll),
            ),
          ],
        ),
      ),
    );
  }
}

/// New themes in the gallery: one card per batch at a calm stop, at most one
/// in 14 days (`galleryOfferShownProvider`). Look opens More themes.
class GalleryOfferCard extends ConsumerWidget {
  const GalleryOfferCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final batch = ref.watch(galleryOfferShownProvider);
    if (batch == null || batch.isEmpty) return const SizedBox.shrink();
    final p = ref.watch(uiThemeProvider);
    final offer = ref.read(galleryOfferProvider.notifier);
    final index = ref.watch(galleryProvider.select((v) => v.index));
    // A rider from 0.5 had these as themes of OpenDash's own: to them they
    // are not new, they moved (upgrade from 0.5.0 on api29_test, 2026-12-12).
    final had = PrefsService.getString(PrefsKeys.themeSeen, '').split(',').toSet();
    // Among new ones they are left to the list itself, never counted as new.
    final fresh = [for (final id in batch) if (!had.contains(id)) id];
    final moved = fresh.isEmpty;
    final told = moved ? batch : fresh;
    final names = [for (final id in told) index?.byId(id)?.name ?? id];
    final title = moved
        ? (told.length == 1 ? '${names.first} is in the gallery now' : '${told.length} of your themes are in the gallery now')
        : told.length == 1
            ? 'A new theme in the gallery'
            : '${told.length} new themes in the gallery';
    final list = names.length == 1
        ? names.first
        : names.length == 2
            ? names.join(' and ')
            : '${names.take(names.length - 1).join(', ')} and ${names.last}';
    final line = moved
        ? '$list ${names.length == 1 ? 'is' : 'are'} no longer built in. Get them in Settings → Display → Themes, '
            'and try any for ${ThemeTrialNotifier.length} seconds.'
        : '$list. See them in Settings → Display → Themes, and try any for ${ThemeTrialNotifier.length} seconds.';
    return Positioned(
      left: 240,
      right: 240,
      top: 150,
      child: Container(
        key: const ValueKey('gallery-offer-card'),
        padding: const EdgeInsets.all(28),
        decoration: DashModal.card(palette: p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, key: const ValueKey('gallery-offer-title'), style: DashText.value(30, color: p.bone)),
            const SizedBox(height: 6),
            Text(line, maxLines: 3, overflow: TextOverflow.ellipsis, style: DashText.caption(20, color: p.ash)),
            const SizedBox(height: 20),
            CardActions(
              links: [(id: 'gallery-offer-not-now', label: 'Not now', onTap: offer.notNow)],
              primary: (id: 'gallery-offer-look', label: 'Look', onTap: offer.look),
            ),
          ],
        ),
      ),
    );
  }
}

/// Where things are on the theme just kept (or replayed from Settings →
/// General), once, while stopped; once after an update, the same tour of
/// the rider's own theme with what moved marked; and once on a fresh
/// install, as its welcome tour.
class ThemeGuideCard extends ConsumerWidget {
  const ThemeGuideCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final welcome = ref.watch(welcomeTourShownProvider);
    final guide = ref.watch(themeGuideShownProvider) ?? ref.watch(themeMovedShownProvider) ?? welcome;
    if (guide == null) return const SizedBox.shrink();
    final tour = ref.read(welcomeTourProvider.notifier);
    if (identical(guide, welcome)) WidgetsBinding.instance.addPostFrameCallback((_) => tour.shown(guide.theme));
    final p = ref.watch(uiThemeProvider);
    return Positioned(
      left: 200,
      right: 200,
      top: 110,
      child: Container(
        key: const ValueKey('theme-guide'),
        padding: const EdgeInsets.all(28),
        decoration: DashModal.card(palette: p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Where things are on ${themeById(guide.theme).name}',
                key: const ValueKey('theme-guide-title'), style: DashText.value(28, color: p.bone)),
            const SizedBox(height: 16),
            for (final (i, l) in guide.lines.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // A word, not a colour: what is somewhere new.
                    if (l.moved) ...[
                      Container(
                        key: ValueKey('theme-guide-moved-$i'),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: p.bone, borderRadius: BorderRadius.circular(DashRadius.chip)),
                        child: Text('MOVED', style: DashText.title(20, color: p.inkLift).copyWith(letterSpacing: 1)),
                      ),
                      const SizedBox(width: 14),
                    ],
                    Expanded(child: Text(l.text, key: ValueKey('theme-guide-line-$i'), style: DashText.caption(22, color: p.bone))),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            CardActions(
              primary: (
                id: 'theme-guide-done',
                label: 'Got it',
                onTap: identical(guide, welcome)
                    ? tour.close
                    : guide.moved
                        ? ref.read(themeMovedProvider.notifier).seen
                        : ref.read(themeGuideProvider.notifier).close,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A theme the catalogue took off, told once with its message after the
/// rider was moved to Classic; only at a calm stop, never over the ride.
class ThemeWithdrawnCard extends ConsumerWidget {
  const ThemeWithdrawnCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final told = ref.watch(themeWithdrawnCardProvider);
    if (told == null || ref.watch(promptTurnProvider) != DashPrompt.themeWithdrawn) return const SizedBox.shrink();
    final p = ref.watch(uiThemeProvider);
    return Positioned(
      left: 240,
      right: 240,
      top: 150,
      child: Container(
        key: const ValueKey('theme-withdrawn-card'),
        padding: const EdgeInsets.all(28),
        decoration: DashModal.card(palette: p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${told.name} was taken off', style: DashText.value(30, color: p.bone)),
            const SizedBox(height: 10),
            Text(told.message, style: DashText.caption(22, color: p.ash)),
            const SizedBox(height: 20),
            CardActions(primary: (id: 'theme-withdrawn-ok', label: 'Got it', onTap: ref.read(themeWithdrawalProvider.notifier).ok)),
          ],
        ),
      ),
    );
  }
}
