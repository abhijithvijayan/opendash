import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import 'gallery_state.dart';
import 'active_theme.dart' show storedThemeIdProvider;
import 'theme_states.dart' show installedThemesProvider;
import 'settings_state.dart';

/// The Themes page's two tabs (owner, 2026-12-23): the theme on the dash and
/// the rider's own, or the gallery to install from.
enum ThemesTab { yours, get }

final themesTabProvider = NotifierProvider<ThemesTabNotifier, ThemesTab>(ThemesTabNotifier.new);

class ThemesTabNotifier extends Notifier<ThemesTab> {
  @override
  ThemesTab build() {
    // Each visit starts at the theme on the dash; one that came for the
    // gallery (an offer's Show me, a notice, a gallery trial gone back
    // from) starts at Get themes.
    ref.listen(themeLibraryOpenProvider, (was, open) {
      if (open && was != true) state = ThemesTab.yours;
      if (!open && was == true && state == ThemesTab.get) ref.read(galleryTabSeenProvider.notifier).seen();
    });
    ref.listen(galleryFocusProvider, (_, focus) {
      if (focus) _toGallery();
    });
    // Built after the page opened and the gallery was asked for (a fresh
    // start): the ask is read here, and taken once the frame is done.
    if (ref.read(galleryFocusProvider)) {
      Future.microtask(() {
        if (ref.mounted) _toGallery();
      });
      return ThemesTab.get;
    }
    return ThemesTab.yours;
  }

  /// The gallery was asked for: Get themes, which starts with it, and the
  /// ask is taken so no later visit lands there by it.
  void _toGallery() {
    select(ThemesTab.get);
    ref.read(galleryFocusProvider.notifier).done();
  }

  void select(ThemesTab tab) {
    // Leaving Get themes stamps what was on screen; arriving stamps too, so
    // the badge goes as soon as it is opened.
    if (tab == ThemesTab.get || state == ThemesTab.get) ref.read(galleryTabSeenProvider.notifier).seen();
    state = tab;
  }
}

/// When Get themes was last opened: the badge counts only what came after.
/// One write a visit.
final galleryTabSeenProvider = NotifierProvider<GalleryTabSeen, int>(GalleryTabSeen.new);

class GalleryTabSeen extends Notifier<int> {
  @override
  int build() => PrefsService.getInt(PrefsKeys.galleryTabSeenAt, 0);

  void seen() {
    if (!TrustedClock.trusted) return;
    final at = TrustedClock.now().millisecondsSinceEpoch;
    PrefsService.setInt(PrefsKeys.galleryTabSeenAt, at);
    state = at;
  }
}

/// How many of the themes that Get themes marks NEW ([isNew], first seen at
/// [newAt]) are still offered (not installed) and came after the tab was
/// last opened ([seenAt]).
int galleryBadgeCount({required Set<String> offered, required Set<String> isNew, required Map<String, int> newAt, required int seenAt}) =>
    isNew.where((id) => offered.contains(id) && (newAt[id] ?? 0) > seenAt).length;

/// [galleryBadgeCount] for the Get themes tab; 0 by a clock not trusted.
final galleryBadgeProvider = Provider<int>((ref) {
  // On the tab itself the cards say NEW: no count over what is on screen.
  if (ref.watch(themesTabProvider) == ThemesTab.get || !TrustedClock.trusted) return 0;
  final isNew = ref.watch(galleryNewProvider);
  if (isNew.isEmpty) return 0;
  ref.watch(galleryProvider);
  ref.watch(installedThemesProvider);
  final gallery = ref.read(galleryProvider.notifier);
  final offered = {
    for (final e in gallery.offered)
      if (gallery.installed(e) == null) e.id,
  };
  return galleryBadgeCount(offered: offered, isNew: isNew, newAt: GalleryNew.read(), seenAt: ref.watch(galleryTabSeenProvider));
});

/// Whether the kept theme's Customise panel is open under its card: closed
/// on each visit and when another theme is kept.
final themeCustomiseOpenProvider = NotifierProvider<ThemeCustomiseOpen, bool>(ThemeCustomiseOpen.new);

class ThemeCustomiseOpen extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(themeLibraryOpenProvider, (_, open) {
      if (open) state = false;
    });
    ref.listen(storedThemeIdProvider, (_, _) => state = false);
    return false;
  }

  void toggle() => state = !state;
  void open() => state = true;
}
