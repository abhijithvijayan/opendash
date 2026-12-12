import 'package:flutter/widgets.dart' show Rect;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../themes/engine/theme_api.dart';
import '../themes/pack/pack_theme.dart';
import 'active_theme.dart';
import 'rider_state.dart' show riderEpochProvider;
import 'theme_choice.dart';
import 'theme_state.dart';

/// Bumped whenever a theme's grounds change, so the grounds are read again.
final groundsRevisionProvider = NotifierProvider<GroundsRevision, int>(
  GroundsRevision.new,
);

class GroundsRevision extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

/// The grounds this rider chose under the theme on screen. Read from the
/// stored choice only when one of them can have changed (a new choice, the
/// theme, the rider), not on every step of a palette's fade.
final _groundsProvider = Provider<Map<String, Object?>>((ref) {
  ref.watch(groundsRevisionProvider);
  ref.watch(riderEpochProvider);
  return ThemeChoice.groundsFor(
    ref.watch(activeSkinProvider.select((s) => s.id)),
  );
});

/// What lies under the cluster: the rider's own picture, else the theme's.
final groundProvider = Provider<BackgroundSpec>(
  (ref) => groundFor(
    ref.watch(activeSkinProvider),
    ref.watch(uiThemeProvider),
    ref.watch(_groundsProvider),
  ),
);

/// What lies under the lock screen; null keeps the canvas's ink.
final lockGroundProvider = Provider<BackgroundSpec?>(
  (ref) => lockGroundFor(
    ref.watch(activeSkinProvider),
    ref.watch(uiThemeProvider),
    ref.watch(_groundsProvider),
  ),
);

BackgroundSpec groundFor(
  DashSkin skin,
  DashPalette palette,
  Map<String, Object?> grounds,
) {
  final choice = grounds['choice'];
  final themeGround = skin is PackTheme
      ? skin.groundIn(palette, choice is String ? choice : null)
      : skin.background(palette);
  if (skin.ownPicture) {
    final own = _picture(
      grounds['dash'],
      palette,
      {
        for (final r in skin.groundRegions) ...{
          r.id: r.rect,
          'classic.${r.id}': r.rect,
          'dash.${r.id}': r.rect,
        },
      },
      shapes: {for (final r in skin.groundRegions) r.id: r},
    );
    if (own != null) return own;
  }
  return themeGround;
}

BackgroundSpec? lockGroundFor(
  DashSkin skin,
  DashPalette palette,
  Map<String, Object?> grounds,
) {
  if (skin.ownPicture) {
    final regions = PackCore.lockRegionsFor(
      skin.host.lock.layout.name,
      faceLeft: skin.host.lock.faceLeft,
    );
    final own = _picture(
      grounds['lock'],
      palette,
      {for (final r in regions) ...{r.id: r.rect, 'lock.${r.id}': r.rect}},
      shapes: {for (final r in regions) r.id: ProtectedRegion.of(r)},
    );
    if (own != null) return own;
  }
  final choice = grounds['choice'];
  return skin is PackTheme
      ? skin.lockGroundIn(palette, choice is String ? choice : null)
      : skin.lockBackground(palette);
}

/// A stored picture and its scrims; a scrim for a region the layout does
/// not have, or out of 0..1, is dropped.
ImageBackground? _picture(
  Object? raw,
  DashPalette palette,
  Map<String, Rect> regions, {
  Map<String, ProtectedRegion> shapes = const {},
}) {
  if (raw is! Map || raw['file'] is! String) return null;
  // Checked under one side's palettes only: under the other it is not drawn.
  final side = raw['side'] ?? 'both';
  if (side != 'both' && (side == 'light') != palette.isLight) return null;
  final scrims = raw['scrims'];
  return ImageBackground(
    raw['file'] as String,
    ink: palette.ink,
    scrims: [
      if (scrims is Map)
        for (final MapEntry(:key, :value) in scrims.entries)
          if (regions[key] case final rect?
              when value is num &&
                  value >= 0 &&
                  value <= 1 &&
                  (value > 0 || scrims[PackCore.solid(key)] == 1))
            () {
              final id = key.replaceFirst(RegExp(r'^(?:lock|dash|classic)\.'), '');
              return ScrimRegion.shaped(
                rect,
                value.toDouble(),
                id,
                shapes[id],
                halo: scrims[PackCore.pill(key)] != 1,
                solid: scrims[PackCore.solid(key)] == 1,
              );
            }(),
    ],
  );
}

