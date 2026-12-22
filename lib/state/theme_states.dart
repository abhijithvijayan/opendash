import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/catalog_format.dart';
import '../services/analytics_logger.dart';
import '../services/build_info.dart';
import '../services/prefs_service.dart';
import '../themes/engine/theme_api.dart';
import '../themes/registry.dart';
import 'active_theme.dart';
import 'catalog_state.dart';
import 'pack_inbox.dart';
import 'pack_registry.dart';
import 'pack_store.dart';
import 'ota_state.dart';
import 'riding_lockout.dart';
import 'theme_choice.dart';
import 'theme_offer.dart';
import 'theme_state.dart';
import 'theme_trial.dart';
import 'whats_new.dart';

/// What the catalogue says of one registered theme.
class ThemeState {
  const ThemeState({
    this.channel = 'stable',
    this.withdrawn = false,
    this.forNewer = false,
    this.message = '',
  });

  /// `stable` or `beta`; anything else is a channel this build does not
  /// know, which nobody may pick ([themeRefusalProvider]).
  final String channel;

  /// Taken off: nobody may pick it, and whoever has it is moved to Classic.
  final bool withdrawn;

  /// Its `minOpenDash` is above this build: taken off here as if withdrawn.
  /// That is how a theme is withdrawn from some builds only, and how both
  /// apps agree on what a build offers.
  final bool forNewer;

  /// Withdrawn, or for a newer OpenDash: whoever has it is moved to Classic.
  bool get takenOff => withdrawn || forNewer;

  /// What the rider is told when it is taken off; empty for the default.
  final String message;

  bool get beta => channel == 'beta';

  bool get channelKnown => channel == 'stable' || channel == 'beta';

  @override
  bool operator ==(Object other) =>
      other is ThemeState &&
      other.channel == channel &&
      other.withdrawn == withdrawn &&
      other.forNewer == forNewer &&
      other.message == message;
  @override
  int get hashCode => Object.hash(channel, withdrawn, forNewer, message);
  @override
  String toString() =>
      'ThemeState($channel${withdrawn ? ', withdrawn' : ''}${forNewer ? ', for a newer build' : ''}${message.isEmpty ? '' : ', "$message"'})';
}

/// Every registered theme's state, by id, from the catalogue in use. One the
/// catalogue leaves out is stable and not withdrawn; one it has on a channel
/// this build does not know keeps that channel and fails closed (a newer
/// channel is never taken for stable). A catalogue id this build has no
/// theme for is ignored. Classic is the fallback, so nothing the catalogue
/// says can take it away. One whose `minOpenDash` is above this build is
/// [ThemeState.forNewer], judged only once the build is known.
final themeStatesProvider = Provider<Map<String, ThemeState>>(
  (ref) => themeStatesFrom(
    ref.watch(catalogThemesProvider),
    build: BuildInfo.number,
  ),
);

/// [themeStatesProvider] from a catalogue's theme entries, for the boot path
/// too, before any provider exists. [build]: this OpenDash's, null when not
/// known.
Map<String, ThemeState> themeStatesFrom(
  List<Map<String, Object?>> themes, {
  required int? build,
}) {
  final byId = {for (final e in themes) e['id']: e};
  return {
    for (final t in themeRegistry)
      t.id: switch (byId[t.id]) {
        final e? when t.id != classicTheme.id => ThemeState(
          channel: channelOk(e)
              ? (isBeta(e) ? 'beta' : 'stable')
              : '${e['channel']}',
          withdrawn: e['withdrawn'] == true,
          forNewer:
              build != null &&
              e['minOpenDash'] is int &&
              (e['minOpenDash']! as int) > build,
          message: e['message'] is String ? e['message']! as String : '',
        ),
        _ => const ThemeState(),
      },
  };
}

/// Why [id] may not be picked now: `withdrawn`, `build` (for a newer
/// OpenDash), `channel` (a beta theme for a stable rider, or a channel this
/// build does not know), or null when it may. The rider's own theme is never
/// off their channel: leaving beta keeps it.
final themeRefusalProvider = Provider.family<String?, String>((ref, id) {
  final state = ref.watch(themeStatesProvider)[id];
  if (state == null) return null;
  if (state.withdrawn) return 'withdrawn';
  if (state.forNewer) return 'build';
  final onChannel =
      state.channelKnown && (!state.beta || ref.watch(betaChannelProvider));
  if (!onChannel && id != ref.watch(storedThemeIdProvider)) return 'channel';
  return null;
});

/// The registered themes the rider may pick, in registry order: not
/// withdrawn and on their channel, plus their own beta theme if they left
/// beta on it.
final selectableThemesProvider = Provider<List<DashSkin>>(
  (ref) => [
    for (final t in themeRegistry)
      if (ref.watch(themeRefusalProvider(t.id)) == null) t,
    ...ref.watch(installedThemesProvider),
  ],
);

/// Installed packs, as `PackRegistry` last changed them.
final installedThemesProvider =
    NotifierProvider<InstalledThemes, List<DashSkin>>(InstalledThemes.new);

class InstalledThemes extends Notifier<List<DashSkin>> {
  @override
  List<DashSkin> build() => List.unmodifiable(installedThemes);
  void changed() => state = List.unmodifiable(installedThemes);
}

/// A theme taken off whose dialog waits for the rider's OK, as it was when
/// taken off: its name and message are kept with it, so a restart into a
/// catalogue or a build that no longer has them still tells the same thing.
class WithdrawnNotice {
  const WithdrawnNotice({
    required this.theme,
    required this.name,
    this.message = '',
  });

  /// As kept under [PrefsKeys.themeWithdrawnPending]; null for nothing, or
  /// for nothing that reads.
  static WithdrawnNotice? fromPrefs() {
    final raw = PrefsService.getString(PrefsKeys.themeWithdrawnPending, '');
    if (raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map && json['theme'] is String && json['name'] is String) {
        return WithdrawnNotice(
          theme: json['theme']! as String,
          name: json['name']! as String,
          message: json['message'] is String ? json['message']! as String : '',
        );
      }
    } on FormatException {
      // Below.
    }
    return null;
  }

  final String theme;
  final String name;

  /// Empty for the default line.
  final String message;

  String toJson() =>
      jsonEncode({'theme': theme, 'name': name, 'message': message});

  @override
  bool operator ==(Object other) =>
      other is WithdrawnNotice &&
      other.theme == theme &&
      other.name == name &&
      other.message == message;
  @override
  int get hashCode => Object.hash(theme, name, message);
}

/// A theme the catalogue took off, moving its rider to Classic: at boot
/// ([atBoot]) or at the first moment the scooter is not moving, never on
/// the move. The state is the notice whose dialog waits for the rider's OK.
final themeWithdrawalProvider =
    NotifierProvider<ThemeWithdrawal, WithdrawnNotice?>(ThemeWithdrawal.new);

class ThemeWithdrawal extends Notifier<WithdrawnNotice?> {
  /// Before the container is built, so the first frame never draws a theme
  /// taken off. Goes by [bootCatalogThemes]: no signature can be checked
  /// here, so a kept copy counts only if it verified on an earlier run.
  static void atBoot({String? bundledJson, PackStore? store}) {
    final doc = bootCatalog(bundledJson: bundledJson);
    final id = ThemeChoice.load().theme;
    final state = themeStatesFrom(doc.themes, build: BuildInfo.number)[id];
    if (state?.takenOff ?? false) _withdraw(id, state!.message, at: 'boot');
    if (doc.withdrawnPacks.isEmpty) return;
    store ??= PackStore.atBoot();
    for (final (e, w) in _withdrawnIn(store, doc.withdrawnPacks)) {
      _setAside(store!, e.storedId, 'boot');
      if (e.storedId != ThemeChoice.load().theme) continue;
      if (PackRegistry.isGalleryThemeId(e.storedId)) {
        _backToClassic(e.storedId, e.name, w.message, at: 'boot');
      } else {
        _withdraw(e.storedId, w.message, at: 'boot', name: e.name);
      }
    }
  }

  /// The installed packs, not yet set aside, that [list] withdraws.
  static List<(StoredPack, CatalogWithdrawnPack)> _withdrawnIn(
    PackStore? store,
    List<CatalogWithdrawnPack> list,
  ) => [
    if (store != null && list.isNotEmpty)
      for (final e in store.index())
        if (!e.setAside)
          if (withdrawnMatch(
                list,
                sha256: e.sha256,
                storedId: withdrawalId(e.storedId),
                version: e.version,
              )
              case final w?)
            (e, w),
  ];

  /// Set aside as the after-update recheck does: kept on disk, not loaded.
  static void _setAside(PackStore store, String id, String at) {
    store.setAside(id, true);
    PackRegistry.drop(id);
    logEvent('theme', 'pack_withdrawn', {'id': logThemeId(id), 'at': at});
  }

  /// Stores Classic for a rider on [id], with Classic's own choices as they
  /// were kept, on the side of the day shown when [light] is known (as a
  /// Keep does); offers [id] again once it is back; raises its dialog with
  /// [message] unless this rider was told about [id] since they last picked
  /// it. The notice when it raised it.
  static WithdrawnNotice? _withdraw(
    String id,
    String message, {
    required String at,
    bool? light,
    String? name,
  }) {
    if (id == classicTheme.id) return null;
    var next = ThemeChoice.load().switchTo(classicTheme.id);
    final side = light == null ? null : (light ? next.day : next.night);
    if (side != null) next = next.copyWith(palette: side);
    next.save();
    List<String> list(String key) => PrefsService.getString(
      key,
      '',
    ).split(',').where((s) => s.isNotEmpty).toList();
    PrefsService.setString(
      PrefsKeys.themeSeen,
      (list(PrefsKeys.themeSeen)..remove(id)).join(','),
    );
    final shown = list(PrefsKeys.themeWithdrawnShown);
    final tell = !shown.contains(id);
    final notice = tell
        ? WithdrawnNotice(
            theme: id,
            name: name ?? themeById(id).name,
            message: message,
          )
        : null;
    if (notice != null) {
      PrefsService.setString(
        PrefsKeys.themeWithdrawnShown,
        [...shown, id].join(','),
      );
      PrefsService.setString(PrefsKeys.themeWithdrawnPending, notice.toJson());
    }
    logEvent('theme', 'withdrawn', {
      'theme': logThemeId(id),
      'at': at,
      'dialog': tell,
    });
    return notice;
  }

  /// A gallery theme that was withdrawn or set aside has no local copy, so
  /// the rider returns to Classic with the old choice saved.
  static WithdrawnNotice? _backToClassic(
    String id,
    String name,
    String why, {
    required String at,
  }) {
    final message =
        '${why.isEmpty ? '' : '$why '}Your dashboard is back on Classic.';
    return _withdraw(id, message, at: at, name: "$name's gallery theme");
  }

  bool _checkQueued = false;

  @override
  WithdrawnNotice? build() {
    ref.listen(themeStatesProvider, (_, _) => _queueCheck());
    ref.listen(storedThemeIdProvider, (_, _) => _queueCheck());
    ref.listen(ridingLockoutProvider, (_, _) => _queueCheck());
    ref.listen(catalogWithdrawnPacksProvider, (_, _) => _queueCheck());
    ref.listen(selectableThemesProvider, (_, _) => _queueCheck());
    // Providers may not change while this one builds.
    _queueCheck();
    return WithdrawnNotice.fromPrefs();
  }

  /// [_check] just after, never inside a listener: a dependency can be
  /// flushed by a widget's first watch of it during a build (the catalogue
  /// changed while nothing was watching, the first frame after an unlock),
  /// and a provider changed then is refused mid-build. Several changes in a
  /// row make one check; it reads the lockout as it is then.
  void _queueCheck() {
    if (_checkQueued) return;
    _checkQueued = true;
    scheduleMicrotask(() {
      _checkQueued = false;
      _check();
    });
  }

  void _check() {
    if (!ref.mounted) return;
    _clearIfBack();
    if (ref.read(ridingLockoutProvider)) return;
    final store = ref.read(packStoreProvider);
    for (final (e, w) in _withdrawnIn(
      store,
      ref.read(catalogWithdrawnPacksProvider),
    )) {
      setAsideNow(e.storedId, e.name, w.message);
      _setAside(store!, e.storedId, 'stop');
      ref.read(installedThemesProvider.notifier).changed();
    }
    final states = ref.read(themeStatesProvider);
    final trial = ref.read(themeTrialProvider);
    if (trial != null && (states[trial.to]?.takenOff ?? false)) {
      ref.read(themeTrialProvider.notifier).revert('withdrawn');
    }
    final id = ref.read(storedThemeIdProvider);
    final taken = states[id];
    if (taken == null || !taken.takenOff || id == classicTheme.id) return;
    if (ref.read(themeGuideProvider)?.theme == id) {
      ref.read(themeGuideProvider.notifier).close();
    }
    final notice = _withdraw(
      id,
      taken.message,
      at: 'stop',
      light: ref.read(themeProvider).isLight,
    );
    ref.read(storedThemeIdProvider.notifier).set(classicTheme.id);
    ref.read(themeProvider.notifier).show(ThemeChoice.load().shownPalette);
    ref.invalidate(dayNightStylesProvider);
    if (notice != null) state = notice;
  }

  /// An installed pack this build no longer passes, set aside at a stop:
  /// its rider goes to Classic and is told once, as for a theme taken off.
  /// A withdrawn gallery theme has no local fallback and returns to Classic.
  void setAsideNow(String id, String name, String message) {
    if (ref.read(themeTrialProvider)?.to == id) {
      ref.read(themeTrialProvider.notifier).revert('set_aside');
    }
    if (ref.read(storedThemeIdProvider) != id) return;
    if (PackRegistry.isGalleryThemeId(id)) {
      if (_backToClassic(id, name, message, at: 'recheck')
          case final notice?) {
        state = notice;
      }
      ref.read(storedThemeIdProvider.notifier).set(classicTheme.id);
      ref.read(themeProvider.notifier).show(ThemeChoice.load().shownPalette);
      ref.invalidate(dayNightStylesProvider);
      return;
    }
    final notice = _withdraw(
      id,
      message,
      at: 'recheck',
      light: ref.read(themeProvider).isLight,
      name: name,
    );
    ref.read(storedThemeIdProvider.notifier).set(classicTheme.id);
    ref.read(themeProvider.notifier).show(ThemeChoice.load().shownPalette);
    ref.invalidate(dayNightStylesProvider);
    if (notice != null) state = notice;
  }

  /// The theme of the waiting dialog may be picked again (back in the
  /// catalogue, or its pack passes again): the dialog would tell of
  /// something no longer so. The theme's offer says it is back instead.
  void _clearIfBack() {
    final notice = state;
    if (notice == null || !ref.read(selectableThemesProvider).any((t) => t.id == notice.theme)) return;
    PrefsService.remove(PrefsKeys.themeWithdrawnPending);
    logEvent('theme', 'withdrawn_back', {'theme': logThemeId(notice.theme)});
    state = null;
  }

  void ok() {
    final notice = state;
    if (notice == null) return;
    PrefsService.remove(PrefsKeys.themeWithdrawnPending);
    logEvent('theme', 'withdrawn_seen', {'theme': notice.theme});
    state = null;
  }
}

/// The "taken off" dialog would be up now: our home screen, unlocked,
/// proven stopped and calm. A ride hides it until the next stop. It shows
/// on its turn (`promptTurnProvider`).
final themeWithdrawnCardProvider = Provider<({String name, String message})?>((
  ref,
) {
  final notice = ref.watch(themeWithdrawalProvider);
  if (notice == null || !ref.watch(homeCalmProvider)) return null;
  return (
    name: notice.name,
    message: notice.message.isEmpty
        ? "It's being fixed. Your dashboard is back on Classic."
        : notice.message,
  );
});
