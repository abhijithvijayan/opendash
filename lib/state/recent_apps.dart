import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';
import '../services/prefs_service.dart';
import '../services/protected_packages.dart';
import 'apps_state.dart';
import 'low_memory.dart';

/// Whether Close all must leave [pkg] alone: the list above, the keyboard,
/// the launcher, the app in front, and every app for the ride (projection,
/// navigation), which keeps playing under the island. The rider's own
/// Close on one app for the ride does close it
/// ([RecentAppsNotifier.close]).
bool neverClose(
  String pkg, {
  required String? front,
  required String? ime,
  required String? launcher,
  required Iterable<CatalogApp> catalog,
}) {
  if (alwaysProtected(pkg)) return true;
  if (pkg == front || pkg == ime || pkg == launcher) return true;
  return catalog.any((a) => a.package == pkg && a.usableWhileRiding);
}

final recentAppsProvider = NotifierProvider<RecentAppsNotifier, List<RecentApp>?>(RecentAppsNotifier.new);

/// The Apps sheet's Recent row: apps brought to the front since boot, newest
/// first, that Close may reach. Null without usage access. Read only when a
/// sheet or the island's panel opens: no timer.
class RecentAppsNotifier extends Notifier<List<RecentApp>?> {
  RecentRead? _read;

  /// Android's last answer, with its keyboard and launcher.
  RecentRead? get lastRead => _read;

  /// Closed by the rider, with the time it was last brought to the front
  /// then: it shows again once it has been opened since. Kept in prefs for
  /// a restart of OpenDash in the same boot ([_closedBoot]); written only
  /// on Close, and never more than [_keep] entries.
  final _closed = <String, int>{};
  int? _closedBoot;
  static const _keep = 16;

  @override
  List<RecentApp>? build() {
    _closed.clear();
    final stored = PrefsService.getString(PrefsKeys.appsRecentClosed, '');
    for (final e in stored.split(',')) {
      final i = e.lastIndexOf('@');
      if (i <= 0) continue;
      if (e.startsWith('boot@')) {
        _closedBoot = int.tryParse(e.substring(i + 1));
      } else if (int.tryParse(e.substring(i + 1)) case final at?) {
        _closed[e.substring(0, i)] = at;
      }
    }
    return null;
  }

  void _saveClosed() {
    while (_closed.length > _keep) {
      _closed.remove(_closed.keys.first);
    }
    PrefsService.setString(PrefsKeys.appsRecentClosed, [
      if (_closedBoot != null) 'boot@$_closedBoot',
      for (final e in _closed.entries) '${e.key}@${e.value}',
    ].join(','));
  }

  Future<void> refresh() async {
    RecentRead? read;
    try {
      read = await ref.read(platformServiceProvider).recentApps();
    } catch (_) {
      read = null;
    }
    if (!ref.mounted) return;
    _read = read;
    if (read?.boot case final boot? when boot != _closedBoot) {
      final had = _closed.isNotEmpty;
      _closed.clear();
      _closedBoot = boot;
      if (had) PrefsService.remove(PrefsKeys.appsRecentClosed);
    }
    _publish();
    logEvent('apps', 'recent', {'n': state?.length});
  }

  /// Apps for the ride that have been in front since boot, newest first:
  /// shown beside Recent so the row says what is running. Close all leaves
  /// them (they keep playing under the island); each has its own Close
  /// (owner, 2026-12-22: Maps could not be closed at all). Until 2026-12-21
  /// they were left out altogether, and a music app the rider had just
  /// opened was nowhere in the row.
  List<RecentApp> get kept {
    final read = _read;
    if (read == null) return const [];
    final ride = {for (final a in appCatalog) if (a.usableWhileRiding) a.package};
    return [
      for (final a in [...read.apps]..sort((a, b) => b.at.compareTo(a.at)))
        if (a.launchable &&
            ride.contains(a.package) &&
            !alwaysProtected(a.package) &&
            !read.homes.contains(a.package) &&
            a.package != read.ime &&
            !_closedSince(a))
          a,
    ];
  }

  List<RecentApp> top(int n) => (state ?? const <RecentApp>[]).take(n).toList();

  bool _closedSince(RecentApp a) => _closed[a.package] != null && a.at <= _closed[a.package]!;

  /// [asked]: the rider's Close on this one app, which reaches an app for
  /// the ride, in front or not.
  bool _protected(String pkg, {bool asked = false}) {
    if (_read?.homes.contains(pkg) ?? false) return true;
    if (asked && kept.any((a) => a.package == pkg)) return false;
    String? front;
    try {
      front = ref.read(platformServiceProvider).foregroundPackage();
    } catch (_) {}
    return neverClose(pkg, front: front, ime: _read?.ime, launcher: _read?.launcher, catalog: appCatalog);
  }

  void _publish() {
    final read = _read;
    if (read == null) {
      state = null;
      return;
    }
    final apps = [...read.apps]..sort((a, b) => b.at.compareTo(a.at));
    state = [
      for (final a in apps)
        if (a.launchable && !_protected(a.package) && !_closedSince(a)) a,
    ];
  }

  Future<int> _close(String pkg, {bool asked = false}) async {
    if (_protected(pkg, asked: asked)) return 0;
    final at = _read?.apps.where((a) => a.package == pkg).firstOrNull?.at ?? 0;
    _closed.remove(pkg);
    _closed[pkg] = at;
    // Closed, it is not a place to go back to. Closed while in front, the
    // dashboard comes forward by itself (it is HOME) and the island goes.
    if (ref.read(projectionResumeProvider)?.package == pkg) ref.read(projectionResumeProvider.notifier).clear();
    try {
      await ref.read(platformServiceProvider).closeApp(pkg);
    } catch (_) {}
    return 1;
  }

  Future<void> close(String pkg) async {
    final n = await _close(pkg, asked: true);
    if (!ref.mounted) return;
    if (n > 0) _saveClosed();
    _publish();
    if (n > 0) logEvent('apps', 'clear', {'count': n});
    // The free memory in Apps' header, now and once Android has it back.
    if (n > 0) ref.read(freeMemoryProvider.notifier).refresh();
  }

  /// Every app in the row, the ones for the ride too: the rider asked for
  /// all of them (owner, 2026-12-22). What is never closed stays so.
  Future<void> closeAll() async {
    var n = 0;
    for (final a in [...?state, ...kept]) {
      n += await _close(a.package, asked: true);
    }
    if (!ref.mounted) return;
    if (n > 0) _saveClosed();
    _publish();
    logEvent('apps', 'clear', {'count': n});
    if (n > 0) ref.read(freeMemoryProvider.notifier).refresh();
  }
}
