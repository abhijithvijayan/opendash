import 'dart:convert';
import 'dart:ui' show Color;

import '../services/prefs_service.dart';
import '../themes/engine/theme_api.dart';
import '../themes/registry.dart';

/// What the rider chose, apart from any theme: the theme, its palette on
/// screen, the day and night palettes auto theme switches between, and what
/// they customised. Stored as one JSON pref, [PrefsKeys.themeChoice].
class ThemeChoice {
  const ThemeChoice({
    required this.theme,
    required this.palette,
    required this.day,
    required this.night,
    this.accents = const {},
    this.keptAccents = const {},
    this.others = const {},
  });

  static const version = 1;

  /// What the rider chose in each other theme they have kept before, by
  /// theme id, so going back to one finds its palettes as they were.
  final Map<String, Map<String, Object?>> others;

  final String theme;

  /// Palette ids within [theme]. [day] is null for a theme with no light
  /// palette.
  final String palette;
  final String? day;
  final String night;

  /// Custom mode accents over [palette], by `DashTheme.accentModes` name.
  final Map<String, int> accents;

  /// The accents of this theme's other palettes, by palette id, put back
  /// when that palette is on screen again (an automatic Light/Dark switch).
  final Map<String, Map<String, int>> keptAccents;

  DashSkin get skin => themeById(theme);

  ThemeChoice copyWith({String? palette, String? day, String? night, Map<String, int>? accents, Map<String, Map<String, int>>? keptAccents}) => ThemeChoice(
        theme: theme,
        palette: palette ?? this.palette,
        day: day ?? this.day,
        night: night ?? this.night,
        accents: accents ?? this.accents,
        keptAccents: keptAccents ?? this.keptAccents,
        others: others,
      );

  /// [id] on screen with its own accents, if it had any; the accents of the
  /// palette leaving the screen are kept for its return. Picking the palette
  /// already on screen clears its accents, as it always has.
  ThemeChoice showPalette(String? id) {
    if (id == null || id == palette) return copyWith(palette: id, accents: const {});
    final kept = {...keptAccents, if (accents.isNotEmpty) palette: accents}..remove(id);
    if (accents.isEmpty) kept.remove(palette);
    return copyWith(palette: id, accents: keptAccents[id] ?? const {}, keptAccents: kept);
  }

  /// The choice with [themeId] on screen: its palettes as last kept, or its
  /// defaults. This theme's own choice is kept under [others].
  ThemeChoice switchTo(String themeId) {
    if (themeId == theme) return this;
    final mine = toJson()..remove('others');
    final kept = {...others, theme: mine}..remove(themeId);
    final back = others[themeId];
    final target = (back == null ? null : fromJson({...back, 'v': version, 'theme': themeId})) ?? ThemeChoice.defaultsFor(themeById(themeId));
    return ThemeChoice(
        theme: target.theme, palette: target.palette, day: target.day, night: target.night, accents: target.accents, keptAccents: target.keptAccents, others: kept);
  }

  Map<String, Object?> toJson() => {
        'v': version,
        'theme': theme,
        'palette': palette,
        'day': day,
        'night': night,
        'overrides': {'accents': accents, if (keptAccents.isNotEmpty) 'kept': keptAccents},
        if (others.isNotEmpty) 'others': others,
      };

  /// A theme's defaults: its first dark palette on screen.
  factory ThemeChoice.defaultsFor(DashSkin skin) => ThemeChoice(
        theme: skin.id,
        palette: skin.defaultNight.id,
        day: skin.defaultDay?.id,
        night: skin.defaultNight.id,
      );

  /// Anything unknown (a theme since removed, a palette renamed) falls back
  /// to that theme's defaults, never to an error.
  static ThemeChoice? fromJson(Object? json) {
    if (json is! Map || json['v'] is! int) return null;
    final skin = themeById(json['theme'] is String ? json['theme'] as String : '');
    final base = ThemeChoice.defaultsFor(skin);
    String? known(Object? id, {required bool light}) =>
        id is String && skin.palette(id) != null && skin.palette(id)!.palette.isLight == light ? id : null;
    final palette = json['palette'] is String && skin.palette(json['palette'] as String) != null ? json['palette'] as String : base.palette;
    final overrides = json['overrides'];
    final rawAccents = overrides is Map ? overrides['accents'] : null;
    final rawKept = overrides is Map ? overrides['kept'] : null;
    Map<String, int> accentsOf(Object? raw) => {
          if (raw is Map)
            for (final e in raw.entries)
              if (e.key is String && DashTheme.accentModes.contains(e.key) && e.value is int) e.key as String: e.value as int,
        };
    final others = json['others'];
    return ThemeChoice(
      others: {
        if (others is Map)
          for (final e in others.entries)
            if (e.key is String && e.value is Map) e.key as String: Map<String, Object?>.from(e.value as Map),
      },
      theme: skin.id,
      palette: palette,
      day: known(json['day'], light: true) ?? base.day,
      night: known(json['night'], light: false) ?? base.night,
      accents: accentsOf(rawAccents),
      keptAccents: {
        if (rawKept is Map)
          for (final e in rawKept.entries)
            if (e.key is String && skin.palette(e.key as String) != null && accentsOf(e.value).isNotEmpty) e.key as String: accentsOf(e.value),
      },
    );
  }

  /// The stored choice, or the one the keys before themes describe (a
  /// palette name, its accents, the last light and dark names), or Classic's
  /// defaults with Light on screen, as a fresh install has always started.
  static ThemeChoice load() {
    final raw = PrefsService.getString(PrefsKeys.themeChoice, '');
    if (raw.isNotEmpty) {
      try {
        final c = fromJson(jsonDecode(raw));
        if (c != null) return c;
      } on FormatException {
        // Fall through to the old keys.
      }
    }
    return migrate();
  }

  static ThemeChoice migrate() {
    final classic = classicTheme;
    String? idOf(String name, {bool? light}) {
      for (final p in classic.palettes) {
        if (p.palette.name == name && (light == null || p.palette.isLight == light)) return p.id;
      }
      return null;
    }

    final legacyName = PrefsService.getString(PrefsKeys.theme, DashTheme.light.name);
    var day = idOf(PrefsService.getString(PrefsKeys.themeLastLight, ''), light: true) ?? classic.defaultDay!.id;
    var night = idOf(PrefsService.getString(PrefsKeys.themeLastDark, ''), light: false) ?? classic.defaultNight.id;
    final shown = idOf(legacyName) ?? (legacyName == 'Wild Mood' ? day : 'light');
    if (classic.palette(shown)!.palette.isLight) {
      day = shown;
    } else {
      night = shown;
    }
    final accents = <String, int>{};
    final raw = PrefsService.getString(PrefsKeys.customAccent, '');
    if (raw.isNotEmpty) {
      try {
        final json = jsonDecode(raw);
        if (json is Map) {
          for (final e in json.entries) {
            if (e.key is String && DashTheme.accentModes.contains(e.key) && e.value is int) accents[e.key as String] = e.value as int;
          }
        }
      } on FormatException {
        // Accents that cannot be read are dropped, as before.
      }
    }
    if (legacyName == 'Wild Mood') {
      return ThemeChoice(theme: classic.id, palette: shown, day: day, night: night)
          .switchTo('wild-mood').copyWith(accents: accents);
    }
    return ThemeChoice(theme: classic.id, palette: shown, day: day, night: night, accents: accents);
  }

  void save() => PrefsService.setString(PrefsKeys.themeChoice, jsonEncode(toJson()));

  /// The palette on screen with the rider's accents laid over it.
  DashTheme get shownPalette {
    var p = (skin.palette(palette) ?? skin.defaultNight).palette;
    for (final e in accents.entries) {
      p = p.withAccent(e.key, Color(e.value));
    }
    return p;
  }

  DashTheme? paletteFor(String? id) => id == null ? null : skin.palette(id)?.palette;

  /// The id in this theme of a palette, by its name.
  String? idOf(DashTheme p) {
    for (final s in skin.palettes) {
      if (s.palette.name == p.name) return s.id;
    }
    return null;
  }
}
