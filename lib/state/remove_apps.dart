import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';
import 'apps_sheet_state.dart';
import 'apps_state.dart';
import 'outside_apps.dart';
import 'prompt_surface.dart';
import 'recent_apps.dart';
import 'riding_lockout.dart';
import 'toast_state.dart';

/// Whether Apps may offer to remove [app]: never OpenDash or its helper,
/// the scooter's software, Android's own (system or preinstalled)
/// apps, the keyboard [ime] or the HOME [launcher], nor a catalogue entry
/// [entry] that is part of the system.
bool removable(InstalledApp app, {CatalogApp? entry, String? ime, String? launcher}) {
  if (app.system || isStockPackage(app.package)) return false;
  if (neverClose(app.package, front: null, ime: ime, launcher: launcher, catalog: const [])) return false;
  if (entry != null && (entry.systemApp || entry.id == CatalogApp.stockDashboardId)) return false;
  return true;
}

/// One app to take through Android's uninstall dialog: [warned] when the
/// catalogue warns about it.
@immutable
class RemoveTarget {
  const RemoveTarget(this.app, {this.warned, this.entry});
  RemoveTarget.warned(WarnedApp w) : this(w.app, warned: w);
  final InstalledApp app;
  final WarnedApp? warned;
  final CatalogApp? entry;
  String get package => app.package;
}

/// Where a walk through the selected apps is: app [at] of [total] while
/// [running], what came of those done, and why it [stopped] early.
@immutable
class RemoveWalk {
  const RemoveWalk({required this.total, this.at = 0, this.removed = 0, this.cancelled = 0, this.running = true, this.stopped});
  final int total;
  final int at;
  final int removed;
  final int cancelled;
  final bool running;
  final String? stopped;

  RemoveWalk copyWith({int? at, int? removed, int? cancelled, bool? running, String? stopped}) => RemoveWalk(
        total: total,
        at: at ?? this.at,
        removed: removed ?? this.removed,
        cancelled: cancelled ?? this.cancelled,
        running: running ?? this.running,
        stopped: stopped ?? this.stopped,
      );
}

/// The review of the apps OpenDash warns about: [open], the packages the
/// rider ticked ([selected], none to start with) and the [walk] under way
/// or last finished.
@immutable
class RemoveReview {
  const RemoveReview({this.open = false, this.selected = const {}, this.walk});
  final bool open;
  final Set<String> selected;
  final RemoveWalk? walk;
  bool get walking => walk?.running ?? false;
}

enum RemoveOutcome { removed, cancelled, timeout, stopped }


final removeAppsProvider = NotifierProvider<RemoveApps, RemoveReview>(RemoveApps.new);

/// Removing apps, only ever through Android's own uninstall dialog: one at
/// a time, each answered (removed or cancelled) before the next opens. At
/// a proven stop and unlocked; riding, locking or closing Apps stops it.
/// Nothing here starts by itself.
class RemoveApps extends Notifier<RemoveReview> {
  bool _stop = false;
  bool _away = false;
  bool _waiting = false;
  bool _handOver = false;

  @override
  RemoveReview build() {
    ref.listen(ridingLockoutProvider, (_, riding) {
      if (riding) _end('riding');
    });
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      if (locked) _end('locked');
    });
    ref.listen(appLauncherOpenProvider, (was, open) {
      if (open && was != true) {
        // A sheet handed over from another app keeps its review.
        if (_handOver) {
          _handOver = false;
        } else if (!state.walking) {
          state = const RemoveReview();
        }
      } else if (!open && was == true && ref.read(overlaySheetProvider) == null) {
        _end('closed');
      }
    });
    ref.listen(ownScreenVisibleProvider, (_, shown) {
      if (!shown && _waiting) _away = true;
    });
    return const RemoveReview();
  }

  /// The sheet over another app went, other than to the dashboard.
  void overlayGone() {
    if (!_handOver) _end('closed');
  }

  void _end(String reason) {
    if (state.walking) _stop = true;
    if (state.open || state.selected.isNotEmpty) state = RemoveReview(walk: state.walk);
  }

  String? _refusal() {
    if (ref.read(ridingLockoutProvider)) return 'riding';
    if (ref.read(vehicleProvider).locked) return 'locked';
    return null;
  }

  /// The apps OpenDash warns about that Android can remove.
  List<WarnedApp> get listed {
    final read = ref.read(recentAppsProvider.notifier).lastRead;
    return [
      for (final w in ref.read(outsideAppsProvider).warned)
        if (removable(w.app, ime: read?.ime, launcher: read?.launcher)) w,
    ];
  }

  /// [focus]: a flagged id (a notice's Review button), whose apps start
  /// ticked; nothing is removed until the rider presses Remove and answers
  /// Android's dialog for each.
  void openReview({String? focus}) {
    uiTap('apps-remove-review', {'focus': ?focus});
    final refused = _refusal();
    if (refused != null) {
      logEvent('apps', 'remove_refused', {'reason': refused});
      return;
    }
    state = RemoveReview(open: true, selected: {
      if (focus != null)
        for (final w in listed)
          if (w.id == focus) w.app.package,
    });
    logEvent('apps', 'remove_review', {'count': ref.read(outsideAppsProvider).warned.length, 'focus': ?focus});
  }

  void closeReview() {
    if (state.walking) return;
    state = const RemoveReview();
  }

  void toggle(String package) {
    if (state.walking || !listed.any((w) => w.app.package == package)) return;
    final selected = {...state.selected};
    if (!selected.remove(package)) selected.add(package);
    state = RemoveReview(open: state.open, selected: selected, walk: state.walk);
  }

  /// Ticks every app not kept; one the rider kept is ticked only by hand.
  void selectAll() {
    if (state.walking) return;
    final kept = ref.read(keptAppsProvider.notifier);
    state = RemoveReview(
      open: state.open,
      selected: {...state.selected, for (final w in listed) if (!kept.kept(w)) w.app.package},
      walk: state.walk,
    );
  }

  /// The rider keeps [w]: it stays marked, and is not asked about again
  /// until the catalogue says something new about it.
  void keep(WarnedApp w) {
    if (state.walking) return;
    uiTap('apps-remove-keep', {'id': w.id});
    ref.read(keptAppsProvider.notifier).keep(w);
    state = RemoveReview(open: state.open, selected: {...state.selected}..remove(w.app.package), walk: state.walk);
  }

  /// Stops after the app whose dialog is open now.
  void stop() {
    if (!state.walking) return;
    uiTap('apps-remove-stop');
    _stop = true;
  }

  /// Over another app the dashboard takes the walk: Android's dialogs come
  /// up over it (spec §8.3).
  void handOverSelected() {
    _handOver = true;
    ref.read(appsSheetActionsProvider).toDash(then: SheetHandOver.removeSelected);
  }

  void handOverOne(String package) {
    _handOver = true;
    ref.read(appsSheetActionsProvider).toDash(then: SheetHandOver.removeApp, id: package);
  }

  Future<void> removeSelected() {
    final targets = [
      for (final w in listed)
        if (state.selected.contains(w.app.package)) RemoveTarget.warned(w),
    ];
    return _walk(targets);
  }

  /// [package] alone, flagged or not.
  Future<void> removeOne(String package) {
    final warned = ref.read(outsideAppsProvider).warned.where((w) => w.app.package == package).firstOrNull;
    if (warned != null) return _walk([RemoveTarget.warned(warned)]);
    final app = ref.read(outsideAppsProvider.notifier).installed.where((a) => a.package == package).firstOrNull;
    if (app == null) return Future.value();
    return _walk([RemoveTarget(app, entry: appCatalog.where((a) => a.package == package).firstOrNull)]);
  }

  Future<void> _walk(List<RemoveTarget> asked) async {
    if (state.walking || asked.isEmpty) return;
    final refused = _refusal();
    if (refused != null) {
      logEvent('apps', 'remove_refused', {'reason': refused});
      if (ref.read(promptSurfaceVisibleProvider)) {
        ref.read(toastProvider.notifier).show(refused == 'riding' ? 'Stop to remove apps' : 'Unlock to remove apps', type: ToastType.warning);
      }
      return;
    }
    final platform = ref.read(platformServiceProvider);
    RecentRead? read;
    try {
      read = await platform.recentApps();
    } catch (_) {}
    if (!ref.mounted) return;
    read ??= ref.read(recentAppsProvider.notifier).lastRead;
    final targets = [
      for (final t in asked)
        if (removable(t.app, entry: t.entry, ime: read?.ime, launcher: read?.launcher)) t,
    ];
    if (targets.isEmpty) return;
    _stop = false;
    var walk = RemoveWalk(total: targets.length);
    state = RemoveReview(open: state.open, selected: state.selected, walk: walk);
    final done = <String>{};
    String? stopped;
    for (final (i, t) in targets.indexed) {
      if (_stop) {
        stopped = 'stopped';
        break;
      }
      final why = _refusal();
      if (why != null) {
        stopped = why;
        break;
      }
      walk = walk.copyWith(at: i + 1);
      _publish(walk);
      _away = false;
      _waiting = true;
      final opened = await ref.read(appManagerProvider.notifier).requestRemoval(t.package);
      if (!ref.mounted) return;
      if (!opened) {
        _waiting = false;
        stopped = 'not_opened';
        break;
      }
      final outcome = await _answer(t.package);
      _waiting = false;
      if (!ref.mounted) return;
      switch (outcome) {
        case RemoveOutcome.removed:
          walk = walk.copyWith(removed: walk.removed + 1);
          done.add(t.package);
          ref.read(keptAppsProvider.notifier).forget(t.package);
        case RemoveOutcome.cancelled:
          walk = walk.copyWith(cancelled: walk.cancelled + 1);
          done.add(t.package);
          if (t.warned case final w?) ref.read(keptAppsProvider.notifier).keep(w);
          stopped = 'cancelled';
        case RemoveOutcome.timeout || RemoveOutcome.stopped:
          walk = walk.copyWith(cancelled: walk.cancelled + 1);
          stopped = outcome.name;
      }
      _publish(walk);
      if (stopped != null) break;
    }
    walk = walk.copyWith(running: false, stopped: stopped);
    final flagged = {for (final t in targets) ?t.warned?.id}.toList()..sort();
    logEvent('apps', 'remove', {
      'selected': targets.length,
      'removed': walk.removed,
      'cancelled': walk.cancelled,
      if (flagged.isNotEmpty) 'flagged': flagged,
      'stopped': ?stopped,
    });
    state = RemoveReview(open: state.open, selected: {...state.selected}..removeAll(done), walk: walk);
    await ref.read(outsideAppsProvider.notifier).refresh();
    if (!ref.mounted) return;
    ref.read(appManagerProvider.notifier).refresh();
  }

  void _publish(RemoveWalk walk) => state = RemoveReview(open: state.open, selected: state.selected, walk: walk);

  /// Android says nothing when its dialog closes: the app is looked for
  /// each [poll]. Gone, it was removed. Still there once OpenDash has been
  /// back in front for [grace] after the dialog took it, the rider kept it.
  Future<RemoveOutcome> _answer(String package) async {
    final platform = ref.read(platformServiceProvider);
    var back = Duration.zero;
    for (var waited = Duration.zero; waited < removalWait; waited += poll) {
      await Future<void>.delayed(poll);
      if (!ref.mounted) return RemoveOutcome.stopped;
      if (!platform.isInstalled(package)) return RemoveOutcome.removed;
      if (!ref.read(ownScreenVisibleProvider)) {
        _away = true;
        back = Duration.zero;
        continue;
      }
      if (_away) {
        back += poll;
        if (back >= grace) return RemoveOutcome.cancelled;
      }
    }
    return RemoveOutcome.timeout;
  }

  static const removalWait = Duration(minutes: 2);
  static const poll = Duration(seconds: 1);
  static const grace = Duration(seconds: 2);
}
