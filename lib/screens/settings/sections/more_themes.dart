import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/analytics_logger.dart' show uiTap;
import '../../../services/build_info.dart';
import '../../../providers/mock_provider.dart' show vehicleProvider;
import '../../../state/catalog_state.dart' show companionPageProvider, shownAddress;
import '../../../state/bundled_themes.dart';
import '../../../state/gallery_state.dart';
import '../../../state/theme_ratings.dart';
import '../../../state/link_state.dart' show linkCarryingProvider;
import '../../../state/official_build.dart';
import '../../../state/qr_card.dart';
import '../../../state/pack_inbox.dart' show packStoreProvider;
import '../../../state/theme_state.dart' show themeProvider;
import '../../../theme/dash_theme.dart';
import '../../../state/settings_state.dart';
import '../../../state/theme_states.dart';
import '../../../state/theme_trial.dart';
import '../../../theme/colors.dart';
import '../../../theme/tokens.dart';
import '../../../theme/typography.dart';
import '../../../theme_pack/gallery_index.dart';
import '../widgets.dart' show PrimaryButton, SectionHeader;
import '../../../widgets/catalog_withheld_card.dart';
import '../../../widgets/theme_card_picture.dart';
import 'theme_picker.dart' show ThemeList;
import 'theme_rating.dart';

/// Themes → More themes: the gallery's packs, from its signed
/// index. Hidden when the build names no gallery; with no network the list
/// gives way to a line pointing to the companion. Get fetches the pack
/// from the gallery's hosts and installs it as the inbox does, then a
/// trial; an installed older version offers Update.
class MoreThemes extends ConsumerStatefulWidget {
  const MoreThemes({super.key});

  @override
  ConsumerState<MoreThemes> createState() => _MoreThemesState();
}

class _MoreThemesState extends ConsumerState<MoreThemes> {
  /// Counts the rider's Refreshes: the cards are made again on each, so a
  /// preview that did not come is asked for again.
  int _round = 0;

  /// The gallery asked again by the rider, with what it said: there was no
  /// way to ask, and nothing told a gallery that had not answered from one
  /// with nothing new (owner, 2026-12-21).
  Widget _refresh(GalleryView view, bool reachable) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        PrimaryButton(
          view.looking ? 'Looking…' : 'Refresh',
          key: const ValueKey('more-themes-refresh'),
          onTap: () {
            if (view.looking) return;
            uiTap('more-themes-refresh');
            setState(() => _round++);
            ref.read(galleryProvider.notifier).refresh();
          },
        ),
        const SizedBox(width: 16),
        // Spins for a look the rider asked for; the look made on opening
        // says so in words only.
        if (view.looking && _round > 0) ...[
          SizedBox(
            key: const ValueKey('more-themes-syncing'),
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.5, color: DashColors.ash),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Text(
            view.looking
                ? 'Asking the gallery…'
                : !reachable
                ? 'No internet: the gallery cannot be asked now.'
                : view.failed
                ? 'The gallery did not answer.'
                : view.index == null
                ? ''
                : 'The gallery has ${view.index!.packs.length} ${view.index!.packs.length == 1 ? 'theme' : 'themes'}.',
            key: const ValueKey('more-themes-status'),
            style: DashText.caption(20, color: DashColors.ash),
          ),
        ),
      ],
    ),
  );

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) ref.read(galleryProvider.notifier).opened();
    });
  }

  @override
  Widget build(BuildContext context) {
    final gallery = ref.read(galleryProvider.notifier);
    if (!gallery.configured) {
      return const _MoreColumn(photoInGrid: true, children: [_Bundled(lead: null)]);
    }
    // An unofficial build gets nothing from OpenDash's gallery: the themes
    // it carries stay.
    if (ref.watch(catalogWithheldProvider)) {
      return const _MoreColumn(
        photoInGrid: true,
        children: [CatalogWithheldCard(from: 'themes'), SizedBox(height: 16), _Bundled(lead: null)],
      );
    }
    final view = ref.watch(galleryProvider);
    final reachable = ref.watch(galleryReachableProvider);
    ref.watch(installedThemesProvider);
    if (ref.watch(galleryFocusProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        Scrollable.ensureVisible(context, alignment: 0.05);
        ref.read(galleryFocusProvider.notifier).done();
      });
    }
    // Liked themes first, new ones before them for their first week, the
    // rest by name: in the index's own order a rider met the same twelve
    // every time (owner, 2026-12-22).
    final offered = {for (final e in gallery.offered) e.id: e};
    final entries = [
      for (final id in byPopularity(
        offered.keys,
        ref.watch(themeRatingsProvider.select((r) => r.summaries)),
        ref.watch(galleryNewProvider),
        (id) => offered[id]!.name,
      ))
        offered[id]!,
    ];
    if (reachable && entries.isNotEmpty && ref.watch(galleryDotProvider)) {
      Future.microtask(() {
        if (mounted) ref.read(galleryDotProvider.notifier).seen();
      });
    }
    // Theme downloads go over Wi-Fi or the update link: on the scooter's
    // bare mobile data the gallery's host stalls, so the themes OpenDash
    // carries stand in.
    final onWifi =
        ref.watch(vehicleProvider.select((v) => v.wifiConnected && v.wifiValidated)) || ref.watch(linkCarryingProvider);
    final bundledShown = !onWifi || (entries.isEmpty && !view.looking && view.index == null);
    return _MoreColumn(
      photoInGrid: bundledShown || entries.isNotEmpty,
      children: [
        _refresh(view, reachable),
        if (!onWifi)
          _Bundled(
            key: const ValueKey('more-themes-offline'),
            lead: reachable
                ? 'Connect to Wi-Fi to download themes: they can\'t download over mobile data yet. These come with OpenDash.'
                : 'No internet. Connect to Wi-Fi to download themes. These come with OpenDash.',
          )
        else if (entries.isEmpty)
          view.looking
              ? Text(
                  'Looking at the gallery…',
                  key: const ValueKey('more-themes-empty'),
                  style: DashText.caption(20, color: DashColors.ash),
                )
              : view.index == null
              ? const _Bundled(
                  key: ValueKey('more-themes-empty'),
                  lead: 'The gallery did not answer, so these come from OpenDash itself. Try again later for the newest versions.',
                )
              : Text(
                  'You have every theme the gallery has for this OpenDash.',
                  key: const ValueKey('more-themes-empty'),
                  style: DashText.caption(20, color: DashColors.ash),
                )
        else ...[
          Text('From the OpenDash gallery. Each is checked here before you try it for ${ThemeTrialNotifier.length} seconds.',
              style: DashText.caption(20, color: DashColors.ash)),
          const SizedBox(height: 12),
          KeyedSubtree(
            key: ValueKey(_round),
            child: Wrap(spacing: 24, runSpacing: 20, children: [const PhotoThemeCard(), for (final e in entries) _GalleryCard(e)]),
          ),
        ],
      ],
    );
  }
}

class _MoreColumn extends StatelessWidget {
  const _MoreColumn({required this.children, this.photoInGrid = false});
  final List<Widget> children;

  /// Whether [children] already hold [PhotoThemeCard] in their grid.
  final bool photoInGrid;

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('more-themes'),
    crossAxisAlignment: CrossAxisAlignment.start,
    // The Get themes tab names it: no heading of its own.
    children: [
      ...children,
      if (!photoInGrid) ...[const SizedBox(height: 16), const PhotoThemeCard()],
    ],
  );
}

/// The end of Get themes (owner, 2026-12-23): for designers and developers,
/// building a theme from scratch for the gallery or a theme source of their
/// own, kept apart from a theme of one's photo. A code to scan to the
/// themes repository's guide: the scooter has no browser.
class ThemeMakersSection extends ConsumerWidget {
  const ThemeMakersSection({super.key});

  static const guide = 'https://github.com/abhijithvijayan/opendash-themes#adding-a-theme';

  static const qr = QrCard(
    id: 'make-theme',
    title: 'Build a theme from scratch',
    caption:
        'For designers and developers. Scan with your phone for the guide: start from the starter theme, '
        'try it on your scooter, and send it to the gallery, or run a theme source of your own.',
    url: guide,
    shown: 'github.com/abhijithvijayan/opendash-themes',
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    key: const ValueKey('theme-makers'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 32),
      const SectionHeader('For theme makers'),
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Build a theme from scratch', style: DashText.caption(22, color: DashColors.bone)),
                const SizedBox(height: 4),
                Text(
                  'For designers and developers: your own layout and colours, shared in the gallery or from your own '
                  'theme source. For a photo, use Your own photo.',
                  style: DashText.caption(20, color: DashColors.ash),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          PrimaryButton('Guide', key: const ValueKey('make-theme-how'), onTap: () => ref.read(qrCardProvider.notifier).show(qr, from: 'themes')),
        ],
      ),
    ],
  );
}

/// A theme of the rider's own photo, made in the companion app: a card in
/// the grid like any theme, so riders find it where they look for themes.
/// Its tap says how, with the app's QR: one too old cannot send photos.
class PhotoThemeCard extends ConsumerWidget {
  const PhotoThemeCard({super.key});

  static QrCard qr(String page) => QrCard(
    id: 'photo-theme',
    title: 'Your own photo as a theme',
    caption:
        '1. Scan to get or update the OpenDash Companion app: older versions cannot send photos.\n'
        '2. Connect it to the scooter.\n'
        '3. In its Themes, tap Create a wallpaper theme, pick a photo and send it.\n'
        'Try it here for 30 seconds, then Keep.',
    url: page,
    shown: shownAddress(page),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const w = ThemeList.wideCard;
    void open() => ref.read(qrCardProvider.notifier).show(qr(ref.read(companionPageProvider)), from: 'themes');
    return SizedBox(
      key: const ValueKey('photo-theme-card'),
      width: w,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: open,
            child: Container(
              width: w,
              height: w * 0.6,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(DashRadius.card),
                border: Border.all(color: DashColors.slate, width: 1.5),
              ),
              child: const CustomPaint(painter: _PhotoSketch()),
            ),
          ),
          const SizedBox(height: 8),
          Text('Your own photo', maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(22, color: DashColors.bone)),
          Text('Made in the Companion app', maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(20, color: DashColors.ash)),
          const RatingLine(''),
          const SizedBox(height: 8),
          PrimaryButton('How to', key: const ValueKey('photo-theme-how'), onTap: open),
        ],
      ),
    );
  }
}

/// A sunset over hills with the dash's readings on glass: what a photo
/// theme looks like, drawn, so no one's picture is shipped.
class _PhotoSketch extends CustomPainter {
  const _PhotoSketch();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final all = Offset.zero & size;
    canvas.drawRect(
      all,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2B3A67), Color(0xFFE8735A), Color(0xFFF6C177)],
          stops: [0, 0.62, 1],
        ).createShader(all),
    );
    canvas.drawCircle(Offset(w * 0.68, h * 0.58), h * 0.16, Paint()..color = const Color(0xFFFFE3A3));
    Path hill(double y0, double a, double b) => Path()
      ..moveTo(0, h * y0)
      ..quadraticBezierTo(w * a, h * (y0 - 0.22), w * b, h * y0)
      ..quadraticBezierTo(w * 0.85, h * (y0 + 0.08), w, h * (y0 - 0.06))
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(hill(0.74, 0.25, 0.55), Paint()..color = const Color(0xFF6B3A5B));
    canvas.drawPath(hill(0.86, 0.4, 0.7), Paint()..color = const Color(0xFF3A2440));
    final glass = Paint()..color = const Color(0x8C0B0F1A);
    final ink = Paint()..color = const Color(0xFFF4F6FA);
    RRect plate(Rect r) => RRect.fromRectAndRadius(r, Radius.circular(h * 0.04));
    // The speed, the battery, the trip: each reading on its own glass.
    canvas.drawRRect(plate(Rect.fromLTWH(w * 0.36, h * 0.30, w * 0.28, h * 0.26)), glass);
    canvas.drawRRect(plate(Rect.fromLTWH(w * 0.40, h * 0.36, w * 0.20, h * 0.13)), ink);
    canvas.drawRRect(plate(Rect.fromLTWH(w * 0.78, h * 0.28, w * 0.16, h * 0.16)), glass);
    canvas.drawRRect(plate(Rect.fromLTWH(w * 0.81, h * 0.33, w * 0.10, h * 0.05)), ink);
    canvas.drawRRect(plate(Rect.fromLTWH(w * 0.05, h * 0.84, w * 0.34, h * 0.10)), glass);
    canvas.drawRRect(plate(Rect.fromLTWH(w * 0.08, h * 0.87, w * 0.18, h * 0.04)), ink);
    // The status strip.
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h * 0.09), Paint()..color = const Color(0xCC05070A));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// The gallery themes OpenDash carries, for when the gallery is out of
/// reach; those already on the scooter are left out.
class _Bundled extends ConsumerWidget {
  const _Bundled({super.key, required this.lead});
  final String? lead;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(installedThemesProvider);
    final store = ref.read(packStoreProvider);
    final all = ref.watch(bundledThemesProvider).value ?? const <BundledTheme>[];
    final offered = [
      for (final b in all)
        if (!bundledInstalled(b.id, store)) b,
    ];
    if (offered.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
        lead == null
            ? 'Send themes from the OpenDash companion app on your phone.'
            : 'Connect to Wi-Fi to see the gallery, or send themes from the OpenDash companion app.',
        style: DashText.caption(20, color: DashColors.ash),
      ),
          const SizedBox(height: 16),
          const PhotoThemeCard(),
        ],
      );
    }
    final palette = ref.watch(themeProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (lead case final l?) ...[
          Text(l, style: DashText.caption(20, color: DashColors.ash)),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 24,
          runSpacing: 20,
          children: [
            const PhotoThemeCard(),
            for (final b in offered)
              _BundledCard(b, palette),
          ],
        ),
      ],
    );
  }
}

class _BundledCard extends ConsumerStatefulWidget {
  const _BundledCard(this.b, this.palette);
  final BundledTheme b;
  final DashTheme palette;

  @override
  ConsumerState<_BundledCard> createState() => _BundledCardState();
}

class _BundledCardState extends ConsumerState<_BundledCard> {
  bool _adding = false;

  @override
  Widget build(BuildContext context) {
    final b = widget.b;
    final t = b.preview;
    final shown = t == null
        ? widget.palette
        : (widget.palette.isLight
                  ? t.defaultDay ?? t.defaultNight
                  : t.defaultNight)
              .palette;
    const w = ThemeList.wideCard;
    return SizedBox(
      key: ValueKey('bundled-card-${b.id}'),
      width: w,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: w,
            height: w * 0.6,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: shown.ink,
              borderRadius: BorderRadius.circular(DashRadius.card),
              border: Border.all(color: DashColors.slate, width: 1.5),
            ),
            child: b.picture != null
                ? Image.memory(b.picture!, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink())
                : t == null
                ? null
                : ThemeCardPicture(t, shown, width: w, galleryPicture: false),
          ),
          const SizedBox(height: 8),
          Text(b.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(22, color: DashColors.bone)),
          // One line each, on every card: a line some cards had and others
          // did not put their buttons at different heights along a row.
          Text(
            [if (b.author.isNotEmpty) 'by ${b.author}', if ((t?.pictureCount ?? 0) > 1) '${t!.pictureCount} pictures'].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DashText.caption(20, color: DashColors.ash),
          ),
          RatingLine(b.id),
          const SizedBox(height: 8),
          PrimaryButton(
            _adding ? 'Adding…' : 'Add',
            key: ValueKey('bundled-add-${b.id}'),
            onTap: () async {
              if (_adding) return;
              setState(() => _adding = true);
              await ref.read(addBundledProvider)(b);
              if (!context.mounted) return;
              setState(() => _adding = false);
              if (ref.read(themeTrialProvider) != null) ref.read(settingsScreenOpenProvider.notifier).close();
            },
          ),
        ],
      ),
    );
  }
}

class _GalleryCard extends ConsumerWidget {
  const _GalleryCard(this.e);
  final GalleryEntry e;

  static String size(int bytes) => bytes < 1024 * 1024 ? '${(bytes / 1024).ceil()} KB' : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gallery = ref.read(galleryProvider.notifier);
    final getting = ref.watch(galleryProvider.select((v) => v.getting.contains(e.id)));
    final have = gallery.installed(e);
    final had = gallery.galleryThemeVersion(e) ?? have?.version;
    final update = had != null && had < e.version;
    // Said on the card, not only after a tap on Get.
    final tooNew = e.minOpenDash > (BuildInfo.number ?? 0);
    final part = getting ? ref.watch(galleryProgressProvider.select((p) => p[e.id])) : null;
    final isNew = have == null && ref.watch(galleryNewProvider).contains(e.id);
    final checking = getting && ref.watch(galleryCheckingProvider.select((c) => c.contains(e.id)));
    final action = getting
        ? checking
              ? part != null
                    ? 'Checking… ${(part * 100).floor()}%'
                    : 'Checking…'
              : part != null
              ? 'Getting… ${(part * 100).floor()}%'
              : 'Getting…'
        : update
            ? 'Update'
            : have == null
                ? 'Get'
                : 'Installed';
    final canGet = !tooNew && (update || have == null);
    Future<void> get() async {
      if (getting) return;
      await gallery.get(e);
      // A successful Get starts a theme trial. Another Get can
      // finish after that trial has closed Settings and unmounted
      // this card; the widget's ref is no longer safe to read.
      if (!context.mounted) return;
      // The trial is on the dash: show it.
      if (ref.read(themeTrialProvider) != null) ref.read(settingsScreenOpenProvider.notifier).close();
    }

    final picture = Container(
            width: ThemeList.wideCard,
            height: ThemeList.wideCard * 0.6,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: DashColors.inkLift,
              borderRadius: BorderRadius.circular(DashRadius.card),
              border: Border.all(color: DashColors.slate, width: 1.5),
            ),
            child: Stack(
              children: [
                Positioned.fill(child: _Preview(e)),
                if (isNew)
                  Positioned(
                    left: 8,
                    top: 8,
                    child: Container(
                      key: ValueKey('gallery-new-${e.id}'),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: DashColors.bone,
                        borderRadius: BorderRadius.circular(DashRadius.chip),
                      ),
                      child: Text('NEW', style: DashText.title(18, color: DashColors.ink).copyWith(letterSpacing: 1)),
                    ),
                  ),
                if (getting)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        key: ValueKey('gallery-progress-${e.id}'),
                        widthFactor: checking && part == null ? 1.0 : (part ?? 0).clamp(0.0, 1.0),
                        child: Container(height: 6, color: DashColors.bone),
                      ),
                    ),
                  ),
                if (e.beta)
                  Positioned(
                    right: 8,
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: DashColors.bone,
                        borderRadius: BorderRadius.circular(DashRadius.chip),
                      ),
                      child: Text(
                        'BETA',
                        style: DashText.title(18, color: DashColors.ink).copyWith(letterSpacing: 1),
                      ),
                    ),
                  ),
              ],
            ),
          );
    return SizedBox(
      key: ValueKey('gallery-card-${e.id}'),
      width: ThemeList.wideCard,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The picture is the biggest thing to tap: it gets the theme as
          // Get does (owner, 2026-12-22).
          if (canGet)
            GestureDetector(
              key: ValueKey('gallery-thumb-${e.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                uiTap('gallery-thumb', {'id': e.id});
                get();
              },
              child: picture,
            )
          else
            picture,
          const SizedBox(height: 8),
          Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(22, color: DashColors.bone)),
          Text(
            [if (e.author.isNotEmpty) 'by ${e.author}', size(e.bytes), ?e.sideLabel, if (e.pictures > 1) '${e.pictures} pictures'].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DashText.caption(20, color: DashColors.ash),
          ),
          RatingLine(e.id),
          if (update)
            Text('Version ${e.version} is out; you have $had', style: DashText.caption(20, color: DashColors.bone)),
          const SizedBox(height: 8),
          if (tooNew && (update || have == null))
            Text(
              'Needs a newer OpenDash. Update it in Help & updates.',
              key: ValueKey('gallery-too-new-${e.id}'),
              style: DashText.caption(20, color: DashColors.ash),
            )
          else if (canGet)
            PrimaryButton(action, key: ValueKey('gallery-get-${e.id}'), onTap: get)
          else
            Text(action, key: ValueKey('gallery-installed-${e.id}'), style: DashText.caption(20, color: DashColors.ash)),
        ],
      ),
    );
  }
}

class _Preview extends ConsumerStatefulWidget {
  const _Preview(this.e);
  final GalleryEntry e;

  @override
  ConsumerState<_Preview> createState() => _PreviewState();
}

class _PreviewState extends ConsumerState<_Preview> {
  late Future<Uint8List?> _png = ref.read(galleryProvider.notifier).preview(widget.e);

  @override
  void didUpdateWidget(_Preview old) {
    super.didUpdateWidget(old);
    if (old.e.sha256 != widget.e.sha256) _png = ref.read(galleryProvider.notifier).preview(widget.e);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
        future: _png,
        builder: (context, snap) {
          final png = snap.data;
          // Still coming, or not to be had: said apart, so a card whose
          // picture is on its way does not look like one without (riders
          // took slow previews for missing ones, 2026-12).
          if (snap.connectionState != ConnectionState.done) {
            return Center(
              key: ValueKey('gallery-preview-loading-${widget.e.id}'),
              child: SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5, color: DashColors.ash)),
            );
          }
          if (png == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(widget.e.name, style: DashText.caption(22, color: DashColors.bone)),
                    Text(
                      'Preview not loaded. Refresh to try again.',
                      textAlign: TextAlign.center,
                      style: DashText.caption(20, color: DashColors.ash),
                    ),
                  ],
                ),
              ),
            );
          }
          return Image.memory(png, fit: BoxFit.cover, cacheWidth: 400, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink());
        },
      );
}

