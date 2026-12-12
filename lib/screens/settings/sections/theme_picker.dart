import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/mock_provider.dart';
import '../../../state/active_theme.dart';
import '../../../state/gallery_state.dart';
import '../../../state/pack_inbox.dart';
import '../../../state/pack_registry.dart';
import '../../../state/pack_store.dart';
import '../../../state/theme_choice.dart';
import '../../../state/ground.dart';
import '../../../themes/pack/pack_theme.dart';
import '../../../state/scooter_capabilities.dart';
import '../../../state/settings_state.dart';
import '../../../state/theme_state.dart';
import '../../../state/theme_states.dart';
import '../../../state/theme_trial.dart';
import '../../../themes/engine/core_kit.dart' show BackgroundLayer;
import '../../../themes/engine/theme_api.dart'
    show BackgroundSpec, DashSkin, ImageBackground;
import '../../../theme/colors.dart';
import '../../../theme/dash_theme.dart';
import '../../../theme/typography.dart';
import '../../../theme/tokens.dart';
import '../settings_look.dart';
import '../widgets.dart' show PrimaryButton, SectionHeader;
import 'theme_rating.dart';
import '../../../state/bundled_themes.dart' show bundledPictureProvider;

/// The themes the rider may pick ([selectableThemesProvider]). The one kept
/// is selected; tapping another tries it on the dash for a few seconds
/// (`ThemeTrialNotifier`): nothing changes for good until the rider keeps it.
/// Themes of their own first, in the registry's order, then each family
/// (`DashSkin.family`) under its name, so five themes on one layout read as
/// one choice of art, not five unrelated designs.
class ThemeList extends ConsumerWidget {
  const ThemeList({super.key, this.cardWidth = 190, this.heading = 'Theme'});

  /// Four to a row on the Themes page (1136 px between its margins).
  static const wideCard = 266.0;

  final double cardWidth;
  final String heading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kept = ref.watch(storedThemeIdProvider);
    final trial = ref.watch(themeTrialProvider);
    final palette = ref.watch(themeProvider);
    final states = ref.watch(themeStatesProvider);
    final themes = ref.watch(selectableThemesProvider);
    if (ref.watch(themeListFocusProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        // A jump, not a glide: the page has only just opened.
        Scrollable.ensureVisible(context, alignment: 0.05);
        ref.read(themeListFocusProvider.notifier).done();
      });
    }

    final galleryIndex = ref.watch(galleryProvider.select((v) => v.index));
    final stored = {
      for (final p
          in ref.read(packStoreProvider)?.index() ?? const <StoredPack>[])
        p.storedId: p,
    };
    Widget card(DashSkin t) {
      final shown = t.id == kept ? palette : previewPaletteFor(t, palette);
      // Installed gallery themes retain their source and can be removed.
      final pack = t is PackTheme ? t : null;
      // Offered, never applied: the rider starts it, as a trial.
      final update = switch (stored[t.id]) {
        final p? => galleryUpdateFor(galleryIndex, p),
        null => null,
      };
      // Classic is a system pack, not a removable installed theme. Its rider
      // wallpaper has its own remove control below, so the pack menu here
      // would only offer a misleading Remove action.
      final menu = pack == null || pack.systemClassic
          ? null
          : PopupMenuButton<String>(
              key: ValueKey('pack-menu-${t.id}'),
              tooltip: 'Theme options',
              padding: EdgeInsets.zero,
              color: DashColors.inkLift,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(DashRadius.card),
              ),
              // The whole corner is the target; the disc stays small, so
              // it no longer covers the middle of the preview.
              child: SizedBox.square(
                dimension: DashTouch.min,
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: Container(
                    width: 48,
                    height: 48,
                    margin: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: DashColors.ink.withValues(alpha: 0.9),
                      shape: BoxShape.circle,
                      border: Border.all(color: DashColors.slate),
                    ),
                    child: Icon(
                      Icons.more_horiz_rounded,
                      color: DashColors.bone,
                      size: 28,
                    ),
                  ),
                ),
              ),
              itemBuilder: (_) => [
                if (update != null)
                  PopupMenuItem(
                    key: ValueKey('pack-update-${t.id}'),
                    value: 'update',
                    height: DashTouch.control,
                    child: Text(
                      'Update',
                      style: DashText.caption(20, color: DashColors.bone),
                    ),
                  ),
                PopupMenuItem(
                  key: ValueKey('pack-remove-${t.id}'),
                  value: 'remove',
                  height: DashTouch.control,
                  child: Text(
                    'Remove',
                    style: DashText.caption(20, color: DashColors.bone),
                  ),
                ),
              ],
              onSelected: (action) async {
                if (action == 'update' && update != null) {
                  await ref.read(galleryProvider.notifier).get(update);
                  if (!context.mounted) return;
                  if (ref.read(themeTrialProvider) != null) {
                    ref.read(settingsScreenOpenProvider.notifier).close();
                  }
                } else {
                  ref.read(themeRemoveAskProvider.notifier).ask(t.id, t.name);
                }
              },
            );
      return _Card(
        // "Gallery" only for a pack the gallery's index proved.
        origin: pack == null
            ? null
            : [
                pack.origin == 'Gallery' && stored[t.id]?.gallery != true
                    ? 'Other source'
                    : pack.origin,
                if (t.onlySide case final side?)
                  '${side == 'dark' ? 'Dark' : 'Light'} only',
                if (pack.pictureCount > 1) '${pack.pictureCount} pictures',
                if (update != null) 'version ${update.version} out',
              ].where((s) => s.isNotEmpty).join(' · '),
        overlayAction: menu,
        cardWidth: cardWidth,
        key: ValueKey('theme-family-${t.id}'),
        label: t.name,
        tag: t.id == trial?.to
            ? 'Preview · not saved'
            : t.id == kept
            ? 'In use'
            : 'Try it',
        beta: states[t.id]?.beta ?? false,
        selected: t.id == kept || t.id == trial?.to,
        ground: shown.ink,
        painter: previewFor(t, shown),
        // A gallery theme looks as the gallery shows it, not as a sketch.
        picture: PackRegistry.isGalleryThemeId(t.id)
            ? ref.watch(bundledPictureProvider(t.id))
            : null,
        details: RatingLine(t.id),
        onTap: () {
          HapticFeedback.selectionClick();
          if (t.id == kept) return;
          if (ref
              .read(themeTrialProvider.notifier)
              .start(t.id, source: 'picker')) {
            // The trial is on the dash: show it.
            ref.read(settingsScreenOpenProvider.notifier).close();
          }
        },
      );
    }

    Widget wrap(Iterable<DashSkin> ts) => Wrap(
      spacing: 14,
      runSpacing: 16,
      children: [for (final t in ts) card(t)],
    );

    bool installedPack(DashSkin t) =>
        t is PackTheme &&
        !t.systemClassic &&
        !PackRegistry.isGalleryThemeId(t.id);
    final families = <String, List<DashSkin>>{};
    for (final t in themes) {
      if (installedPack(t)) continue;
      if (t.family case final f?) (families[f.id] ??= []).add(t);
    }
    final installed = [
      for (final t in themes)
        if (installedPack(t)) t,
    ];
    // Set aside: no theme to show, but still on the scooter and in the way
    // of the room for others until the rider takes it off.
    final aside = [
      for (final p in stored.values)
        if (p.setAside) p,
    ];
    return Column(
      key: const ValueKey('theme-list'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(heading, key: const ValueKey('theme-list-top')),
        wrap(themes.where((t) => t.family == null && !installedPack(t))),
        for (final members in families.values) ...[
          const SizedBox(height: 24),
          Text(
            members.first.family!.name,
            key: ValueKey('theme-group-${members.first.family!.id}'),
            style: DashText.value(22, color: DashColors.bone),
          ),
          const SizedBox(height: 2),
          Text(
            members.first.family!.blurb,
            style: DashText.caption(20, color: DashColors.ash),
          ),
          const SizedBox(height: 12),
          wrap(members),
        ],
        if (installed.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text(
            'Installed',
            key: const ValueKey('theme-group-installed'),
            style: DashText.value(22, color: DashColors.bone),
          ),
          const SizedBox(height: 2),
          Text(
            'More options to update or remove a theme',
            style: DashText.caption(20, color: DashColors.ash),
          ),
          const SizedBox(height: 12),
          wrap(installed),
        ],
        if (aside.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text(
            'Set aside',
            key: const ValueKey('theme-group-aside'),
            style: DashText.value(22, color: DashColors.bone),
          ),
          const SizedBox(height: 2),
          Text(
            'This OpenDash cannot use these. A newer version takes their place when you get it.',
            style: DashText.caption(20, color: DashColors.ash),
          ),
          const SizedBox(height: 12),
          for (final p in aside)
            Padding(
              key: ValueKey('pack-aside-${p.storedId}'),
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DashText.caption(22, color: DashColors.bone),
                    ),
                  ),
                  _Key(
                    'pack-aside-remove-${p.storedId}',
                    'Remove',
                    () => ref
                        .read(themeRemoveAskProvider.notifier)
                        .ask(p.storedId, p.name),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// Under the kept theme: the pack's backgrounds to pick from, and the
/// rider's own pictures with a way to take each away.
class ThemeGroundRows extends ConsumerWidget {
  const ThemeGroundRows({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(groundsRevisionProvider);
    final skin = ref.watch(activeSkinProvider);
    final grounds = ThemeChoice.groundsFor(skin.id);
    final inbox = ref.read(packInboxProvider.notifier);
    final names = skin is PackTheme
        ? skin.backgroundNames
        : const <String, String>{};
    final shown = ref.watch(activePaletteProvider);
    final choice = grounds['choice'] is String
        ? grounds['choice'] as String
        : null;
    // What is drawn: in a picture set the choice gives way to a background
    // held under the palette on screen.
    final chosen = skin is PackTheme
        ? skin.backgroundUnder(shown, choice)
        : null;
    final own = [
      for (final (part, label) in const [
        ('dash', 'Your picture on the dash'),
        ('lock', 'Your picture on the lock screen'),
      ])
        if (grounds[part] is Map) (part, label),
    ];
    final archivedRaw = grounds['archivedPictures'];
    final archived = [
      for (final (part, label) in const [
        ('dash', 'Previous dashboard picture'),
        ('lock', 'Previous lock-screen picture'),
      ])
        if (archivedRaw is Map && archivedRaw[part] is Map) (part, label),
    ];
    if (names.length < 2 && own.isEmpty && archived.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        if (skin is PackTheme && names.length > 1) ...[
          SectionHeader(skin.pictureSet ? 'Picture' : 'Background'),
          if (skin.pictureSet)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                'Each picture brings its own colours.',
                style: DashText.caption(20, color: DashColors.ash),
              ),
            ),
          Wrap(
            spacing: 14,
            runSpacing: 16,
            children: [
              for (final MapEntry(key: id, value: name) in names.entries)
                GroundTile(
                  key: ValueKey('pack-background-$id'),
                  name: name,
                  ground: skin.thumbnailOf(id, shown),
                  selected: id == chosen,
                  onTap: () => inbox.chooseBackground(skin.id, id),
                ),
            ],
          ),
          const SizedBox(height: 24),
        ],
        for (final (part, label) in own)
          Padding(
            key: ValueKey('own-picture-$part'),
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: DashText.caption(22, color: DashColors.bone),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        part == 'dash'
                            ? 'Shown parked and while riding'
                            : 'Shown on the lock screen',
                        style: DashText.caption(14, color: DashColors.ash),
                      ),
                    ],
                  ),
                ),
                _Key(
                  'own-picture-$part-remove',
                  'Remove',
                  () => inbox.removeOwnPicture(skin.id, part),
                ),
              ],
            ),
          ),
        for (final (part, label) in archived)
          Padding(
            key: ValueKey('archived-picture-$part'),
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: DashText.caption(22, color: DashColors.bone),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Saved from ${skin.name}. Restore it here to use it again.',
                        style: DashText.caption(14, color: DashColors.ash),
                      ),
                    ],
                  ),
                ),
                _Key(
                  'archived-picture-$part-restore',
                  'Restore',
                  () => unawaited(inbox.restoreOwnPicture(skin.id, part)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// One background of a pack to pick: a small picture of it, its name under.
/// A picture is decoded once at the tile's size, never whole: a design
/// pixel is a panel pixel on the head unit.
class GroundTile extends StatelessWidget {
  const GroundTile({
    super.key,
    required this.name,
    required this.ground,
    required this.selected,
    required this.onTap,
  });

  static const width = 192.0, height = 115.0;
  static const _ring = 6.0;

  final String name;
  final BackgroundSpec? ground;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () {
      HapticFeedback.selectionClick();
      onTap();
    },
    child: SizedBox(
      width: width + 2 * _ring,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The ring stands off the picture, so it reads over a light one
          // as over a dark one.
          Container(
            padding: const EdgeInsets.all(_ring - 1),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(DashRadius.card + _ring),
              border: Border.all(
                color: selected ? DashColors.bone : const Color(0x00000000),
                width: 3,
              ),
            ),
            child: Container(
            width: width,
            height: height,
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(DashRadius.card),
              border: Border.all(color: DashColors.slate, width: 1),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(DashRadius.card),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  switch (ground) {
                    final ImageBackground g => Image(
                      image: ResizeImage(
                        g.bytes != null
                            ? MemoryImage(g.bytes!)
                            : FileImage(File(g.path)) as ImageProvider,
                        width: width.round(),
                      ),
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.low,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) =>
                          ColoredBox(color: g.ink),
                    ),
                    final g? => BackgroundLayer(g),
                    null => ColoredBox(color: DashColors.inkLift),
                  },
                  if (selected)
                    Align(
                      alignment: Alignment.topRight,
                      child: Container(
                        margin: const EdgeInsets.all(8),
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: DashColors.bone,
                          shape: BoxShape.circle,
                          border: Border.all(color: DashColors.ink, width: 2),
                        ),
                        child: Icon(
                          Icons.check_rounded,
                          size: 24,
                          color: DashColors.ink,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(_ring, 4, _ring, 0),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DashText.caption(
                22,
                color: selected ? DashColors.bone : DashColors.ash,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// A labelled key, at least `DashTouch.min` wide and `DashTouch.control` tall.
class _Key extends StatelessWidget {
  const _Key(this.id, this.label, this.onTap);
  final String id;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: ValueKey(id),
    behavior: HitTestBehavior.opaque,
    onTap: () {
      HapticFeedback.selectionClick();
      onTap();
    },
    child: Container(
      constraints: const BoxConstraints(
        minWidth: DashTouch.min * 1.5,
        minHeight: DashTouch.control,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(DashRadius.card),
        border: Border.all(color: DashColors.slate, width: 1.5),
      ),
      child: Text(label, style: DashText.caption(22, color: DashColors.bone)),
    ),
  );
}

/// A small true picture of [theme] in [p].
/// What [theme] would look like on the dash right now: its day palette while
/// the dash shows a light one (auto theme by day, or a light palette the
/// rider picked), else its night palette.
DashTheme previewPaletteFor(DashSkin theme, DashTheme shown) =>
    (shown.isLight
            ? theme.defaultDay ?? theme.defaultNight
            : theme.defaultNight)
        .palette;

CustomPainter previewFor(DashSkin theme, DashTheme p) =>
    theme.preview(p) ?? _PreviewPainter(p);

/// The palettes of the kept theme, as cards with a miniature of it.
/// [styles] are the ones offered here; [selected] is the one this row
/// stands for; [onScreen] marks the one the dash is wearing now.
class StyleCards extends ConsumerWidget {
  const StyleCards({
    super.key,
    required this.styles,
    required this.selected,
    required this.onPick,
    this.onScreen,
  });

  final List<DashTheme> styles;
  final String selected;
  final ValueChanged<DashTheme> onPick;
  final String? onScreen;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Wrap(
    spacing: 14,
    runSpacing: 16,
    children: [
      for (final t in styles)
        _Card(
          key: ValueKey('theme-${t.name.toLowerCase()}'),
          label: t.name,
          tag: selected == t.name
              ? '${t.isLight ? 'By day' : 'At night'}${onScreen == t.name ? ' · on now' : ''}'
              : onScreen == t.name
              ? 'On now'
              : null,
          selected: selected == t.name,
          ground: t.ink,
          painter: previewFor(ref.watch(activeSkinProvider), t),
          onTap: () {
            HapticFeedback.lightImpact();
            onPick(t);
          },
        ),
    ],
  );
}

class ThemeStyleControls extends ConsumerWidget {
  const ThemeStyleControls({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chosen = ref.watch(themeProvider);
    final styles = ref.watch(dayNightStylesProvider);
    final skin = ref.watch(activeSkinProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A picture set's palettes come with its pictures
        // (`ThemeGroundRows`): no style to pick apart from them.
        if (skin is PackTheme && skin.pictureSet)
          const SizedBox.shrink()
        else if (!skin.hasDay) ...[
          const SectionHeader('Style'),
          StyleCards(
            key: const ValueKey('styles-all'),
            styles: [for (final p in skin.palettes) p.palette],
            selected: chosen.name,
            onPick: ref.read(themeProvider.notifier).setTheme,
          ),
        ] else ...[
          const SectionHeader('Light style'),
          StyleCards(
            key: const ValueKey('styles-day'),
            styles: [
              for (final p in skin.palettes)
                if (p.palette.isLight) p.palette,
            ],
            selected: styles.day.name,
            onScreen: chosen.isLight ? chosen.name : null,
            onPick: ref.read(dayNightStylesProvider.notifier).setDay,
          ),
          const SizedBox(height: 24),
          const SectionHeader('Dark style'),
          StyleCards(
            key: const ValueKey('styles-night'),
            styles: [
              for (final p in skin.palettes)
                if (!p.palette.isLight) p.palette,
            ],
            selected: styles.night.name,
            onScreen: chosen.isLight ? null : chosen.name,
            onPick: ref.read(dayNightStylesProvider.notifier).setNight,
          ),
        ],
        const SizedBox(height: 24),
        const SectionHeader('Custom accents'),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            'For the style on screen now.',
            style: DashText.caption(20, color: DashColors.ash),
          ),
        ),
        const AccentPicker(),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    super.key,
    required this.label,
    required this.selected,
    required this.ground,
    required this.painter,
    required this.onTap,
    this.tag,
    this.beta = false,
    this.origin,
    this.overlayAction,
    this.details,
    this.cardWidth = 190,
    this.picture,
  });

  /// Shown in place of [painter] when there is one.
  final Uint8List? picture;

  /// Where an installed pack came from: "Yours", or a source's name.
  final String? origin;
  final Widget? overlayAction;
  final Widget? details;
  final double cardWidth;

  /// On the beta channel: said on the card, so a rider knows before trying.
  final bool beta;

  final String label;
  final String? tag;
  final bool selected;
  final Color ground;
  final CustomPainter painter;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: cardWidth,
        height: cardWidth * 0.6,
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: AnimatedContainer(
                  duration: DashMotion.fast,
                  decoration: BoxDecoration(
                    color: ground,
                    borderRadius: BorderRadius.circular(DashRadius.card),
                    border: Border.all(
                      color: selected ? DashColors.bone : DashColors.slate,
                      width: selected ? 3 : 1.5,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(DashRadius.card),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: picture != null
                              ? Image.memory(
                                  picture!,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, _, _) =>
                                      CustomPaint(painter: painter),
                                )
                              : CustomPaint(painter: painter),
                        ),
                        if (beta)
                          Positioned(
                            right: 8,
                            top: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: DashColors.bone,
                                borderRadius: BorderRadius.circular(
                                  DashRadius.chip,
                                ),
                              ),
                              child: Text(
                                'BETA',
                                style: DashText.title(
                                  18,
                                  color: DashColors.ink,
                                ).copyWith(letterSpacing: 1),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (overlayAction != null)
              Positioned(right: 0, bottom: 0, child: overlayAction!),
          ],
        ),
      ),
      const SizedBox(height: 8),
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: cardWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashText.caption(
                  20,
                  color: selected ? DashColors.bone : DashColors.ash,
                ),
              ),
              // Under the name, not on the card: there it hid the preview it was about.
              if (origin case final o?)
                Text(
                  o,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashText.caption(20, color: DashColors.ash),
                ),
              if (tag != null)
                Text(
                  tag!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashText.caption(20, color: DashColors.bone),
                ),
              if (details != null) ...[const SizedBox(height: 6), details!],
            ],
          ),
        ),
      ),
    ],
  );
}

/// Core's generic dial, for a theme that draws no card of its own (Classic).
class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.t);
  final DashTheme t;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height * 0.62);
    final rect = Rect.fromCircle(center: c, radius: size.height * 0.42);
    canvas.drawArc(
      rect,
      math.pi * 0.83,
      math.pi * 1.34,
      false,
      Paint()
        ..color = t.slate
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawArc(
      rect,
      math.pi * 0.83,
      math.pi * 0.8,
      false,
      Paint()
        ..color = t.bone
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );
    final dots = [t.eco, t.normal, t.sport, t.hyper];
    for (var i = 0; i < dots.length; i++) {
      canvas.drawCircle(
        Offset(size.width * 0.5 + (i - 1.5) * 18, size.height * 0.84),
        4,
        Paint()..color = dots[i],
      );
    }
  }

  @override
  bool shouldRepaint(_PreviewPainter old) => old.t != t;
}

/// A circle per mode (DIY on a scooter that has it, as its card in Riding
/// shows); tapping one reveals the preset grid beneath.
class AccentPicker extends ConsumerStatefulWidget {
  const AccentPicker({super.key});

  @override
  ConsumerState<AccentPicker> createState() => _AccentPickerState();
}

class _AccentPickerState extends ConsumerState<AccentPicker> {
  String? _editing;
  final _popover = GlobalKey();

  /// The grid opens under the circles, often below the fold: brought into
  /// sight once it has grown and the page has measured it (a frame later).
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final shown = _popover.currentContext;
        if (shown == null || !shown.mounted) return;
        Scrollable.ensureVisible(shown, duration: DashMotion.fast, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      });

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(themeProvider);
    final look = SettingsLook.of(context);
    final diy = ref.watch(
      vehicleProvider.select(
        (v) => v.customRide.known ? v.customRide.label.toUpperCase() : null,
      ),
    );
    final diyShown =
        diy != null &&
        ref.watch(scooterCapabilitiesProvider.select((s) => s.diyMode));
    final modes = [
      for (final m in DashTheme.accentModes)
        if (m != 'DIY' || diyShown) m,
    ];
    final editing = modes.contains(_editing) ? _editing : null;
    String label(String mode) => mode == 'DIY' ? diy! : mode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A tile of its own per name: in the mode face, side by side, the
        // names ran together (2026-12-07, "NORMAL SPORT HYPER CHARGING").
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final mode in modes)
              GestureDetector(
                key: ValueKey('accent-$mode'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _editing = editing == mode ? null : mode);
                },
                child: SizedBox(
                  width: 120,
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      AnimatedContainer(
                        duration: DashMotion.fast,
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: theme.accentNamed(mode),
                          border: Border.all(
                            color: editing == mode
                                ? DashColors.bone
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        label(mode),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: DashText.caption(
                          20,
                          color: DashColors.ash,
                        ).copyWith(letterSpacing: 1),
                      ),
                      const SizedBox(height: 4),
                    ],
                  ),
                ),
              ),
          ],
        ),
        AnimatedSize(
          duration: DashMotion.fast,
          curve: DashMotion.valueCurve,
          alignment: Alignment.topLeft,
          onEnd: _reveal,
          child: editing == null
              ? const SizedBox.shrink()
              : Padding(
                  key: _popover,
                  padding: const EdgeInsets.only(top: 16),
                  child: Container(
                    key: const ValueKey('accent-popover'),
                    padding: const EdgeInsets.all(DashSpace.cardPad),
                    decoration: BoxDecoration(
                      color: DashColors.inkLift,
                      borderRadius: BorderRadius.circular(
                        look.radius ?? DashRadius.card,
                      ),
                      border: Border.all(color: DashColors.slate, width: 1.5),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${label(editing)} accent',
                          style: DashText.caption(20),
                        ),
                        const SizedBox(height: 12),
                        for (var row = 0; row < 2; row++)
                          Padding(
                            padding: EdgeInsets.zero,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = row * 4; i < row * 4 + 4; i++) ...[
                                  GestureDetector(
                                    key: ValueKey('preset-$i'),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      ref
                                          .read(themeProvider.notifier)
                                          .setAccent(
                                            editing,
                                            accentPresets[i],
                                            label: label(editing),
                                          );
                                    },
                                    // The circle stays small; the target is the floor.
                                    child: SizedBox.square(
                                      dimension: DashTouch.min,
                                      child: Center(
                                        child: Container(
                                          width: 48,
                                          height: 48,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: accentPresets[i],
                                            border: Border.all(
                                              color:
                                                  theme.accentNamed(editing) ==
                                                      accentPresets[i]
                                                  ? DashColors.bone
                                                  : Colors.transparent,
                                              width: 2,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
        ),
        if (ref.read(themeProvider.notifier).customAccents)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: PrimaryButton(
              'Reset to theme colours',
              key: const ValueKey('accent-reset'),
              onTap: () {
                setState(() => _editing = null);
                ref.read(themeProvider.notifier).resetAccents();
              },
            ),
          ),
      ],
    );
  }
}
