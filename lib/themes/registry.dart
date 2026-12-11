import 'engine/theme_api.dart';
import 'pack/pack_theme.dart';
import 'wild_mood/wild_mood.dart';

/// Every theme a rider can choose. Classic is loaded from the bundled system
/// pack before the app starts; gallery packs join after it.
/// A theme whose host choices do not validate is refused here; the rest of
/// what it must meet is `test/conformance`.
///
/// Classic is the only system theme. Gallery themes join this registry after
/// their signed pack is installed.
const classicThemeId = 'classic';

final List<DashSkin> themeRegistry = [const WildMood()];

/// Theme packs the rider installed, after the registry's (`PackRegistry`).
final List<DashSkin> installedThemes = [];

/// The next version of an installed pack while the rider tries it, under
/// `<stored id>@next`: never in the picker, only on trial.
final List<DashSkin> stagedThemes = [];

/// Every theme there is: the registry's, then installed packs, then a
/// staged update on trial.
List<DashSkin> get allThemes => [
  ...themeRegistry,
  ...installedThemes,
  ...stagedThemes,
];

/// The folder under `lib/themes` that holds a theme's own code: the Motion
/// themes share one, and every pack is drawn by `pack/`.
String themeFolder(DashSkin t) => t is PackTheme ? 'pack' : t is WildMood ? 'wild_mood' : t.id;

DashSkin get classicTheme => themeRegistry.firstWhere(
  (theme) => theme.id == classicThemeId,
  orElse: () => throw StateError('The bundled Classic theme pack is unavailable'),
);

/// The one place an id becomes a theme: the registry's, then installed
/// packs, then a staged update. Official gallery themes are registered under
/// their public ids. An id nothing answers to is Classic.
DashSkin themeById(String id) =>
    allThemes.firstWhere((t) => t.id == id, orElse: () => classicTheme);

/// Adds an installed gallery theme under its stable public id.
bool registerGalleryTheme(DashSkin copy) {
  if (copy.id == classicThemeId ||
      !PackCore.galleryIds.contains(copy.id) ||
      themeRegistry.any((t) => t.id == copy.id && t is! PackTheme)) {
    return false;
  }
  if (copy.host.validate().isNotEmpty || copy.palettes.isEmpty) return false;
  themeRegistry.removeWhere((t) => t.id == copy.id);
  final rank = PackCore.galleryThemeIds.indexOf(copy.id);
  final at = themeRegistry.indexWhere(
    (t) => PackCore.galleryThemeIds.indexOf(t.id) > rank,
  );
  themeRegistry.insert(at < 0 ? themeRegistry.length : at, copy);
  return true;
}

/// Removes an installed gallery theme. Its id resolves to Classic until it
/// is installed again.
void unregisterGalleryTheme(String id) =>
    themeRegistry.removeWhere(
      (t) => t is PackTheme && t.id == id && t.id != classicThemeId,
    );
