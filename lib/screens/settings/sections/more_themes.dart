import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/gallery_state.dart';
import '../../../state/settings_state.dart';
import '../../../state/theme_states.dart';
import '../../../state/theme_trial.dart';
import '../../../theme/colors.dart';
import '../../../theme/tokens.dart';
import '../../../theme/typography.dart';
import '../../../theme_pack/gallery_index.dart';
import '../widgets.dart' show PrimaryButton, SectionHeader;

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
    if (!gallery.configured) return const SizedBox.shrink();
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
    final entries = gallery.offered;
    if (reachable && entries.isNotEmpty && ref.watch(galleryDotProvider)) {
      Future.microtask(() {
        if (mounted) ref.read(galleryDotProvider.notifier).seen();
      });
    }
    return Column(
      key: const ValueKey('more-themes'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        const SectionHeader('More themes'),
        if (!reachable)
          Text(
            'Not connected. Connect to Wi-Fi to see the gallery, or send themes from the OpenDash companion app on your phone.',
            key: const ValueKey('more-themes-offline'),
            style: DashText.caption(20, color: DashColors.ash),
          )
        else if (entries.isEmpty)
          Text(
            view.looking
                ? 'Looking at the gallery…'
                : view.index == null
                    ? 'The gallery did not answer. Try again later, or send themes from the OpenDash companion app.'
                    : 'Nothing new in the gallery for this OpenDash.',
            key: const ValueKey('more-themes-empty'),
            style: DashText.caption(20, color: DashColors.ash),
          )
        else ...[
          Text('From the OpenDash gallery. Each is checked here before you try it for ${ThemeTrialNotifier.length} seconds.',
              style: DashText.caption(20, color: DashColors.ash)),
          const SizedBox(height: 12),
          Wrap(spacing: 14, runSpacing: 16, children: [for (final e in entries) _GalleryCard(e)]),
        ],
      ],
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
    final action = getting
        ? 'Getting…'
        : update
            ? 'Update'
            : have == null
                ? 'Get'
                : 'Installed';
    return SizedBox(
      key: ValueKey('gallery-card-${e.id}'),
      width: 300,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 300,
            height: 180,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: DashColors.inkLift,
              borderRadius: BorderRadius.circular(DashRadius.card),
              border: Border.all(color: DashColors.slate, width: 1.5),
            ),
            child: Stack(
              children: [
                Positioned.fill(child: _Preview(e)),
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
          ),
          const SizedBox(height: 8),
          Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(22, color: DashColors.bone)),
          Text(
            [if (e.author.isNotEmpty) 'by ${e.author}', size(e.bytes), ?e.sideLabel].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DashText.caption(20, color: DashColors.ash),
          ),
          if (update)
            Text('Version ${e.version} is out; you have $had', style: DashText.caption(20, color: DashColors.bone)),
          const SizedBox(height: 8),
          if (update || have == null)
            PrimaryButton(
              action,
              key: ValueKey('gallery-get-${e.id}'),
              onTap: () async {
                if (getting) return;
                await gallery.get(e);
                // A successful Get starts a theme trial. Another Get can
                // finish after that trial has closed Settings and unmounted
                // this card; the widget's ref is no longer safe to read.
                if (!context.mounted) return;
                // The trial is on the dash: show it.
                if (ref.read(themeTrialProvider) != null) ref.read(settingsScreenOpenProvider.notifier).close();
              },
            )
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
          if (png == null) {
            return Center(child: Text(widget.e.name, style: DashText.caption(20, color: DashColors.ash)));
          }
          return Image.memory(png, fit: BoxFit.cover, cacheWidth: 400, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink());
        },
      );
}
