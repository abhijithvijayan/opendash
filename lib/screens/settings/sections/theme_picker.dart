import 'dart:async';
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
import '../../../state/theme_ratings.dart';
import '../../../themes/engine/theme_api.dart' show DashSkin;
import '../../../theme/colors.dart';
import '../../../theme/dash_theme.dart';
import '../../../theme/typography.dart';
import '../../../theme/tokens.dart';
import '../settings_look.dart';
import '../widgets.dart' show PrimaryButton, SectionHeader;

/// The themes the rider may pick ([selectableThemesProvider]). The one kept
/// is selected; tapping another tries it on the dash for a few seconds
/// (`ThemeTrialNotifier`): nothing changes for good until the rider keeps it.
/// Themes of their own first, in the registry's order, then each family
/// (`DashSkin.family`) under its name, so five themes on one layout read as
/// one choice of art, not five unrelated designs.
class ThemeList extends ConsumerWidget {
  const ThemeList({super.key, this.cardWidth = 190, this.heading = 'Theme'});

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
              icon: Icon(
                Icons.more_horiz_rounded,
                color: DashColors.bone,
                size: 30,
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
                  if (ref.read(themeTrialProvider) != null)
                    ref.read(settingsScreenOpenProvider.notifier).close();
                } else {
                  ref.read(packInboxProvider.notifier).remove(t.id);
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
                if (update != null) 'version ${update.version} out',
              ].where((s) => s.isNotEmpty).join(' · '),
        overlayAction: menu == null
            ? null
            : Container(
                width: DashTouch.min,
                height: DashTouch.min,
                decoration: BoxDecoration(
                  color: DashColors.ink.withValues(alpha: 0.9),
                  shape: BoxShape.circle,
                  border: Border.all(color: DashColors.slate),
                ),
                child: menu,
              ),
        cardWidth: cardWidth,
        key: ValueKey('theme-family-${t.id}'),
        label: t.name,
        tag: t.id == trial?.to
            ? 'Preview · not saved'
            : t.id == kept
            ? 'Kept'
            : 'Try it',
        beta: states[t.id]?.beta ?? false,
        selected: t.id == kept || t.id == trial?.to,
        ground: shown.ink,
        painter: previewFor(t, shown),
        details: cardWidth >= 260 && t.id == kept && trial == null
            ? _ThemeRating(t.id)
            : null,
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
                    () =>
                        ref.read(packInboxProvider.notifier).remove(p.storedId),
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
    final chosen =
        grounds['choice'] is String && names.containsKey(grounds['choice'])
        ? grounds['choice'] as String
        : names.keys.firstOrNull;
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
        if (names.length > 1) ...[
          const SectionHeader('Background'),
          Wrap(
            spacing: 14,
            runSpacing: 12,
            children: [
              for (final MapEntry(key: id, value: name) in names.entries)
                _Key(
                  'pack-background-$id',
                  name,
                  () => inbox.chooseBackground(skin.id, id),
                  selected: id == chosen,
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
                        'Saved from Classic. Restore it here to use it again.',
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

/// A labelled key, at least `DashTouch.min` wide and `DashTouch.control` tall.
class _Key extends StatelessWidget {
  const _Key(this.id, this.label, this.onTap, {this.selected = false});
  final String id;
  final String label;
  final VoidCallback onTap;
  final bool selected;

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
        color: selected ? DashColors.bone : null,
        borderRadius: BorderRadius.circular(DashRadius.card),
        border: Border.all(
          color: selected ? DashColors.bone : DashColors.slate,
          width: 1.5,
        ),
      ),
      child: Text(
        label,
        style: DashText.caption(
          22,
          color: selected ? DashColors.ink : DashColors.bone,
        ),
      ),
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
          tag: onScreen == t.name
              ? 'On screen'
              : selected == t.name
              ? 'Selected · ${t.isLight ? 'day' : 'night'}'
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
        if (!skin.hasDay) ...[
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
  });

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
                        Positioned.fill(child: CustomPaint(painter: painter)),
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
              Positioned(right: 4, bottom: 4, child: overlayAction!),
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

class _ThemeRating extends ConsumerStatefulWidget {
  const _ThemeRating(this.themeId);
  final String themeId;

  @override
  ConsumerState<_ThemeRating> createState() => _ThemeRatingState();
}

class _ThemeRatingState extends ConsumerState<_ThemeRating> {
  int _draft = 0;
  String? _status;
  bool _statusIsError = false;

  @override
  void didUpdateWidget(covariant _ThemeRating oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.themeId != widget.themeId) {
      _draft = 0;
      _status = null;
      _statusIsError = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ratings = ref.watch(themeRatingsProvider);
    // Only a theme the server takes a vote for.
    if (!themeRatingsEnabled || !ratings.rated.contains(widget.themeId))
      return const SizedBox.shrink();
    final previous = ratings.votes[widget.themeId];
    final selected = _draft == 0 ? previous ?? 0 : _draft;
    final summary = ratings.summaries[widget.themeId];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.star_rounded, size: 19, color: DashColors.warning),
            const SizedBox(width: 4),
            Text(
              summary == null
                  ? ratings.loading
                        ? 'Loading ratings…'
                        : ratings.error != null
                        ? 'Ratings unavailable'
                        : 'No ratings yet'
                  : '${summary.average.toStringAsFixed(1)} · ${summary.count} ratings',
              style: DashText.caption(18, color: DashColors.ash),
            ),
            if (ratings.error != null)
              IconButton(
                tooltip: 'Retry ratings',
                onPressed: ratings.loading
                    ? null
                    : ref.read(themeRatingsProvider.notifier).refresh,
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 19,
                  color: DashColors.ash,
                ),
              ),
          ],
        ),
        Text(
          previous == null ? 'Rate this theme' : 'Your rating',
          style: DashText.caption(17, color: DashColors.ash),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (var star = 1; star <= 5; star++)
              SizedBox(
                width: DashTouch.control,
                height: DashTouch.control,
                child: IconButton(
                  tooltip: '$star star${star == 1 ? '' : 's'}',
                  onPressed: ratings.submitting
                      ? null
                      : () => setState(() {
                          _draft = star;
                          _status = null;
                          _statusIsError = false;
                        }),
                  icon: Icon(
                    star <= selected
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    size: 32,
                    color: DashColors.warning,
                  ),
                ),
              ),
          ],
        ),
        if (_draft > 0 && _draft != previous)
          TextButton(
            onPressed: ratings.submitting
                ? null
                : () async {
                    final error = await ref
                        .read(themeRatingsProvider.notifier)
                        .rate(widget.themeId, _draft);
                    if (!mounted) return;
                    setState(() {
                      _statusIsError = error != null;
                      _status = error ?? 'Rating saved.';
                      if (error == null) _draft = 0;
                    });
                  },
            child: Text(
              ratings.submitting
                  ? 'Sending…'
                  : previous == null
                  ? 'Submit rating'
                  : 'Update rating',
            ),
          ),
        if (ratings.submitting)
          Text(
            'Sending your rating…',
            style: DashText.caption(16, color: DashColors.ash),
          ),
        if (_status != null)
          Text(
            _status!,
            style: DashText.caption(
              16,
              color: _statusIsError ? DashColors.warning : DashColors.eco,
            ),
          ),
        Text(
          'One editable vote, shared with Companion after pairing. No scooter details are sent.',
          style: DashText.caption(16, color: DashColors.ash),
        ),
      ],
    );
  }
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
          child: editing == null
              ? const SizedBox.shrink()
              : Padding(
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
