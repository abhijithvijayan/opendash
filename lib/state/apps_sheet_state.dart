import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';
import 'access_state.dart';
import 'app_surface.dart';
import 'apps_state.dart';
import 'official_build.dart';
import 'outside_apps.dart';
import 'settings_state.dart';
import 'prompt_surface.dart';
import 'qr_card.dart';
import 'remove_apps.dart';
import 'riding_lockout.dart';
import 'stock_navigation.dart';

/// The Apps sheet opens over other apps in OpenDash's overlay window
/// (`AppsOverlay.kt`). False ships it over the dash only (spec §8.2).
const bool kOverlaySheet = true;

enum AppsGroup {
  all('All'),
  ride('Ride'),
  music('Music'),
  tools('Tools'),
  system('System'),
  notTrusted('Not trusted'),
  store('Store');

  const AppsGroup(this.label);
  final String label;
}

/// Which of the sheet's groups an app is in, besides All: Ride for an app
/// the catalogue lets run on the move, Music for what Android files under
/// audio, System for Android Settings and the stock dashboard, Tools for
/// the rest. Not trusted is a list of its own ([SheetApp.warned]), shown as
/// well as the app's usual group.
AppsGroup groupOf(InstalledApp app, CatalogApp? entry) {
  if (entry != null && systemAppIds.contains(entry.id)) return AppsGroup.system;
  if (entry != null && entry.group.isNotEmpty) {
    for (final g in AppsGroup.values) {
      if (g != AppsGroup.system && g != AppsGroup.all && g.name == entry.group) return g;
    }
  }
  if (entry?.usableWhileRiding ?? false) return AppsGroup.ride;
  if (app.audio) return AppsGroup.music;
  return AppsGroup.tools;
}

/// Whether a catalogue app has a tile to open: installed, or installed and
/// its update on the way (queued, downloading, ready, installing). Until
/// 2026-12-21 an app left its group for as long as its update waited, and
/// was only under Store (the owner's music app).
bool hasTile(AppStatus? status, {required bool launchable}) =>
    (status?.present ?? false) || (launchable && status != null && status != AppStatus.notInstalled);

/// Android's own and the stock dashboard: not the rider's apps.
const systemAppIds = {CatalogApp.androidSettingsId, CatalogApp.stockDashboardId};

/// One tile of the sheet's grid: a catalogue app on the head unit, any
/// other launchable app, or one the catalogue warns about.
class SheetApp {
  const SheetApp({
    required this.id,
    required this.label,
    required this.group,
    this.package,
    this.entry,
    this.installed,
    this.warned,
    this.howTo = false,
    this.toInstall = false,
    this.replacedBy,
    this.more,
  });

  /// The catalogue id, else the package.
  final String id;
  final String label;
  final AppsGroup group;
  final String? package;
  final CatalogApp? entry;
  final InstalledApp? installed;
  final WarnedApp? warned;

  /// Not on the head unit: the tile shows how to get it
  /// ([CatalogApp.howTo]) instead of opening it.
  final bool howTo;

  /// One of OpenDash's own apps ([offeredFromTile]) not on the head unit:
  /// the tile says so and a tap offers to install it.
  final bool toInstall;

  /// What took this app's place ([replacementOf]): its tile is marked
  /// Replaced and a tap asks first. Null for every other tile.
  final CatalogApp? replacedBy;

  /// The Get more apps tile ([getMoreTile]): how many apps the Store has
  /// that All has no tile for. Null for every other tile.
  final int? more;

  bool get flagged => warned != null || (entry?.revoked ?? false);

  /// Marked Replaced: a catalogue app the catalogue has replaced, and not
  /// one it warns about (that mark says more).
  bool get replaced => replacedBy != null && !flagged;
}

/// OpenDash's own apps (signed with OpenDash's key: OpenAuto, OpenPlay so
/// far) as the catalogue offers them to this build: their tiles are on
/// Apps before they are installed, as Maps' and Waze's how-to tiles are
/// (owner, 2026-12-24: under Store alone riders missed them). Any app the
/// catalogue lists under that key, projection or not (owner, 2026-12-24).
bool offeredFromTile(CatalogApp a, {required int build, required bool beta}) =>
    a.downloadable && a.signer.toLowerCase() == kReleaseCertSha256 && a.shownWith(null, build: build, beta: beta);

/// How many apps the Store offers this build that are not on the head unit,
/// not on their way and have no tile among [tiled] (ids): the count on Get
/// more apps. Every app of the Store is not a tile of its own on All
/// (owner, 2026-12-24); this one tile says the rest are there.
int moreInStore({
  required Iterable<CatalogApp> catalog,
  required Map<String, AppStatus> statuses,
  required Set<String> tiled,
  required Set<String> warned,
  required int build,
  required bool beta,
}) =>
    catalog
        .where((a) =>
            a.downloadable &&
            !a.revoked &&
            !systemAppIds.contains(a.id) &&
            !tiled.contains(a.id) &&
            !warned.contains(a.package) &&
            (statuses[a.id] ?? AppStatus.notInstalled) == AppStatus.notInstalled &&
            a.shownWith(null, build: build, beta: beta))
        .length;

/// All's last tile, after Android Settings and the stock dashboard: the
/// Store's other apps, [more] of them. None when there are none.
SheetApp? getMoreTile(int more) =>
    more > 0 ? SheetApp(id: getMoreTileId, label: 'Get more apps', group: AppsGroup.all, more: more) : null;

/// The Get more apps tile's second line.
String moreInStoreCaption(int more) => '$more more in Store';

/// Every tile, by label, the system's two last: [present] catalogue entries (and the stock
/// dashboard when [stock]), [outside]'s other and warned apps. [launchable]
/// says which are audio apps. A catalogue entry the catalogue also flags
/// (OTA Shield, retired 2026-12-15) has the warned tile only, with its reason.
/// An outside app that is not [present] and that [howTo] allows has a tile
/// that shows how to get it, unless some other copy is on the head unit
/// (that one has its own tile, and two of one name would confuse).
/// A catalogue app that is not [present] and that [toInstall] allows
/// ([offeredFromTile]) has a tile that offers to install it.
/// [navigation]: the scooter's own navigation app, as Ola Maps with
/// OpenDash's icon for it, in Ride. A present entry the catalogue replaced carries its
/// replacement ([SheetApp.replacedBy]).
List<SheetApp> sheetApps({
  required Iterable<CatalogApp> catalog,
  required bool Function(CatalogApp app) present,
  required OutsideApps outside,
  required Iterable<InstalledApp> launchable,
  required bool stock,
  bool Function(CatalogApp app)? howTo,
  bool Function(CatalogApp app)? toInstall,
  InstalledApp? navigation,
}) {
  final byPackage = {for (final a in launchable) a.package: a};
  final warned = {for (final w in outside.warned) w.app.package};
  final list = <SheetApp>[
    for (final a in catalog)
      if ((a.id == CatalogApp.stockDashboardId ? stock : present(a)) && !warned.contains(a.package))
        SheetApp(
          id: a.id,
          label: a.name,
          package: a.package.isEmpty ? null : a.package,
          entry: a,
          installed: byPackage[a.package],
          group: groupOf(byPackage[a.package] ?? InstalledApp(package: a.package, label: a.name), a),
          replacedBy: replacementOf(a, catalog),
        )
      else if (toInstall != null && toInstall(a) && !byPackage.containsKey(a.package) && !warned.contains(a.package))
        SheetApp(id: a.id, label: a.name, entry: a, toInstall: true, group: groupOf(InstalledApp(package: a.package, label: a.name), a))
      else if (howTo != null && howTo(a) && !byPackage.containsKey(a.package) && !warned.contains(a.package))
        SheetApp(id: a.id, label: a.name, entry: a, howTo: true, group: groupOf(InstalledApp(package: a.package, label: a.name), a)),
    for (final o in outside.other) SheetApp(id: o.package, label: o.label, package: o.package, installed: o, group: groupOf(o, null)),
    for (final w in outside.warned)
      SheetApp(id: w.app.package, label: w.app.label, package: w.app.package, installed: w.app, warned: w, group: groupOf(w.app, null)),
    if (navigation != null)
      SheetApp(id: stockNavigationId, label: navigation.label, package: navigation.package, installed: navigation, group: AppsGroup.ride),
  ];
  // Android Settings and the stock dashboard after the rider's own apps: a
  // new rider's sheet opened on those two (2026-12-06).
  int system(SheetApp a) => a.group == AppsGroup.system ? 1 : 0;
  list.sort((a, b) => system(a) != system(b) ? system(a) - system(b) : a.label.toLowerCase().compareTo(b.label.toLowerCase()));
  return list;
}

/// What the sheet's tiles show for [group] and [query]: a query searches
/// every group by label.
List<SheetApp> shownIn(List<SheetApp> apps, AppsGroup group, String query) {
  final q = query.trim().toLowerCase();
  if (q.isNotEmpty) return [for (final a in apps) if (a.more == null && a.label.toLowerCase().contains(q)) a];
  return switch (group) {
    AppsGroup.all || AppsGroup.store => apps,
    AppsGroup.notTrusted => [for (final a in apps) if (a.flagged) a],
    _ => [
      for (final a in apps)
        if (a.group == group ||
            // The way back is in every group but Not trusted; Themes is
            // OpenDash's own setting, so with Android's (owner, 2026-12-13).
            a.id == dashboardTileId ||
            (a.id == themesTileId && group == AppsGroup.system))
          a,
    ],
  };
}

/// OpenDash's own tiles (`AppsSheet.dashboardTile`, `AppsSheet.themesTile`,
/// [getMoreTile]).
const dashboardTileId = 'dashboard', themesTileId = 'themes', getMoreTileId = 'get-more';

/// The search field has focus: the overlay window takes key input then
/// (the keyboard), and only then.
final appsSearchFocusProvider = NotifierProvider<AppsSearchFocus, bool>(AppsSearchFocus.new);

class AppsSearchFocus extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool on) {
    if (on == state) return;
    state = on;
    if (ref.read(appSurfaceProvider) == AppSurface.overlay) unawaited(ref.read(platformServiceProvider).appsOverlayFocusable(on));
  }
}

/// Where the sheet over another app was opened from: Close shrinks it back
/// there.
enum SheetOrigin { dash, island, nav }

/// What over another app needs the whole dashboard (spec §8.3).
enum SheetHandOver { access, warnedOpen, download, install, update, rollback, remove, removeSelected, removeApp, themes, info, howTo }

final overlaySheetProvider = NotifierProvider<OverlaySheet, SheetOrigin?>(OverlaySheet.new);

/// A finger has touched the overlay sheet since it opened: the rider can see
/// it. Told to the helper with the island's model (`sheet_seen`).
final overlaySheetSeenProvider = NotifierProvider<_Flag, bool>(_Flag.new);

class _Flag extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool v) => state = v;
}

/// The Apps sheet over another app, in OpenDash's overlay window with the
/// engine lent to it (`AppsOverlay.kt`): null while it is not up. Every
/// way out hands the engine back first, then does what it was for.
class OverlaySheet extends Notifier<SheetOrigin?> {
  @override
  SheetOrigin? build() {
    ref.onDispose(() {
      _unseen?.cancel();
      _closedUnseen?.cancel();
    });
    return null;
  }

  /// An overlay sheet nobody has touched by now may not be on screen at all:
  /// Android hides app overlays over some of its pages without telling the
  /// window, and while the sheet is up the helper draws neither island nor
  /// row. A Gen 3 rider was left with nothing on screen (2026-12-07). Then
  /// the sheet closes and the island (and the helper's row, which Android
  /// does not hide) is back where the rider was: no jump to the dashboard,
  /// Android's own Back is on that screen too (owner, 2026-12-12). 15 s over
  /// an app: a rider reading the sheet there without touching it.
  static const unseenAfter = Duration(seconds: 15);

  /// Over an Android Settings page, or one the island cannot name as the
  /// app it opened: sooner, as Android may hide the sheet there and nothing
  /// else is on screen (no island, no helper row over a sheet). About as
  /// long as it takes to see that nothing came up, with room to read
  /// (audit 2026-12-12 I3; owner, 2026-12-12).
  static const unseenOverAndroidAfter = Duration(seconds: 6);
  Timer? _unseen;

  /// When a sheet last closed untouched: a second Apps over the same page
  /// soon after goes to the dashboard (`DashIsland`), the page may hide it.
  Timer? _closedUnseen;

  /// Whether a sheet closed untouched within [againWithin].
  bool get closedUnseenRecently => _closedUnseen?.isActive ?? false;
  static const againWithin = Duration(seconds: 60);

  /// Why the last [open] did not open: Dart's own reason or Kotlin's.
  String? refusal;

  /// Any touch on the sheet: it is visible.
  void touched() {
    if (state == null || ref.read(overlaySheetSeenProvider)) return;
    _unseen?.cancel();
    ref.read(overlaySheetSeenProvider.notifier).set(true);
  }

  void _stopWatching() {
    _unseen?.cancel();
    _unseen = null;
    if (ref.read(overlaySheetSeenProvider)) ref.read(overlaySheetSeenProvider.notifier).set(false);
  }

  String? _refusal(SheetOrigin from) {
    if (!kOverlaySheet) return 'off';
    if (ref.read(ridingLockoutProvider)) return 'riding';
    if (ref.read(vehicleProvider).locked) return 'locked';
    return null;
  }

  Future<bool> open(SheetOrigin from, {Duration unseen = unseenAfter}) async {
    if (state != null) return true;
    refusal = _refusal(from);
    if (refusal != null) {
      logEvent('apps', 'sheet_refused', {'reason': refusal});
      return false;
    }
    String? why = 'channel';
    try {
      why = await ref.read(platformServiceProvider).openAppsOverlay();
    } catch (_) {}
    if (!ref.mounted) return false;
    if (why != null) {
      refusal = why;
      logEvent('apps', 'sheet_refused', {'reason': 'overlay_refused', 'why': why});
      return false;
    }
    state = from;
    ref.read(overlaySheetSeenProvider.notifier).set(false);
    _unseen?.cancel();
    _unseen = Timer(unseen, () {
      if (!ref.mounted || state == null || ref.read(overlaySheetSeenProvider)) return;
      logEvent('apps', 'sheet_unseen', {'after_ms': unseen.inMilliseconds, 'then': 'closed'});
      _closedUnseen?.cancel();
      _closedUnseen = Timer(againWithin, () {});
      unawaited(close('unseen'));
    });
    return true;
  }

  /// Hands the engine back and takes the window down. A second call, or
  /// one after Kotlin closed it itself, does nothing.
  Future<void> close(String reason) async {
    if (state == null) return;
    _stopWatching();
    state = null;
    logEvent('apps', 'sheet_closed', {'reason': reason});
    ref.read(removeAppsProvider.notifier).overlayGone();
    try {
      await ref.read(platformServiceProvider).closeAppsOverlay();
    } catch (_) {}
  }

  /// Kotlin closed the window itself: a touch outside the sheet, Android
  /// hiding app overlays, the dashboard coming forward or going.
  void closedByKotlin(String reason) {
    if (state == null) return;
    final from = state;
    _stopWatching();
    state = null;
    logEvent('apps', 'sheet_closed', {'reason': reason});
    ref.read(removeAppsProvider.notifier).overlayGone();
    // Some Android system pages suppress app overlays without reporting an
    // error from addView. If that happens, bring the dashboard forward with
    // Apps open so the Island action still has a visible result.
    if (reason == 'hidden' && from != SheetOrigin.dash) {
      logEvent('apps', 'sheet_fallback', {'from': from?.name, 'reason': 'overlay_hidden'});
      ref.read(appLauncherOpenProvider.notifier).open();
      unawaited(ref.read(platformServiceProvider).bringToFront().catchError((Object _) => false));
      return;
    }
    // The dashboard came forward under the sheet (the page it was over went:
    // Back on the Wi-Fi panel, a dialog closed). The rider asked for Apps:
    // it stays open, on the dash (audit 2026-12-12 I2).
    if (dashInFront.contains(reason) && _refusal(from ?? SheetOrigin.nav) == null) {
      logEvent('apps', 'sheet_fallback', {'from': from?.name, 'reason': reason});
      ref.read(appLauncherOpenProvider.notifier).open();
    }
  }

  /// Kotlin's reasons for a close because OpenDash's activity came forward
  /// by itself. When the rider asked for the dashboard (the helper's
  /// Dashboard, the island's) Kotlin says `dashboard` instead, and the
  /// dash comes up as asked, with no sheet: a Dashboard tap reopened Apps
  /// on the dash three times in one ride (owner's Gen 1, 2026-12-12).
  static const dashInFront = {'activity_start', 'activity_resume', 'activity_top'};

  Future<void> launch(CatalogApp app) async {
    // The passcode is asked on OpenDash's own screen: opened over another
    // app it was asked behind it, and the tap did nothing anyone could see
    // (rider report, 2026-12-12). The dash comes forward first.
    final gated = ref.read(appManagerProvider.notifier).needsPasscode(app);
    await close(gated ? 'passcode' : 'launch');
    if (!ref.mounted) return;
    if (gated) {
      logEvent('apps', 'sheet_handover', {'then': 'passcode'});
      await ref.read(platformServiceProvider).bringToFront();
      if (!ref.mounted) return;
    }
    await _fromTap(() => ref.read(appManagerProvider.notifier).launch(app));
  }

  Future<void> navigation(NavScreen? screen) async {
    await close('launch');
    if (!ref.mounted) return;
    await _fromTap(() => ref.read(stockNavigationProvider.notifier).open(screen));
  }

  Future<void> launchOutside(InstalledApp app, {required String id}) async {
    await close('launch');
    if (!ref.mounted) return;
    await _fromTap(() => ref.read(appManagerProvider.notifier).launchOutside(app, id: id));
  }

  /// A finger on the sheet proves the rider saw it, as one on the island
  /// does ([islandTapInHand]): the stop checks run before the first await.
  Future<void> _fromTap(Future<void> Function() run) {
    islandTapInHand = true;
    try {
      return run();
    } finally {
      islandTapInHand = false;
    }
  }

  /// Closes, then brings the dashboard forward: never before the engine is
  /// back on its own view, or the dash comes up black.
  Future<void> dashboard() async {
    await close('dashboard');
    if (!ref.mounted) return;
    await ref.read(platformServiceProvider).bringToFront();
  }

  /// Android's Back for the app under the sheet: OpenDash's own Back
  /// service, else the helper's (`HelperContract.MSG_BACK`).
  Future<void> back() async {
    await close('back');
    if (!ref.mounted) return;
    var pressed = false;
    try {
      pressed = await ref.read(platformServiceProvider).islandBack();
    } catch (_) {}
    logEvent('apps', 'sheet_back', {'pressed': pressed});
  }

  /// Something can press Android's Back for the sheet's Back key.
  bool get canBack {
    try {
      return ref.read(platformServiceProvider).hasIslandBack();
    } catch (_) {
      return false;
    }
  }

  /// What needs the whole dashboard: closes, brings the dash forward with
  /// the sheet open there (on [focus]'s card), and runs [then] on it.
  Future<void> toDash({String? focus, SheetHandOver? then, String? id}) async {
    logEvent('apps', 'sheet_handover', {'then': then?.name});
    await close('to_dash');
    if (!ref.mounted) return;
    await ref.read(platformServiceProvider).bringToFront();
    if (!ref.mounted) return;
    ref.read(appLauncherOpenProvider.notifier).open(focus: focus);
    switch (then) {
      case SheetHandOver.access:
        unawaited(ref.read(accessProvider.notifier).review());
      case SheetHandOver.warnedOpen:
        final w = ref.read(outsideAppsProvider).warned.where((w) => w.app.package == id || w.id == id).firstOrNull;
        if (w != null) ref.read(warnedOpenProvider.notifier).ask(w);
      case SheetHandOver.remove:
        final app = appCatalog.where((a) => a.id == id).firstOrNull;
        final warned = ref.read(outsideAppsProvider).warned.where((w) => w.app.package == id).firstOrNull;
        if (app != null) {
          ref.read(appManagerProvider.notifier).openAppInfo(app);
        } else if (warned != null) {
          unawaited(ref.read(removeAppsProvider.notifier).removeOne(warned.app.package));
        }
      case SheetHandOver.themes:
        _openThemes(ref);
      case SheetHandOver.info:
        if (id != null) _appInfo(ref, id);
      case SheetHandOver.howTo:
        final app = appCatalog.where((a) => a.id == id).firstOrNull;
        if (app != null) ref.read(qrCardProvider.notifier).howTo(app, from: 'apps');
      case SheetHandOver.removeSelected:
        unawaited(ref.read(removeAppsProvider.notifier).removeSelected());
      case SheetHandOver.removeApp:
        if (id != null) unawaited(ref.read(removeAppsProvider.notifier).removeOne(id));
      case SheetHandOver.download || SheetHandOver.install || SheetHandOver.update || SheetHandOver.rollback || null:
        // The card is focused on the dash; its button is the rider's.
        break;
    }
  }
}

final appsSheetActionsProvider = Provider<AppsSheetActions>(AppsSheetActions.new);

/// Opens the themes; Apps gives way only once Settings has opened (it does
/// not while riding, and says so).
void _openThemes(Ref ref) {
  openThemeList(ref);
  if (ref.read(settingsScreenOpenProvider)) ref.read(appLauncherOpenProvider.notifier).close();
}

void _appInfo(Ref ref, String package) {
  final manager = ref.read(appManagerProvider.notifier);
  final app = appCatalog.where((a) => a.package == package || a.id == package).firstOrNull;
  if (app != null) {
    manager.openAppInfo(app);
  } else {
    final label = ref.read(outsideAppsProvider.notifier).installed.where((a) => a.package == package).firstOrNull?.label;
    manager.openAppInfoFor(package, label ?? package);
  }
}

/// What the sheet's buttons do, over the dash or over another app.
class AppsSheetActions {
  AppsSheetActions(this.ref);
  final Ref ref;

  OverlaySheet get _overlay => ref.read(overlaySheetProvider.notifier);

  void close(AppSurface surface, String reason) {
    if (surface == AppSurface.overlay) {
      unawaited(_overlay.close(reason));
    } else {
      ref.read(appLauncherOpenProvider.notifier).close();
    }
  }

  /// Closes the sheet first, then opens [app] as Apps always has: what it
  /// will want is asked for before it opens.
  void launch(AppSurface surface, CatalogApp app) {
    if (surface == AppSurface.overlay) {
      unawaited(_overlay.launch(app));
      return;
    }
    ref.read(appLauncherOpenProvider.notifier).close();
    ref.read(accessProvider.notifier).ask(
      title: 'Before ${app.name} opens',
      accesses: [Access.overlay, if (app.projection) Access.music, Access.front],
      required: {Access.overlay},
      scope: app.id,
      then: () => ref.read(appManagerProvider.notifier).launch(app),
    );
  }

  void launchOutside(AppSurface surface, InstalledApp app, {required String id}) {
    if (surface == AppSurface.overlay) {
      unawaited(_overlay.launchOutside(app, id: id));
      return;
    }
    ref.read(appLauncherOpenProvider.notifier).close();
    unawaited(ref.read(appManagerProvider.notifier).launchOutside(app, id: id));
  }

  /// The scooter's navigation app, on [screen] where the picker gave one.
  void navigation(AppSurface surface, NavScreen? screen) {
    if (surface == AppSurface.overlay) {
      unawaited(_overlay.navigation(screen));
      return;
    }
    ref.read(appLauncherOpenProvider.notifier).close();
    ref.read(accessProvider.notifier).ask(
      title: 'Before ${ref.read(stockNavigationProvider)?.name ?? 'Navigation'} opens',
      accesses: [Access.overlay, Access.front],
      required: {Access.overlay},
      scope: stockNavigationId,
      then: () => ref.read(stockNavigationProvider.notifier).open(screen),
    );
  }

  void warnedOpen(AppSurface surface, WarnedApp app) {
    if (surface == AppSurface.overlay) {
      unawaited(_overlay.toDash(then: SheetHandOver.warnedOpen, id: app.app.package));
    } else {
      ref.read(warnedOpenProvider.notifier).ask(app);
    }
  }

  /// The Themes tile: Settings → Display's themes, on the dashboard.
  void themes(AppSurface surface) {
    if (surface == AppSurface.overlay) {
      unawaited(_overlay.toDash(then: SheetHandOver.themes));
    } else {
      _openThemes(ref);
    }
  }

  /// An outside app's how-to tile: its guide as a QR code, on the
  /// dashboard (the card is the dashboard's), over the sheet. Not on the
  /// move: a code is for a stop.
  void howTo(AppSurface surface, CatalogApp app) {
    if (ref.read(ridingLockoutProvider)) return;
    if (surface == AppSurface.overlay) {
      unawaited(_overlay.toDash(then: SheetHandOver.howTo, id: app.id));
    } else {
      ref.read(qrCardProvider.notifier).howTo(app, from: 'apps');
    }
  }

  /// A long press's App info: Android's page for [package], on the
  /// dashboard and behind the passcode, as Android Settings is.
  void appInfo(AppSurface surface, String package) {
    if (surface == AppSurface.overlay) {
      unawaited(_overlay.toDash(then: SheetHandOver.info, id: package));
    } else {
      ref.read(appLauncherOpenProvider.notifier).close();
      _appInfo(ref, package);
    }
  }

  void reviewAccess(AppSurface surface) {
    if (surface == AppSurface.overlay) {
      unawaited(_overlay.toDash(then: SheetHandOver.access));
    } else {
      unawaited(ref.read(accessProvider.notifier).review());
    }
  }

  void openStock(AppSurface surface) {
    final stock = appCatalog.firstWhere((a) => a.id == CatalogApp.stockDashboardId);
    if (surface == AppSurface.overlay) {
      unawaited(_overlay.close('stock').then((_) => ref.read(appManagerProvider.notifier).openStock(stock)));
    } else {
      ref.read(appManagerProvider.notifier).openStock(stock);
    }
  }

  void dashboard(AppSurface surface) {
    uiTap('apps-sheet-dashboard');
    if (surface == AppSurface.overlay) unawaited(_overlay.dashboard());
  }

  void back(AppSurface surface) {
    uiTap('apps-sheet-back');
    if (surface == AppSurface.overlay) unawaited(_overlay.back());
  }

  void toDash({String? focus, SheetHandOver? then, String? id}) => unawaited(_overlay.toDash(focus: focus, then: then, id: id));

  /// An install or an update tapped on the sheet over an app: the finger
  /// proves the rider saw it, as on the island ([islandTapInHand]), for the
  /// stop checks [run] makes before its first await.
  void fromSheet(AppSurface surface, void Function() run) {
    if (surface != AppSurface.overlay) return run();
    islandTapInHand = true;
    try {
      run();
    } finally {
      islandTapInHand = false;
    }
  }
}
