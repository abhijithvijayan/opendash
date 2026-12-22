

/// Every theme a rider can choose. Classic is loaded from the bundled system
/// pack before the app starts; gallery packs join after it.
/// A theme whose host choices do not validate is refused here; the rest of
/// what it must meet is `test/conformance`.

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
    themeRegistry.removeWhere((t) => t.id == id && t.id != classicThemeId);
