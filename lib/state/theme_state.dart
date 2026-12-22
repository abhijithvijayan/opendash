import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:material_ui/material_ui.dart' show TimeOfDay;

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/prefs_service.dart';
import '../theme/colors.dart';
import '../theme/dash_theme.dart';
import '../themes/engine/theme_api.dart' show DashSkin;
import '../themes/pack/pack_theme.dart';
import '../themes/registry.dart' show classicTheme, themeById;
import 'settings_state.dart';
import 'theme_choice.dart';
import 'active_theme.dart';
import 'ground.dart' show groundsRevisionProvider;
import 'rider_state.dart' show riderEpochProvider;
import 'screen_state.dart';
import 'toast_state.dart';
import 'safety_screen.dart';
import 'sun_times.dart';
import 'riding_lockout.dart';
import '../services/trusted_clock.dart';

/// Accent presets that read well on every built-in background.
const accentPresets = [
  Color(0xFF35D39E),
  Color(0xFF4CE0D2),
  Color(0xFF78AEFF),
  Color(0xFF6B5CE7),
  Color(0xFFD65CFF),
  Color(0xFFFF7A1A),
  Color(0xFFFF3B4E),
  Color(0xFFFFC53D),
];

/// The chosen theme, including any custom accents. Widgets should watch
/// [uiThemeProvider] instead, which eases between values.
final themeProvider = NotifierProvider<ThemeNotifier, DashTheme>(
  ThemeNotifier.new,
);

class ThemeNotifier extends Notifier<DashTheme> {
  @override
  DashTheme build() {
    // Follow the kept choice. A trial changes the active skin before it is
    // saved; listening to that skin makes keeping the trial read this
    // provider through a cycle. The saved id changes only when Keep commits.
    ref.listen(storedThemeIdProvider, (_, id) {
      final choice = ThemeChoice.load();
      if (id == choice.theme && choice.isAvailable) {
        show(choice.shownPalette);
      }
    });
    return themeFromPrefs();
  }

  /// The palette on screen, from the stored choice (migrated from the keys
  /// before themes on the first start), with any saved accents over it.
  static DashTheme themeFromPrefs() {
    final choice = ThemeChoice.load();
    if (PrefsService.getString(PrefsKeys.themeChoice, '').isEmpty) {
      choice.save();
    }
    return choice.shownPalette;
  }

  /// The palette of a theme just kept, already stored by the caller.
  void show(DashTheme palette) => state = palette;

  /// Switching palettes puts on the new one's own custom accents and keeps
  /// the old one's for its return. [toast] is off where something else on
  /// screen already says what changed.
  void setTheme(DashTheme theme, {bool toast = true}) {
    logSettingsChange('theme', state.name, theme.name);
    var stored = ThemeChoice.load();
    if (!stored.isAvailable) stored = stored.switchTo(classicTheme.id);
    final choice = stored.showPalette(stored.idOf(theme))..save();
    var shown = theme;
    for (final e in choice.accents.entries) {
      shown = shown.withAccent(e.key, Color(e.value));
    }
    state = shown;
    if (toast) {
      ref
          .read(toastProvider.notifier)
          .show('Style: ${styleName(ref.read(activeSkinProvider), theme)}');
    }
  }

  /// [label] is what the rider calls the mode: the DIY mode goes by its own
  /// name, which the rider typed, so the log keeps the mode's key.
  void setAccent(String mode, Color color, {String? label}) {
    logSettingsChange(
      'theme.accent.$mode',
      null,
      color.toARGB32().toRadixString(16),
    );
    state = state.withAccent(mode, color);
    _saveAccents();
    ref
        .read(toastProvider.notifier)
        .show('${label ?? mode} accent updated', logAs: '$mode accent updated');
  }

  /// Only the accents that differ from the palette are stored.
  void _saveAccents() {
    final choice = ThemeChoice.load();
    final base = choice.paletteFor(choice.idOf(state)) ?? DashTheme.dark;
    choice
        .copyWith(
          accents: {
            for (final mode in DashTheme.accentModes)
              if (state.accentNamed(mode) != base.accentNamed(mode))
                mode: state.accentNamed(mode).toARGB32(),
          },
        )
        .save();
  }

  DashTheme get _base {
    final choice = ThemeChoice.load();
    return choice.paletteFor(choice.idOf(state)) ?? DashTheme.dark;
  }

  /// Some accent of the style on screen is the rider's own.
  bool get customAccents => DashTheme.accentModes.any(
    (m) => state.accentNamed(m) != _base.accentNamed(m),
  );

  /// The style's own accents back, for every mode.
  void resetAccents() {
    logSettingsChange('theme.accent.reset', null, state.name);
    final base = _base;
    var next = state;
    for (final mode in DashTheme.accentModes) {
      next = next.withAccent(mode, base.accentNamed(mode));
    }
    state = next;
    _saveAccents();
    ref.read(toastProvider.notifier).show('Accents back to the theme colours');
  }

  /// True when the active theme is the untouched built-in.
  bool isBase(DashTheme builtIn) => state == builtIn;
}

/// What the rider calls [style] of [skin]. In a picture set it is the
/// picture it came with, not its palette: pictures may share one, which
/// the companion names by its colour ("Grey night"). The picture chosen
/// wins where several share it, and the side is added where the picture
/// has both ("Coast night").
String styleName(DashSkin skin, DashTheme style) {
  if (skin is! PackTheme || !skin.pictureSet) return style.name;
  final id = skin.palettes
      .where((p) => p.palette.name == style.name)
      .firstOrNull
      ?.id;
  if (id == null) return style.name;
  final choice = ThemeChoice.groundsFor(skin.id)['choice'];
  bool wears(String? background) {
    final pair = skin.backgroundPalettes[background];
    return pair != null && (pair.dark == id || pair.light == id);
  }

  final background = wears(choice is String ? choice : null)
      ? choice as String
      : skin.backgroundPalettes.keys.where(wears).firstOrNull;
  final name = skin.backgroundNames[background];
  if (background == null || name == null || name.isEmpty) return style.name;
  final pair = skin.backgroundPalettes[background]!;
  final bothSides = pair.dark != null && pair.light != null && pair.dark != pair.light;
  return bothSides ? '$name ${style.isLight ? 'day' : 'night'}' : name;
}

/// The rider's current palette, including a theme trial or a fallback to Classic.
/// The island uses this over other apps even when the dashboard behind them is charging.
final activePaletteProvider = Provider<DashTheme>((ref) {
  final skin = ref.watch(activeSkinProvider);
  final chosen = ref.watch(themeProvider);
  // A theme on trial by day shows its day palette: in a picture set, the
  // one of the picture this rider chose in it, which is held only under its
  // own palettes (the first picture otherwise, 2026-12-13).
  if (!skin.palettes.any((p) => p.palette.name == chosen.name)) {
    if (skin is PackTheme && skin.pictureSet) {
      ref.watch(groundsRevisionProvider);
      ref.watch(riderEpochProvider);
      final pair = skin.backgroundPalettes[ThemeChoice.groundsFor(skin.id)['choice']];
      final id = chosen.isLight ? pair?.light ?? pair?.dark : pair?.dark ?? pair?.light;
      if (id != null) {
        if (skin.palette(id) case final p?) return p.palette;
      }
    }
    return ((chosen.isLight ? skin.defaultDay : null) ?? skin.defaultNight)
        .palette;
  }
  return chosen;
});

/// Android's keyboard follows the dash's light or dark look, as under the
/// stock dashboard. Kept alive from the app's root.
final keyboardThemeProvider = Provider<void>((ref) {
  ref.listen(activePaletteProvider.select((p) => !p.isLight), (_, dark) {
    ref
        .read(platformServiceProvider)
        .sendKeyboardTheme(dark: dark)
        .catchError((Object _) => false);
  }, fireImmediately: true);
});

/// The palette on screen: the rider's, on the charging screen too. It was
/// once always dark while charging ("a plugged-in scooter sits for hours,
/// often at night"); Auto already turns dark at sunset, and stock's
/// charging screen follows the rider's mood, so Light now means light
/// (2026-12-07).
final shownThemeProvider = Provider<DashTheme>((ref) {
  // A theme may give the lock screen one of its own palettes, for both
  // appearances or one for each (`LockStyle.paletteFor`).
  final active = ref.watch(activePaletteProvider);
  final lockPalette = ref.watch(
    activeSkinProvider.select((t) {
      final id = t.host.lock.paletteFor(light: active.isLight);
      return id == null ? null : t.palette(id)?.palette;
    }),
  );
  if (lockPalette != null &&
      ref.watch(screenStateProvider) == ScreenState.locked) {
    return lockPalette;
  }
  return active;
});

final uiThemeProvider = NotifierProvider<UiThemeNotifier, DashTheme>(
  UiThemeNotifier.new,
);

/// Eases every colour toward [themeProvider] over 500ms on a 16ms timer,
/// so painters that cannot animate a whole palette still transition.
class UiThemeNotifier extends Notifier<DashTheme> {
  static const duration = Duration(milliseconds: 500);
  static const step = Duration(milliseconds: 16);
  Timer? _timer;

  @override
  DashTheme build() {
    ref.onDispose(() => _timer?.cancel());
    ref.listen(shownThemeProvider, (_, target) => _animateTo(target));
    final initial = ref.read(shownThemeProvider);
    DashColors.current = initial;
    return initial;
  }

  void _animateTo(DashTheme target) {
    _timer?.cancel();
    // Static token readers snap to the target when the tree rebuilds; only
    // widgets watching this provider ease between palettes.
    DashColors.current = target;
    final from = state;
    var ticks = 0;
    // Counting ticks rather than reading the wall clock keeps the easing
    // deterministic under fake timers in tests.
    _timer = Timer.periodic(step, (t) {
      ticks++;
      final x = (ticks * step.inMilliseconds / duration.inMilliseconds).clamp(
        0.0,
        1.0,
      );
      final eased = 1 - (1 - x) * (1 - x);
      state = x >= 1 ? target : DashTheme.lerp(from, target, eased);
      if (x >= 1) {
        t.cancel();
        _timer = null;
      }
    });
  }
}

/// The style the dash wears by day (a light one) and by night (a dark
/// one). Auto theme switches between the two; the rider picks either at
/// any time, and one picked for the other half of the day waits for its
/// turn. A style put on screen any other way (by hand with auto theme
/// off, or from the dev panel) becomes its side's choice, as before.
final dayNightStylesProvider =
    NotifierProvider<DayNightStyles, ({DashTheme day, DashTheme night})>(
      DayNightStyles.new,
    );

class DayNightStyles extends Notifier<({DashTheme day, DashTheme night})> {
  @override
  ({DashTheme day, DashTheme night}) build() {
    final current = ref.read(themeProvider);
    final choice = ThemeChoice.load();
    var night =
        choice.paletteFor(choice.night) ??
        (choice.isAvailable
            ? choice.skin.defaultNight.palette
            : classicTheme.defaultNight.palette);
    // A theme with no light palette has no day: it stays as it is.
    var day =
        choice.paletteFor(choice.day) ??
        (choice.isAvailable
            ? choice.skin.defaultDay?.palette
            : classicTheme.defaultDay?.palette) ??
        night;
    if (current.isLight) {
      day = current;
    } else {
      night = current;
    }
    if (choice.isAvailable) {
      if (_oneSide(choice.skin) case final one?) day = night = one;
    }
    if (choice.isAvailable) _store(day: day, night: night);
    ref.listen(themeProvider, (_, t) => _remember(t));
    ref.listen(activeSkinProvider, (_, skin) => _restoreSavedTheme(skin));
    ref.listen(
      storedThemeIdProvider,
      (_, id) => _restoreSavedTheme(themeById(id)),
    );
    return (day: day, night: night);
  }

  void _restoreSavedTheme(DashSkin skin) {
    final choice = ThemeChoice.load();
    if (skin.id != choice.theme || !choice.isAvailable) return;
    var night = choice.paletteFor(choice.night) ?? skin.defaultNight.palette;
    var day =
        choice.paletteFor(choice.day) ?? skin.defaultDay?.palette ?? night;
    if (_oneSide(skin) case final one?) day = night = one;
    state = (day: day, night: night);
    ref.read(themeProvider.notifier).show(choice.shownPalette);
  }

  /// The one palette of the picture chosen in [skin], where that picture
  /// has one side (a night sky): it is the day style and the night style,
  /// whatever a saved choice holds for the day.
  static DashTheme? _oneSide(DashSkin skin) {
    if (skin is! PackTheme || !skin.pictureSet) return null;
    final pair = skin.backgroundPalettes[ThemeChoice.groundsFor(skin.id)['choice']] ??
        skin.backgroundPalettes.values.first;
    if (pair.dark != null && pair.light != null) return null;
    final id = pair.dark ?? pair.light;
    return id == null ? null : skin.palette(id)?.palette;
  }

  static void _store({DashTheme? day, DashTheme? night}) {
    final choice = ThemeChoice.load();
    if (!choice.isAvailable) return;
    choice
        .copyWith(
          day: day == null ? null : choice.idOf(day),
          night: night == null ? null : choice.idOf(night),
        )
        .save();
  }

  void _remember(DashTheme t) {
    if (t.isLight) {
      _store(day: t);
      state = (day: t, night: state.night);
    } else {
      _store(night: t);
      state = (day: state.day, night: t);
    }
  }

  /// The day style. On screen at once if it is day on the dash now;
  /// otherwise kept for the next switch to day.
  void setDay(DashTheme t) => _set(t, light: true);

  void setNight(DashTheme t) => _set(t, light: false);

  void _set(DashTheme t, {required bool light}) {
    if (t.isLight != light) return;
    final previewing = ref.read(stylePreviewProvider);
    ref.read(stylePreviewProvider.notifier).cancel();
    // While a style is previewed, the dash's own half of the day is the
    // other side.
    final shownLight = previewing != null
        ? !previewing.light
        : ref.read(themeProvider).isLight;
    if (shownLight == light) {
      ref.read(themeProvider.notifier).setTheme(t);
      return;
    }
    logSettingsChange(
      light ? 'theme.day' : 'theme.night',
      (light ? state.day : state.night).name,
      t.name,
    );
    _remember(t);
    if (!ref.read(autoDarkModeProvider).enabled) {
      // Light or Dark by hand: a style of the other side is a switch to it.
      ref.read(themeProvider.notifier).setTheme(t);
      return;
    }
    // Auto: the style is kept for its half of the day and shown for
    // [previewFor], so the pick is seen, not only saved for later. The
    // preview bar names it and counts down, so no toast.
    ref.read(themeProvider.notifier).setTheme(t, toast: false);
    logEvent('theme', 'style_preview', {'style': t.name, 'light': light});
    ref.read(stylePreviewProvider.notifier).start(t, light: light);
  }

  /// A picture set's palettes, put on with its picture: both kept for
  /// their sides, the one for the dash's side now on screen.
  void wear({DashTheme? day, DashTheme? night}) {
    final previewing = ref.read(stylePreviewProvider);
    ref.read(stylePreviewProvider.notifier).cancel();
    if (day == null || night == null) {
      final one = day ?? night;
      if (one == null) return;
      // A picture with one side (a night sky) wears it day and night: both
      // halves hold it, so auto theme has nothing to switch to.
      _store(day: one, night: one);
      state = (day: one, night: one);
      ref.read(themeProvider.notifier).setTheme(one, toast: false);
      return;
    }
    // After a picture with one side the style on screen says nothing of the
    // half of the day: auto theme's own decision does.
    final light = previewing != null
        ? !previewing.light
        : state.day == state.night && ref.read(autoDarkModeProvider).enabled
        ? ref.read(autoThemeProvider)
        : ref.read(themeProvider).isLight;
    _remember(light ? night : day);
    ref.read(themeProvider.notifier).setTheme(light ? day : night, toast: false);
  }

  /// How long a style of the other half of the day stays on screen after
  /// it is picked with auto theme on.
  static const previewFor = Duration(seconds: StylePreviewNotifier.length);

  /// Light, dark or auto: the one switch for how the dash looks
  /// ([appearanceProvider]). Light and dark switch auto theme off and put
  /// that side's style on screen; auto switches it on and lets the
  /// schedule decide at once.
  void setAppearance(Appearance a, {required String source}) {
    ref.read(stylePreviewProvider.notifier).cancel();
    final from = ref.read(appearanceProvider);
    final autoDark = ref.read(autoDarkModeProvider.notifier);
    if (a == Appearance.auto) {
      // Quiet: "Appearance: Auto" below says it.
      ref.read(autoThemeProvider.notifier).quietly(() {
        if (!ref.read(autoDarkModeProvider).enabled) {
          autoDark.setMode(AutoThemeMode.timeBased, toast: false);
        }
        ref.read(autoThemeProvider.notifier).reassert();
      });
    } else {
      final light = a == Appearance.light;
      if (light && state.day == state.night) {
        // In a picture set it is the picture that has one side.
        final skin = ref.read(activeSkinProvider);
        final picture = skin is PackTheme && skin.pictureSet
            ? skin.backgroundNames[ThemeChoice.groundsFor(skin.id)['choice']]
            : null;
        ref
            .read(toastProvider.notifier)
            .show('${picture == null || picture.isEmpty ? skin.name : picture} has no light style');
        return;
      }
      if (ref.read(autoDarkModeProvider).enabled) {
        autoDark.setMode(AutoThemeMode.off, toast: false);
      }
      ref
          .read(themeProvider.notifier)
          .setTheme(light ? state.day : state.night, toast: false);
    }
    logSettingsChange('appearance', from.name, a.name);
    logEvent('theme', 'appearance', {'to': a.name, 'source': source});
    ref.read(vehicleProvider.notifier).saveThemeToProfile(switch (a) {
      Appearance.light => 0,
      Appearance.dark => 1,
      Appearance.auto => 2,
    });
    ref.read(toastProvider.notifier).show('Appearance: ${a.label}');
  }
}

/// A style of the other half of the day on screen after the rider picks
/// it with Appearance on Auto, before Auto puts its own side back.
class StylePreview {
  const StylePreview({
    required this.style,
    required this.light,
    required this.secondsLeft,
    this.run = 0,
  });
  final DashTheme style;

  /// Which pick this is: a pick again starts a new count.
  final int run;

  /// Whether [style] is a light one: what comes back is the other side.
  final bool light;
  final int secondsLeft;

  String get returning => light ? 'Dark' : 'Light';
}

final stylePreviewProvider =
    NotifierProvider<StylePreviewNotifier, StylePreview?>(
      StylePreviewNotifier.new,
    );

/// Counts a style preview down a second at a time, then lets Auto put its
/// side back. Moving, locking or a safety screen ends it at once: a light
/// panel at night is not ridden with.
class StylePreviewNotifier extends Notifier<StylePreview?> {
  static const length = 15;
  Timer? _tick;
  int _run = 0;

  @override
  StylePreview? build() {
    ref.onDispose(() => _tick?.cancel());
    ref.listen(vehicleProvider.select((v) => v.provenStopped), (_, stopped) {
      if (!stopped) end('moving');
    });
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      if (locked) end('locked');
    });
    ref.listen(safetyScreenProvider.select((s) => s.screen), (_, s) {
      if (s != null) end('safety_screen');
    });
    return null;
  }

  void start(DashTheme style, {required bool light}) {
    _tick?.cancel();
    state = StylePreview(
      style: style,
      light: light,
      secondsLeft: length,
      run: ++_run,
    );
    _arm();
  }

  // One-shot timers, a second at a time: no periodic timer outlives it.
  void _arm() {
    _tick = Timer(const Duration(seconds: 1), () {
      final s = state;
      if (s == null) return;
      if (s.secondsLeft <= 1) {
        end('timeout');
      } else {
        state = StylePreview(
          style: s.style,
          light: s.light,
          secondsLeft: s.secondsLeft - 1,
          run: s.run,
        );
        _arm();
      }
    });
  }

  /// Stops the count without touching the theme: the caller puts the
  /// next one on screen.
  void cancel() {
    _tick?.cancel();
    _tick = null;
    state = null;
  }

  /// Auto's side back on screen, quietly: the bar already said it.
  void end(String reason) {
    final s = state;
    if (s == null) return;
    cancel();
    logEvent('theme', 'style_preview_end', {
      'style': s.style.name,
      'reason': reason,
      'seconds_left': s.secondsLeft,
    });
    if (ref.mounted) ref.read(autoThemeProvider.notifier).reassert(quiet: true);
  }
}

enum Appearance {
  light('Light'),
  dark('Dark'),
  auto('Auto');

  const Appearance(this.label);
  final String label;
}

/// How the dash looks: auto while auto theme is on, otherwise whichever
/// side the style on screen is.
final appearanceProvider = Provider<Appearance>((ref) {
  if (ref.watch(autoDarkModeProvider).enabled) return Appearance.auto;
  return ref.watch(themeProvider.select((t) => t.isLight))
      ? Appearance.light
      : Appearance.dark;
});

final autoThemeProvider = NotifierProvider<AutoThemeScheduler, bool>(
  AutoThemeScheduler.new,
);

/// Switches to the rider's day style during the auto dark mode's light
/// hours (or when the ambient sensor reads bright) and to their night style
/// otherwise ([dayNightStylesProvider]).
/// Re-evaluates on every vehicle clock tick, on every ambient reading and
/// whenever the schedule changes, but switches the theme only when its
/// decision changes: a theme the rider picks holds until the next sunrise
/// or sunset, as automatic appearance does on phones. A change to the auto
/// setting itself applies at once. State is "currently light".
class AutoThemeScheduler extends Notifier<bool> {
  bool? _decided;

  /// When the saved decision was made, until the first evaluation after a
  /// start has checked it: a sunrise or sunset that passed while the
  /// scooter was off makes it stale.
  DateTime? _decidedAt;

  /// Test hook so time-based evaluation doesn't depend on the
  /// wall clock. Pin a specific moment and the suite stays deterministic.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @override
  bool build() {
    // Built now, so a style the rider puts on screen before the first
    // switch is already remembered as its side's.
    ref.read(dayNightStylesProvider);
    final saved = PrefsService.getString(
      PrefsKeys.autoThemeDecision,
      '',
    ).split('|');
    final savedAt = saved.length == 2 ? int.tryParse(saved[1]) : null;
    if (savedAt != null && (saved[0] == 'light' || saved[0] == 'dark')) {
      _decided = saved[0] == 'light';
      _decidedAt = DateTime.fromMillisecondsSinceEpoch(savedAt);
    }
    ref.listen(autoDarkModeProvider, (_, _) => _evaluate(force: true));
    ref.listen(sunTimesProvider, (_, _) => _evaluate());
    ref.listen(vehicleProvider.select((v) => v.time), (_, _) => _evaluate());
    ref.listen(
      vehicleProvider.select((v) => v.ambientReading),
      (_, _) => _evaluate(),
    );
    ref.listen(vehicleProvider.select(_motorOn), (_, _) => _release());
    ref.listen(ridingLockoutProvider, (_, _) => _release());
    // Once at start: otherwise a boot at night shows Light until the
    // minute turns over.
    Future.microtask(() {
      if (ref.mounted) _evaluate();
    });
    return false;
  }

  /// When the light half of the day starts and ends: the scooter's
  /// sunrise and sunset while [AutoDarkMode.followSun] (06:00 and 18:00
  /// until it reports them, as stock), otherwise the rider's times.
  static ({TimeOfDay light, TimeOfDay dark}) bounds(
    AutoDarkMode mode,
    SunTimes sun,
  ) {
    if (!mode.followSun) return (light: mode.lightAfter, dark: mode.darkAfter);
    TimeOfDay at(DateTime? t, int fallbackHour) => t == null
        ? TimeOfDay(hour: fallbackHour, minute: 0)
        : TimeOfDay(hour: t.hour, minute: t.minute);
    return (
      light: at(sun.known ? sun.sunrise : null, SunTimes.fallbackSunriseHour),
      dark: at(sun.known ? sun.sunset : null, SunTimes.fallbackSunsetHour),
    );
  }

  ({TimeOfDay light, TimeOfDay dark}) _bounds(AutoDarkMode mode) =>
      bounds(mode, ref.read(sunTimesProvider));

  static bool isLightHours(
    TimeOfDay now,
    ({TimeOfDay light, TimeOfDay dark}) b,
  ) {
    final n = now.hour * 60 + now.minute;
    final light = b.light.hour * 60 + b.light.minute;
    final dark = b.dark.hour * 60 + b.dark.minute;
    return light <= dark ? (n >= light && n < dark) : (n >= light || n < dark);
  }

  void _evaluate({bool force = false}) {
    if (force) {
      _decided = null;
      final was = _byRider;
      _byRider = true;
      try {
        return _evaluate();
      } finally {
        _byRider = was;
      }
    }
    final mode = ref.read(autoDarkModeProvider);
    if (mode.mode == AutoThemeMode.off) return;
    // The sensor mode goes by the light reading only on a scooter whose
    // sensor has proven itself (`VehicleData.ambientReading`). On a Gen 1
    // on 4.6.14 the value is the screen brightness echoed back: it once
    // fell 60 to 34 with the dusk dimming, never crossed the
    // dark threshold, and the dash was still Light 20 minutes after
    // sunset. Without a reading the schedule decides.
    final light = mode.mode == AutoThemeMode.ambientSensor
        ? ref.read(vehicleProvider).ambientReading
        : null;
    if (light != null) {
      evaluateAmbient(light);
      return;
    }
    // A clock that cannot be right (cold boot, no network: 19:17 on a
    // 2024 date in the middle of the afternoon) decides nothing; the theme stays
    // as it was. The clock string changes when the time arrives, which
    // brings the evaluation back here.
    if (!TrustedClock.trusted) return;
    final t = clock();
    final since = _decidedAt;
    if (since != null) {
      _decidedAt = null;
      if (switchedBetween(since, t, _bounds(mode))) _decided = null;
    }
    _apply(
      isLightHours(TimeOfDay(hour: t.hour, minute: t.minute), _bounds(mode)),
    );
  }

  /// Puts the current half of the day's style back on screen, whatever the
  /// last decision was: after a style preview, or when auto is switched on.
  /// [quiet] when something else on screen already says what changed.
  void reassert({bool quiet = false}) {
    if (quiet) return quietly(reassert);
    final before = _decided;
    _evaluate(force: true);
    // Nothing to decide by (a clock that cannot be right): the last
    // decision stands, and its style goes back on.
    if (_decided == null &&
        before != null &&
        ref.read(autoDarkModeProvider).enabled) {
      _byRider = true;
      try {
        _apply(before);
      } finally {
        _byRider = false;
      }
    }
  }

  /// Runs [f] with no "Style:" toast from a switch it causes.
  void quietly(void Function() f) {
    final was = _quiet;
    _quiet = true;
    try {
      f();
    } finally {
      _quiet = was;
    }
  }

  bool _quiet = false;

  /// Whether a light or dark switch time of [mode] falls after [from] and
  /// no later than [to].
  static bool switchedBetween(
    DateTime from,
    DateTime to,
    ({TimeOfDay light, TimeOfDay dark}) bounds,
  ) {
    if (!to.isAfter(from)) return false;
    if (to.difference(from) >= const Duration(days: 1)) return true;
    for (final b in [bounds.light, bounds.dark]) {
      var at = DateTime(from.year, from.month, from.day, b.hour, b.minute);
      if (!at.isAfter(from)) at = at.add(const Duration(days: 1));
      if (!at.isAfter(to)) return true;
    }
    return false;
  }

  /// Time-based pass. Public for tests and the dev panel.
  void evaluate(TimeOfDay now) {
    final mode = ref.read(autoDarkModeProvider);
    if (mode.mode != AutoThemeMode.timeBased) return;
    _apply(isLightHours(now, _bounds(mode)));
  }

  /// Ambient pass with hysteresis: bright above the light threshold, dark
  /// below the dark threshold, unchanged in between.
  void evaluateAmbient(int ambient) {
    final mode = ref.read(autoDarkModeProvider);
    if (mode.mode != AutoThemeMode.ambientSensor ||
        ref.read(vehicleProvider).ambientReading == null) {
      return;
    }
    final String decision;
    if (ambient > mode.ambientLightThreshold) {
      decision = 'light';
      _apply(true);
    } else if (ambient < mode.ambientDarkThreshold) {
      decision = 'dark';
      _apply(false);
    } else {
      decision = 'hysteresis';
    }
    // Diagnostic: the ambient sensor on this hardware was observed reporting
    // 100 in dim indoor conditions. Log the value + thresholds
    // + decision so we can verify what's actually triggering theme flips.
    logEvent('safety', 'auto_theme_eval', {
      'ambient': ambient,
      'light_threshold': mode.ambientLightThreshold,
      'dark_threshold': mode.ambientDarkThreshold,
      'decision': decision,
    });
  }

  /// A switch the rider asked for (a change to the auto setting, the end of
  /// a preview) is not held for the ride.
  bool _byRider = false;
  bool _held = false;

  static bool _motorOn(VehicleData v) =>
      v.vehicleState.motorOn || v.reverse || v.parkAssist;
  bool get _rideHold =>
      _motorOn(ref.read(vehicleProvider)) || ref.read(ridingLockoutProvider);

  void _release() {
    if (!_held || _rideHold) return;
    _held = false;
    _evaluate();
  }

  void _apply(bool light) {
    // Stock never changes the theme with the motor on, in reverse or in
    // park assist; the next stop brings the switch.
    if (!_byRider && _decided != light && _rideHold) {
      if (!_held) {
        logEvent('theme', 'auto_switch_held', {'to': light ? 'light' : 'dark'});
      }
      _held = true;
      return;
    }
    state = light;
    if (_decided == light) return;
    _decided = light;
    PrefsService.setString(
      PrefsKeys.autoThemeDecision,
      '${light ? 'light' : 'dark'}|${clock().millisecondsSinceEpoch}',
    );
    final current = ref.read(themeProvider);
    final styles = ref.read(dayNightStylesProvider);
    // A theme without a light palette does not switch by time of day.
    if (styles.day == styles.night) return;
    if (light && !current.isLight) {
      ref.read(themeProvider.notifier).setTheme(styles.day, toast: !_quiet);
    } else if (!light && current.isLight) {
      ref.read(themeProvider.notifier).setTheme(styles.night, toast: !_quiet);
    }
  }
}

/// Ambient 0 (dark) reads at 30 so the cluster stays legible; 100 (sun)
/// is full brightness.
int autoScreenBrightness(int ambient) =>
    (ambient * 0.7 + 30).round().clamp(30, 100);

/// Quick-adjust presets for the control panel's brightness button.
const brightnessPresets = [30, 60, 100];

/// Low / Medium / High for the presets; anything else shows as a percent.
String brightnessLabel(int level) => switch (level) {
  30 => 'Low',
  60 => 'Medium',
  100 => 'High',
  _ => '$level%',
};

int nextBrightnessPreset(int current) {
  for (final p in brightnessPresets) {
    if (p > current) return p;
  }
  return brightnessPresets.first;
}
