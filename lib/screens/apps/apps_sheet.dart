import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../constants.dart';
import '../../models/app_catalog.dart';
import '../../providers/mock_provider.dart';
import '../../services/analytics_logger.dart';
import '../../services/app_icon_cache.dart';
import '../../services/build_info.dart';
import '../../services/diagnostics_methods.dart';
import '../../services/platform_provider.dart';
import '../../services/platform_service.dart';
import '../../state/access_state.dart';
import '../../state/app_surface.dart';
import '../../state/apps_sheet_state.dart';
import '../../state/apps_state.dart';
import '../../state/catalog_state.dart';
import '../../state/new_apps_state.dart';
import '../../state/ota_state.dart';
import '../../state/official_build.dart';
import '../../state/outside_apps.dart';
import '../../state/low_memory.dart';
import '../../state/recent_apps.dart';
import '../../state/remove_apps.dart';
import '../../state/replaced_apps.dart';
import '../../state/riding_lockout.dart';
import '../../state/scooter_capabilities.dart';
import '../../state/stock_navigation.dart';
import '../../state/theme_state.dart';
import '../../theme/colors.dart';
import '../../theme/dash_theme.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../state/strip_edge.dart';
import '../../state/view_keep.dart';
import '../../widgets/catalog_withheld_card.dart';
import '../../widgets/controls/edge_swipe.dart';
import '../../widgets/status_bar/status_bar.dart';
import '../../widgets/overlays/alert_overlay.dart';
import '../../widgets/overlays/call_overlay.dart';
import '../settings/settings_look.dart';
import '../settings/widgets.dart';
import 'apps_sheet_backdrop.dart';
import 'app_card.dart';
import 'app_icons.dart';
import 'navigation_picker.dart';
import 'outside_apps_section.dart';
import 'own_app_install_card.dart';
import 'remove_apps_review.dart';
import 'replaced_app_card.dart';

/// Every app in one sheet, over the dash or over another app: search,
/// Recent with its Close, groups, pages of icons, the Store's cards and
/// the apps OpenDash warns about. Static while idle: nothing animates
/// unless a page is turned.
class AppsSheet extends ConsumerStatefulWidget {
  const AppsSheet({super.key, required this.surface});
  final AppSurface surface;

  static const perRow = 7;
  static const rows = 2;
  static const perPage = perRow * rows;
  static const icon = 88.0;

  /// Around the sheet and inside it.
  static const margin = 24.0;
  static const pad = 24.0;

  /// Over another app, the first tile: the way back to OpenDash, among the
  /// apps where a rider looks for it (owner, 2026-12-06).
  static const dashboardTile = SheetApp(
    id: dashboardTileId,
    label: 'Dashboard',
    package: ownPackage,
    installed: InstalledApp(package: ownPackage, label: appName),
    group: AppsGroup.all,
  );

  /// Settings → Display's themes, among the apps (owner, 2026-12-12).
  static const themesTile = SheetApp(id: themesTileId, label: 'Themes', group: AppsGroup.all);

  /// Tiles that are OpenDash's own: no long press, no remove.
  static bool own(SheetApp a) => identical(a, dashboardTile) || identical(a, themesTile) || a.more != null;

  @override
  ConsumerState<AppsSheet> createState() => _AppsSheetState();
}

class _AppsSheetState extends ConsumerState<AppsSheet> {
  late final _search = TextEditingController(text: _kept?.readState(context, identifier: 'apps-search') as String?);
  final _searchFocus = FocusNode();
  late final _pages = PageController(initialPage: _page);
  // The guide's Show me asks for the Store, over whatever was open last.
  late AppsGroup _group = _storeAsked() ? AppsGroup.store : _kept?.readState(context, identifier: 'apps-group') as AppsGroup? ?? _startGroup();

  bool _storeAsked() {
    final launcher = ref.read(appLauncherOpenProvider.notifier);
    final asked = launcher.storeFirst;
    launcher.storeFirst = false;
    return asked;
  }
  late int _page = _kept?.readState(context, identifier: 'apps-page') as int? ?? 0;

  CatalogApp? _confirmApp;
  int? _confirmSize;
  bool _stockDialog = false;

  /// The navigation app's screens, asked for from its tile.
  bool _navPicker = false;
  CatalogApp? _revokedApp;

  /// The install card of one of OpenDash's own apps, from its tile.
  CatalogApp? _ownApp;
  int? _ownAppSize;
  (CatalogApp, String)? _rollbackApp;
  int? _rollbackSize;
  final _marked = <String>{};
  String? _scrolledTo;

  /// Store's "Installed" fold, shut until the rider opens it.
  bool _installedOpen = false;
  SheetApp? _removeAsk;

  bool get _overApp => widget.surface == AppSurface.overlay;

  /// The group, page and search, kept across a theme switch's remount
  /// (`DashAppsSheet`'s `ViewKeep`); over another app there is none. Held
  /// from the first build: a sheet fading out writes to the bucket it was
  /// opened with, not the next opening's.
  late final PageStorageBucket? _kept = _overApp ? null : PageStorage.maybeOf(context);
  late final AppIconCache _icons = ref.read(appIconCacheProvider);

  /// A tile asked for opens the Store, a flagged app's review Not trusted
  /// (once: the overlay sheet is opened without [AppLauncherOpen.open],
  /// which would put it back), anything else All. Not trusted is never
  /// opened by itself otherwise: a rider who had kept a flagged app found
  /// every opening on it, the 0.6 guide's Show me included (2026-12-07).
  AppsGroup _startGroup() {
    if (ref.read(appsFocusProvider) != null) return AppsGroup.store;
    if (ref.read(appsSectionProvider) == AppSection.warned) {
      _reviewTaken();
      return AppsGroup.notTrusted;
    }
    return AppsGroup.all;
  }

  void _reviewTaken() => Future.microtask(() {
        if (mounted && ref.read(appsSectionProvider) == AppSection.warned) ref.read(appsSectionProvider.notifier).set(AppSection.ride);
      });

  late final int _shownMicros = AnalyticsLogger.instance.monoMicros;

  @override
  void initState() {
    super.initState();
    // Over the dash, timed from the swipe or tap that asked for it to the
    // sheet's first frame (the overlay's is timed in Kotlin, from its window).
    final asked = ref.read(appLauncherOpenProvider.notifier).openedMicros;
    if (!_overApp && asked != null) {
      ref.read(appLauncherOpenProvider.notifier).openedMicros = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        logEvent('apps', 'sheet_open', {'ms': (AnalyticsLogger.instance.monoMicros - asked) ~/ 1000, 'surface': 'dash'});
      });
    }
    // Read now: the provider is not to be read from dispose.
    _shownMicros;
    _icons;
    _searchFocus.addListener(() {
      // Focus changes are applied after the frame, when the sheet may be gone.
      if (!mounted) return;
      ref.read(appsSearchFocusProvider.notifier).set(_searchFocus.hasFocus);
      setState(() {});
    });
    // Over an app, after the window's first frame is on screen: the reads
    // (a JNI usage query among them) would otherwise run while it is made.
    final overlaid = ref.read(appSurfaceProvider) == AppSurface.overlay;
    (overlaid ? overlayShown() : Future<void>.microtask(() {})).then((_) {
      if (!mounted) return;
      ref.read(appManagerProvider.notifier).refresh();
      ref.read(accessProvider.notifier).refresh();
      unawaited(ref.read(recentAppsProvider.notifier).refresh());
      if (_overApp) unawaited(ref.read(outsideAppsProvider.notifier).refresh());
    });
  }

  @override
  void dispose() {
    logEvent('apps', 'sheet_close', {
      'ms_open': (AnalyticsLogger.instance.monoMicros - _shownMicros) ~/ 1000,
      'icons': _icons.count,
      'surface': widget.surface.name,
    });
    _search.dispose();
    _searchFocus.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _setGroup(AppsGroup g) {
    uiTap('apps-group', {'group': g.name});
    _showGroup(g);
  }

  void _showGroup(AppsGroup g) {
    _search.clear();
    _searchFocus.unfocus();
    setState(() {
      _group = g;
      _page = 0;
    });
    if (_pages.hasClients) _pages.jumpToPage(0);
  }

  void _noteNew(Iterable<String> ids) {
    final fresh = ids.where((id) => !_marked.contains(id)).toList();
    if (fresh.isEmpty) return;
    _marked.addAll(fresh);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(newAppsProvider.notifier).seen(fresh);
    });
  }

  // --- Opening --------------------------------------------------------------

  void _openTile(SheetApp a) {
    HapticFeedback.lightImpact();
    if (identical(a, AppsSheet.dashboardTile)) {
      uiTap('apps-tile', {'id': 'dashboard'});
      unawaited(ref.read(overlaySheetProvider.notifier).dashboard());
      return;
    }
    if (identical(a, AppsSheet.themesTile)) {
      uiTap('apps-tile', {'id': 'themes'});
      ref.read(appsSheetActionsProvider).themes(widget.surface);
      return;
    }
    if (a.more != null) {
      uiTap('apps-get-more');
      _showGroup(AppsGroup.store);
      return;
    }
    final actions = ref.read(appsSheetActionsProvider);
    if (a.howTo) {
      uiTap('apps-tile', {'id': a.entry!.id, 'how_to': true});
      actions.howTo(widget.surface, a.entry!);
      return;
    }
    if (a.toInstall) {
      uiTap('apps-tile', {'id': a.entry!.id, 'to_install': true});
      _ownAppTap(a.entry!);
      return;
    }
    if (a.id == stockNavigationId && a.entry == null) {
      uiTap('apps-tile', {'id': stockNavigationId});
      _openNavigation();
      return;
    }
    uiTap('apps-tile', {'id': a.entry?.id ?? (a.warned != null ? 'flagged' : 'other')});
    final entry = a.entry;
    if (a.warned case final w?) {
      actions.warnedOpen(widget.surface, w);
    } else if (entry == null) {
      actions.launchOutside(widget.surface, a.installed!, id: 'other');
    } else if (entry.id == CatalogApp.stockDashboardId) {
      logModalShow('stock_dashboard_dialog', reason: 'user');
      setState(() => _stockDialog = true);
    } else if (entry.revoked) {
      logModalShow('app_revoked', reason: entry.id);
      setState(() => _revokedApp = entry);
    } else {
      _launchOrAsk(entry);
    }
  }

  /// A not-installed tile of OpenDash's own: its card; once downloaded,
  /// Android's installer; while it downloads or installs, its Store row,
  /// where Cancel is.
  void _ownAppTap(CatalogApp app) {
    final status = ref.read(appManagerProvider)[app.id] ?? AppStatus.notInstalled;
    if (status == AppStatus.queued || status == AppStatus.downloading || status == AppStatus.installing) {
      ref.read(appsFocusProvider.notifier).set(app.id);
      return;
    }
    if (status == AppStatus.ready && !ref.read(appFailuresProvider).containsKey(app.id)) {
      _install(app);
      return;
    }
    _ownAppLog(app, 'shown_card');
    setState(() {
      _ownApp = app;
      _ownAppSize = null;
    });
    ref.read(appManagerProvider.notifier).lookup(app).then((r) {
      if (mounted && _ownApp == app) setState(() => _ownAppSize = r?.size);
    });
  }

  void _ownAppLog(CatalogApp app, String action) => logEvent('apps', 'own_app_tile', {'id': app.id, 'action': action});

  void _ownAppInstall() {
    final app = _ownApp;
    if (app == null) return;
    _ownAppLog(app, 'install');
    setState(() => _ownApp = null);
    if (_handedOver(app, SheetHandOver.install)) return;
    final manager = ref.read(appManagerProvider.notifier);
    _withAccess(app, 'Before ${app.name} is installed', {Access.install},
        () => ref.read(appsSheetActionsProvider).fromSheet(widget.surface, () => manager.install(app, overApp: _overApp)));
  }

  void _ownAppNotNow() {
    final app = _ownApp;
    if (app == null) return;
    _ownAppLog(app, 'not_now');
    setState(() => _ownApp = null);
  }

  /// [entry], or first the card of what replaced it ([ReplacedCardNotifier]).
  void _launchOrAsk(CatalogApp entry) {
    final replacement = replacementOf(entry, appCatalog);
    if (replacement != null && ref.read(replacedCardProvider.notifier).ask(entry, replacement)) return;
    ref.read(appsSheetActionsProvider).launch(widget.surface, entry);
  }

  void _replacedGet() {
    final card = ref.read(replacedCardProvider.notifier).get();
    if (card == null) return;
    final app = card.replacement;
    final status = ref.read(appManagerProvider)[app.id] ?? AppStatus.notInstalled;
    // On its Store row, where its download and install show.
    ref.read(appsFocusProvider.notifier).set(app.id);
    setState(() => _group = AppsGroup.store);
    if (status == AppStatus.notInstalled || status == AppStatus.ready) _install(app);
  }

  void _replacedOpen() {
    final card = ref.read(replacedCardProvider.notifier).open();
    if (card != null) ref.read(appsSheetActionsProvider).launch(widget.surface, card.old);
  }

  void _replacedRemove() {
    final card = ref.read(replacedCardProvider.notifier).remove();
    if (card == null) return;
    final notifier = ref.read(removeAppsProvider.notifier);
    if (_overApp) {
      notifier.handOverOne(card.old.package);
    } else {
      unawaited(notifier.removeOne(card.old.package));
    }
  }

  /// Ola Maps where it was when a route runs or the rider is in the middle
  /// of it (owner, 2026-12-24: the picker's Search replaced a running
  /// route); else the picker, Open first; else the app as it opens.
  Future<void> _openNavigation() async {
    final notifier = ref.read(stockNavigationProvider.notifier);
    final support = ref.read(stockNavigationProvider) ?? await notifier.probe();
    if (!mounted) return;
    if (support.picks && !notifier.resumes) {
      logModalShow('navigation_picker', reason: 'user');
      setState(() => _navPicker = true);
    } else {
      ref.read(appsSheetActionsProvider).navigation(widget.surface, null);
    }
  }

  /// [go]: the picker's Open ([screen] null) or one of its screens.
  void _closeNavPicker(String button, {bool go = false, NavScreen? screen}) {
    logModalDismiss('navigation_picker', reason: 'user', extra: {'button': button});
    setState(() => _navPicker = false);
    if (go) ref.read(appsSheetActionsProvider).navigation(widget.surface, screen);
  }

  void _openRecent(String package) {
    HapticFeedback.lightImpact();
    uiTap('apps-recent');
    final actions = ref.read(appsSheetActionsProvider);
    final entry = appCatalog.where((a) => a.package == package).firstOrNull;
    // Opened once through the warning, a flagged app is in Recent: it goes
    // through the warning again, never one tap past it.
    final warned = ref.read(outsideAppsProvider).warned.where((w) => w.app.package == package).firstOrNull;
    final nav = ref.read(stockNavigationProvider);
    if (warned != null) {
      actions.warnedOpen(widget.surface, warned);
    } else if (nav != null && nav.openable && nav.package == package) {
      // Back where it was, through its service as from its tile.
      actions.navigation(widget.surface, null);
    } else if (entry != null) {
      _launchOrAsk(entry);
    } else {
      final app = ref.read(outsideAppsProvider.notifier).installed.where((a) => a.package == package).firstOrNull ??
          InstalledApp(package: package, label: package);
      actions.launchOutside(widget.surface, app, id: 'recent');
    }
  }

  bool _removable(SheetApp a) {
    final app = a.installed;
    if (app == null || AppsSheet.own(a)) return false;
    final read = ref.read(recentAppsProvider.notifier).lastRead;
    return removable(app, entry: a.entry, ime: read?.ime, launcher: read?.launcher);
  }

  /// A long press on a tile: Remove, through Android's own dialog, for an
  /// app the rider installed; a word on why not for the rest.
  void _askRemove(SheetApp a) {
    if (AppsSheet.own(a) || a.howTo || a.toInstall) return;
    HapticFeedback.mediumImpact();
    uiTap('apps-tile-hold', {'removable': _removable(a)});
    logModalShow('app_remove', reason: _removable(a) ? 'removable' : 'protected');
    setState(() => _removeAsk = a);
  }

  void _closeRemoveAsk(String button) {
    uiModalButton('app_remove', button);
    logModalDismiss('app_remove', reason: 'user', extra: {'button': button});
    setState(() => _removeAsk = null);
  }

  /// OpenDash may hand files to Android's installer.
  bool get _canInstall {
    try {
      return ref.read(platformServiceProvider).canInstallApks();
    } catch (_) {
      return false;
    }
  }

  void _withAccess(CatalogApp app, String title, Set<Access> required, VoidCallback go) {
    // Over another app the access prompt is the dashboard's: what is
    // required is there already (or the tap went to the dash), and the
    // rest waits for the dash.
    if (_overApp) {
      go();
      return;
    }
    ref.read(accessProvider.notifier).ask(
      title: title,
      accesses: [...required, if (!required.contains(Access.overlay)) Access.overlay, if (app.projection) Access.music, Access.front],
      required: required,
      scope: app.id,
      then: () {
        if (mounted) go();
      },
    );
  }

  void _confirm(CatalogApp app) {
    logModalShow('install_confirm', reason: app.id);
    setState(() {
      _confirmApp = app;
      _confirmSize = null;
    });
    ref.read(appManagerProvider.notifier).lookup(app).then((r) {
      if (mounted && _confirmApp == app) setState(() => _confirmSize = r?.size);
    });
  }

  void _closeRevoked(String button) {
    uiModalButton('app_revoked', button);
    logModalDismiss('app_revoked', reason: 'user', extra: {'button': button, 'id': _revokedApp?.id});
    setState(() => _revokedApp = null);
  }

  void _closeRollback(String button) {
    uiModalButton('app_rollback', button);
    logModalDismiss('app_rollback', reason: 'user', extra: {'button': button, 'id': _rollbackApp?.$1.id});
    setState(() => _rollbackApp = null);
  }

  void _closeStockDialog([String button = 'cancel']) {
    uiModalButton('stock_dashboard', button);
    logModalDismiss('stock_dashboard_dialog', reason: 'user', extra: {'button': button});
    setState(() => _stockDialog = false);
  }

  // --- Building -------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    _kept
      ?..writeState(context, _group, identifier: 'apps-group')
      ..writeState(context, _page, identifier: 'apps-page')
      ..writeState(context, _search.text, identifier: 'apps-search');
    // Asked for one app's card (the dashboard's "Get Maps"): the Store.
    ref.listen(appsFocusProvider, (_, focus) {
      if (focus != null) setState(() => _group = AppsGroup.store);
    });
    // A flagged app's card or notice asked for its review.
    ref.listen(appsSectionProvider, (_, section) {
      if (section != AppSection.warned) return;
      setState(() => _group = AppsGroup.notTrusted);
      _reviewTaken();
    });
    final theme = ref.watch(uiThemeProvider);
    final statuses = ref.watch(appManagerProvider);
    final beta = ref.watch(betaChannelProvider);
    final outside = ref.watch(outsideAppsProvider);
    final stockGone = ref.watch(stockMissingProvider) != null ||
        !ref.watch(scooterCapabilitiesProvider.select((c) => c.diagnostics(DiagMethod.execute)));
    final catalog = ref.watch(catalogProvider);
    final launchable = ref.read(outsideAppsProvider.notifier).installed;
    final onHeadUnit = {for (final a in launchable) a.package};
    final nav = ref.watch(stockNavigationProvider);
    // An unofficial build gets none of OpenDash's apps (official_build.dart).
    final withheld = ref.watch(catalogWithheldProvider);
    final tiles = [
      if (_overApp) AppsSheet.dashboardTile,
      AppsSheet.themesTile,
      ...sheetApps(
      catalog: catalog,
      present: (a) =>
          hasTile(statuses[a.id], launchable: onHeadUnit.contains(a.package)) &&
          !a.comingSoon &&
          a.shownWith(statuses[a.id], build: BuildInfo.number ?? 0, beta: beta),
      outside: outside,
      launchable: launchable,
      stock: !stockGone,
      howTo: (a) => a.offersHowTo(build: BuildInfo.number ?? 0, beta: beta),
      toInstall: withheld ? null : (a) => offeredFromTile(a, build: BuildInfo.number ?? 0, beta: beta),
      navigation: nav != null && nav.openable ? InstalledApp(package: nav.package, label: nav.name, system: true) : null,
    ),
    ];
    // Last, after Android Settings and the stock dashboard: the end of what
    // is on the scooter, and where to find the rest.
    final getMore = withheld
        ? null
        : getMoreTile(moreInStore(
            catalog: catalog,
            statuses: statuses,
            tiled: {for (final a in tiles) a.id},
            warned: {for (final w in outside.warned) w.app.package},
            build: BuildInfo.number ?? 0,
            beta: beta,
          ));
    final apps = [...tiles, ?getMore];
    final updates = catalog.where((a) => statuses[a.id] == AppStatus.updateAvailable).length;
    final hasFlagged = apps.any((a) => a.flagged);
    final group = !hasFlagged && _group == AppsGroup.notTrusted ? AppsGroup.all : _group;
    final query = _search.text;

    // The margin outside the Material, which takes every touch on it: a
    // tap beside the sheet goes to the backdrop under it, which closes it.
    return Padding(
      padding: const EdgeInsets.all(AppsSheet.margin),
      child: Material(
        type: MaterialType.transparency,
        child: DecoratedBox(
          key: const ValueKey('apps-sheet'),
          decoration: BoxDecoration(
            // Opaque: the cluster through it was busy and cost contrast.
            color: Color.lerp(theme.ink, theme.inkLift, 0.4)!,
            borderRadius: BorderRadius.circular(32),
            border: Border.all(color: theme.slate, width: 1.5),
          ),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppsSheet.pad),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(theme),
                    // While typing, the keyboard covers the lower half: the
                    // rows above the results stand aside so the matches show.
                    if (!_searchFocus.hasFocus) ...[
                      if (ref.watch(recentAppsProvider) case final recent?
                          when recent.isNotEmpty || ref.read(recentAppsProvider.notifier).kept.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _recentRow(theme, recent, ref.read(recentAppsProvider.notifier).kept),
                      ],
                      const SizedBox(height: 12),
                      _chips(theme, group, hasFlagged, updates),
                    ],
                    const SizedBox(height: 16),
                    Expanded(
                      child: ref.watch(removeAppsProvider.select((r) => r.open))
                          ? RemoveReviewPanel(surface: widget.surface)
                          : query.trim().isEmpty && group == AppsGroup.store
                          ? _store(statuses, catalog, beta)
                          : query.trim().isEmpty && group == AppsGroup.notTrusted && outside.warned.isNotEmpty
                              ? SingleChildScrollView(key: const PageStorageKey('apps-warned'), child: WarnedAppsList(apps: outside.warned))
                              : _grid(theme, shownIn(apps, group, query)),
                    ),
                  ],
                ),
              ),
              ..._dialogs(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(DashTheme theme) {
    final actions = ref.read(appsSheetActionsProvider);
    return SizedBox(
      height: DashTouch.min,
      child: Row(
        children: [
          if (_overApp) ...[
            _Button(
              key: const ValueKey('apps-sheet-dashboard'),
              label: 'Dashboard',
              icon: Icons.arrow_back_rounded,
              filled: true,
              height: DashTouch.min,
              onTap: () => actions.dashboard(widget.surface),
            ),
            // Only where something can press Android's Back: OpenDash's
            // Back service or the helper (audit 2026-12-12 I4).
            if (ref.read(overlaySheetProvider.notifier).canBack) ...[
              const SizedBox(width: 12),
              _Button(
                key: const ValueKey('apps-sheet-back'),
                label: 'Back',
                icon: Icons.undo_rounded,
                height: DashTouch.min,
                onTap: () => actions.back(widget.surface),
              ),
            ],
            const SizedBox(width: 20),
          ],
          Expanded(
            child: Container(
              key: const ValueKey('apps-sheet-search'),
              height: DashTouch.control,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                color: theme.ink,
                borderRadius: BorderRadius.circular(DashRadius.button),
                border: Border.all(color: theme.slate, width: 1.5),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 28, color: theme.ash),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('apps-sheet-search-field'),
                      controller: _search,
                      focusNode: _searchFocus,
                      // On touch Flutter keeps the field focused when the
                      // finger lands elsewhere, and the keyboard stays over
                      // the grid; the tap itself still reaches what it hit.
                      onTapOutside: (_) => _searchFocus.unfocus(),
                      onChanged: (_) => setState(() {
                        _page = 0;
                        if (_pages.hasClients) _pages.jumpToPage(0);
                      }),
                      style: DashText.value(24, color: theme.bone),
                      cursorColor: theme.bone,
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        isCollapsed: true,
                        hintText: 'Search apps',
                        hintStyle: DashText.caption(24, color: theme.ash),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          ..._memory(theme),
          const SizedBox(width: 20),
          _Button(
            key: const ValueKey('apps-sheet-close'),
            label: 'Close',
            icon: Icons.close_rounded,
            onTap: () {
              uiTap('apps-sheet-close');
              actions.close(widget.surface, 'close');
            },
          ),
        ],
      ),
    );
  }

  /// The head unit's free memory, quietly; in warning while low, with the
  /// app using most and its Close when that may be done now.
  List<Widget> _memory(DashTheme theme) {
    final low = ref.watch(lowMemoryProvider);
    final free = low?.availableMb ?? ref.watch(freeMemoryProvider);
    if (free == null) return const [];
    final notifier = ref.read(lowMemoryProvider.notifier);
    return [
      const SizedBox(width: 20),
      Text(
        '${LowMemory.sizeText(free)} free',
        key: const ValueKey('apps-sheet-memory'),
        style: low == null ? DashText.caption(20, color: theme.ash) : DashText.value(20, color: theme.warning),
      ),
      if (low != null && low.apps.isNotEmpty && notifier.canClose) ...[
        const SizedBox(width: 12),
        _Button(
          key: const ValueKey('apps-sheet-memory-close'),
          label: low.closeLabel,
          icon: Icons.memory_rounded,
          onTap: () {
            uiTap('apps-memory-close');
            unawaited(notifier.closeApps(from: 'apps'));
          },
        ),
      ],
    ];
  }

  Widget _recentRow(DashTheme theme, List<RecentApp> recent, List<RecentApp> kept) {
    final labels = {for (final a in ref.read(outsideAppsProvider.notifier).installed) a.package: a.label};
    // A catalogue app is named as its tile names it ("Weather", not
    // Android's "Breezy Weather").
    for (final a in appCatalog) {
      labels[a.package] = a.name;
    }
    final nav = ref.read(stockNavigationProvider);
    if (nav != null && nav.package.isNotEmpty) labels[nav.package] = nav.name;
    final notifier = ref.read(recentAppsProvider.notifier);
    return SizedBox(
      key: const ValueKey('apps-sheet-recent'),
      height: DashTouch.control,
      child: Row(
        children: [
          Text('Recent', style: DashText.title(22, color: theme.ash)),
          const SizedBox(width: 20),
          Expanded(
            child: ListView(
              key: const PageStorageKey('apps-recent'),
              scrollDirection: Axis.horizontal,
              children: [
                for (final r in [...kept, ...recent]..sort((a, b) => b.at.compareTo(a.at))) ...[
                  Container(
                    height: DashTouch.control,
                    padding: const EdgeInsets.only(left: 8),
                    decoration: BoxDecoration(
                      color: theme.ink,
                      borderRadius: BorderRadius.circular(DashRadius.button),
                      border: Border.all(color: theme.slate, width: 1),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GestureDetector(
                          key: ValueKey('apps-recent-${r.package}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _openRecent(r.package),
                          child: Row(
                            children: [
                              if (nav != null && r.package == nav.package)
                                const OlaMapsIcon(size: 44)
                              else
                                InstalledAppIcon(r.package, label: labels[r.package] ?? r.package, size: 44),
                              const SizedBox(width: 10),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 160),
                                child: Text(labels[r.package] ?? r.package,
                                    maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.value(20, color: theme.bone)),
                              ),
                            ],
                          ),
                        ),
                        GestureDetector(
                          key: ValueKey('apps-recent-close-${r.package}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            uiTap('apps-recent-close');
                            unawaited(notifier.close(r.package));
                          },
                          child: SizedBox(
                            width: DashTouch.control,
                            height: DashTouch.control,
                            child: Icon(Icons.close_rounded, size: 24, color: theme.ash),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          _Button(
            key: const ValueKey('apps-recent-close-all'),
            label: 'Close all',
            onTap: () {
              uiTap('apps-recent-close-all');
              unawaited(notifier.closeAll());
            },
          ),
        ],
      ),
    );
  }

  Widget _chips(DashTheme theme, AppsGroup group, bool hasFlagged, int updates) => SizedBox(
        height: DashTouch.control,
        child: Row(
          children: [
            for (final g in AppsGroup.values)
              if (g != AppsGroup.notTrusted || hasFlagged) ...[
                _Chip(
                  key: ValueKey('apps-group-${g.name}'),
                  label: g.label,
                  active: g == group && _search.text.trim().isEmpty,
                  warn: g == AppsGroup.notTrusted,
                  badge: g == AppsGroup.store && updates > 0 ? updates : null,
                  onTap: () => _setGroup(g),
                ),
                const SizedBox(width: 12),
              ],
          ],
        ),
      );

  Widget _grid(DashTheme theme, List<SheetApp> shown) {
    if (shown.isEmpty) {
      return Align(
        // Above the keyboard while typing.
        alignment: _searchFocus.hasFocus ? Alignment.topCenter : Alignment.center,
        child: Text(
          _search.text.trim().isEmpty ? 'No apps here yet.' : 'No app called "${_search.text.trim()}". The Store has more.',
          key: const ValueKey('apps-sheet-empty'),
          style: DashText.caption(22, color: theme.ash),
        ),
      );
    }
    final pages = (shown.length / AppsSheet.perPage).ceil();
    final page = _page.clamp(0, pages - 1);
    return Column(
      children: [
        Expanded(
          child: PageView.builder(
            controller: _pages,
            itemCount: pages,
            onPageChanged: (p) => setState(() => _page = p),
            itemBuilder: (context, p) {
              final slice = shown.skip(p * AppsSheet.perPage).take(AppsSheet.perPage).toList();
              return LayoutBuilder(
                builder: (context, box) {
                  final w = box.maxWidth / AppsSheet.perRow;
                  final h = box.maxHeight / AppsSheet.rows;
                  return Stack(
                    children: [
                      for (final (i, a) in slice.indexed)
                        Positioned(
                          left: (i % AppsSheet.perRow) * w,
                          top: (i ~/ AppsSheet.perRow) * h,
                          width: w,
                          height: h,
                          child: _Tile(app: a, onTap: () => _openTile(a), onLongPress: () => _askRemove(a)),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        ),
        SizedBox(
          height: DashTouch.control,
          child: Stack(
            children: [
              // A long press gives App info and Remove: said once, quietly,
              // when this page has one that can go and the scooter is stopped.
              if (!ref.watch(ridingLockoutProvider) &&
                  shown.skip(page * AppsSheet.perPage).take(AppsSheet.perPage).any(_removable))
                Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Text('Hold an app: App info or Remove',
                        key: const ValueKey('apps-remove-hint'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DashText.caption(DashType.floor, color: theme.ash)),
                  ),
                ),
              Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _Arrow(
                key: const ValueKey('apps-page-prev'),
                icon: Icons.chevron_left_rounded,
                enabled: page > 0,
                onTap: () => _pages.animateToPage(page - 1, duration: DashMotion.normal, curve: DashMotion.curve),
              ),
              const SizedBox(width: 16),
              for (var i = 0; i < pages; i++)
                Container(
                  key: ValueKey('apps-page-dot-$i'),
                  width: 12,
                  height: 12,
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: i == page ? theme.bone : theme.slate),
                ),
              const SizedBox(width: 16),
              _Arrow(
                key: const ValueKey('apps-page-next'),
                icon: Icons.chevron_right_rounded,
                enabled: page < pages - 1,
                onTap: () => _pages.animateToPage(page + 1, duration: DashMotion.normal, curve: DashMotion.curve),
              ),
            ],
          ),
            ],
          ),
        ),
      ],
    );
  }

  /// Store: what needs the rider first (updates, downloads, warnings),
  /// then what they can get, by section; what is installed and up to date
  /// is folded away (it is on the other tabs). Two columns of short rows.
  Widget _store(Map<String, AppStatus> statuses, List<CatalogApp> catalog, bool beta) {
    final wifi = ref.watch(vehicleProvider.select((v) => v.wifiConnected));
    final focus = ref.watch(appsFocusProvider);
    final fresh = ref.watch(newAppsProvider);
    final failures = ref.watch(appFailuresProvider);
    final manager = ref.read(appManagerProvider.notifier);
    final warned = {for (final w in ref.watch(outsideAppsProvider).warned) w.app.package};
    final shown = catalog
        .where((a) =>
            a.id != CatalogApp.stockDashboardId &&
            !warned.contains(a.package) &&
            (a.shownWith(statuses[a.id], build: BuildInfo.number ?? 0, beta: beta) || manager.rollbackPending(a.id)))
        .toList();
    _noteNew(shown.where((a) => fresh.contains(a.id)).map((a) => a.id));
    final theme = ref.watch(uiThemeProvider);
    AppStatus status(CatalogApp a) => statuses[a.id] ?? AppStatus.notInstalled;
    bool needsRider(CatalogApp a) {
      final s = status(a);
      return s == AppStatus.updateAvailable ||
          s == AppStatus.queued ||
          s == AppStatus.downloading ||
          s == AppStatus.installing ||
          s == AppStatus.ready ||
          failures.containsKey(a.id) ||
          (s.present && (a.revoked || manager.heldVersion(a.id) != null)) ||
          manager.rollbackPending(a.id);
    }

    final todo = [for (final a in shown) if (needsRider(a)) a];
    final installed = [for (final a in shown) if (!needsRider(a) && status(a).present) a];
    final getMore = [for (final a in shown) if (!needsRider(a) && !status(a).present) a];
    final updates = [for (final a in todo) if (status(a) == AppStatus.updateAvailable) a];
    final installedOpen = _installedOpen || installed.any((a) => a.id == focus);
    const gap = 16.0;

    Widget heading(String text, {Key? key, String? note, Widget? trailing}) => Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(text, key: key, style: DashText.title(24, color: theme.bone)),
              if (note != null) ...[
                const SizedBox(width: 16),
                Flexible(child: Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(20, color: theme.ash))),
              ] else
                const Spacer(),
              ?trailing,
            ],
          ),
        );

    return LayoutBuilder(
      builder: (context, box) {
        final width = (box.maxWidth - gap) / 2;
        Widget rows(List<CatalogApp> apps) => Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final app in apps)
                  if (focus == app.id && _scrolledTo != focus)
                    Builder(builder: (context) {
                      _scrolledTo = focus;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (context.mounted) Scrollable.ensureVisible(context, alignment: 0.3);
                      });
                      return _card(app, statuses, width, true);
                    })
                  else
                    _card(app, statuses, width, focus == app.id),
              ],
            );
        return SingleChildScrollView(
          key: const PageStorageKey('apps-store'),
          physics: const ClampingScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // On Wi-Fi there is nothing to say; off it, a download uses the scooter's data.
              if (!wifi)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Not on Wi-Fi. App downloads use mobile data and can be slow.',
                    key: const ValueKey('apps-wifi-hint'),
                    style: DashText.caption(20, color: DashColors.warning),
                  ),
                ),
              // Over an Android page, or before Android lets OpenDash install
              // apps, Install and Update go to the dashboard: said before the
              // tap takes the rider there.
              if (_overApp && !(_canInstall && ref.watch(outsideAppProvider) != null && manager.installsOverApp))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _canInstall
                        ? 'Install and Update open on the dashboard from here.'
                        : 'Install and Update open on the dashboard: Android asks there to let OpenDash install apps.',
                    key: const ValueKey('apps-install-on-dash'),
                    style: DashText.caption(20, color: theme.ash),
                  ),
                ),
              if (ref.watch(accessProvider.select((v) => v.missing.length)) case final off when off > 0) ...[
                const SizedBox(height: 12),
                Row(
                  key: const ValueKey('apps-access'),
                  children: [
                    Flexible(
                      child: Text(
                        off == 1 ? 'One thing OpenDash needs from Android is off' : '$off things OpenDash needs from Android are off',
                        style: DashText.caption(20, color: theme.ash),
                      ),
                    ),
                    const SizedBox(width: 20),
                    _Button(
                      key: const ValueKey('apps-access-review'),
                      label: 'Review',
                      onTap: () {
                        uiTap('apps-access');
                        ref.read(appsSheetActionsProvider).reviewAccess(widget.surface);
                      },
                    ),
                  ],
                ),
              ],
              if (todo.isNotEmpty) ...[
                heading(
                  updates.length == todo.length ? 'Updates · ${todo.length}' : 'Needs you · ${todo.length}',
                  key: const ValueKey('apps-store-section-todo'),
                  // Over another app an install's flows go to the dashboard,
                  // one at a time: each row keeps its own Update there.
                  trailing: updates.length > 1 && !_overApp
                      ? _Button(
                          key: const ValueKey('apps-update-all'),
                          label: 'Update all',
                          filled: true,
                          onTap: () {
                            uiTap('apps-update-all', {'count': updates.length});
                            _withAccess(updates.first, 'Before the apps are updated', {Access.install}, () {
                              for (final a in updates) {
                                manager.update(a);
                              }
                            });
                          },
                        )
                      : null,
                ),
                rows(todo),
              ],
              // An unofficial build gets none of OpenDash's apps: what is
              // installed stays below.
              if (ref.watch(catalogWithheldProvider)) ...[
                const SizedBox(height: 20),
                const CatalogWithheldCard(from: 'apps'),
              ] else
              for (final section in AppSection.values)
                if (getMore.where((a) => a.section == section).toList() case final apps when apps.isNotEmpty) ...[
                  heading(section.label, key: ValueKey('apps-store-section-${section.name}'), note: section.explainer),
                  rows(apps),
                ],
              if (installed.isNotEmpty) ...[
                const SizedBox(height: 12),
                GestureDetector(
                  key: const ValueKey('apps-store-installed'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    uiTap('apps-store-installed', {'open': !installedOpen});
                    setState(() => _installedOpen = !installedOpen);
                  },
                  child: SizedBox(
                    height: DashTouch.control,
                    child: Row(
                      children: [
                        Text('Installed · ${installed.length}', style: DashText.title(24, color: theme.bone)),
                        const SizedBox(width: 8),
                        Icon(installedOpen ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 32, color: theme.ash),
                        const SizedBox(width: 16),
                        Flexible(
                          child: Text('Up to date. Open them from the other tabs.',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(20, color: theme.ash)),
                        ),
                      ],
                    ),
                  ),
                ),
                if (installedOpen) ...[const SizedBox(height: 8), rows(installed)],
              ],
            ],
          ),
        );
      },
    );
  }

  /// Over another app, anything beyond opening goes to the dashboard
  /// (spec §8.3): the flows there need the whole screen. Installing and
  /// updating stay over an app (the installer opens over it), unless
  /// Android's "Install unknown apps" switch is still off (that page hides
  /// the sheet and is answered from the dashboard) or what is under the
  /// sheet is one of Android's own pages.
  bool _handedOver(CatalogApp app, SheetHandOver then) {
    if (!_overApp) return false;
    final installs = then == SheetHandOver.install || then == SheetHandOver.update;
    if (installs && _canInstall && ref.read(appManagerProvider.notifier).installsOverApp) return false;
    ref.read(appsSheetActionsProvider).toDash(focus: app.id, then: then, id: app.id);
    return true;
  }

  /// A Store row's Install, and a replaced app's Get.
  void _install(CatalogApp app) {
    if (_handedOver(app, SheetHandOver.install)) return;
    if (ref.read(appManagerProvider)[app.id] == AppStatus.ready) {
      final manager = ref.read(appManagerProvider.notifier);
      ref.read(appsSheetActionsProvider).fromSheet(widget.surface, () => manager.install(app, overApp: _overApp));
    } else {
      _withAccess(app, 'Before ${app.name} is installed', {Access.install}, () => _confirm(app));
    }
  }

  Widget _card(CatalogApp app, Map<String, AppStatus> statuses, double width, bool focused) {
    final manager = ref.read(appManagerProvider.notifier);
    final actions = ref.read(appsSheetActionsProvider);
    bool handedOver(SheetHandOver then) => _handedOver(app, then);
    final replacement = replacementOf(app, appCatalog);

    return AppCard(
      key: ValueKey('app-${app.id}'),
      app: app,
      width: width,
      focused: focused,
      isNew: _marked.contains(app.id),
      status: statuses[app.id] ?? AppStatus.notInstalled,
      onInstall: app.comingSoon
          ? null
          : () {
              uiTap('app-install', {'id': app.id, if (statuses[app.id] == AppStatus.ready) 'ready': true});
              _install(app);
            },
      onLaunch: app.comingSoon
          ? null
          : () {
              uiTap('app-tile', {'id': app.id});
              _launchOrAsk(app);
            },
      replacedBy: replacement == null ? null : (replacement.appName.isEmpty ? replacement.name : replacement.appName),
      onCancel: () {
        uiTap('app-cancel', {'id': app.id});
        manager.cancel(app);
      },
      onUpdate: () {
        uiTap('app-update', {'id': app.id});
        if (handedOver(SheetHandOver.update)) return;
        _withAccess(app, 'Before ${app.name} is updated', {Access.install}, () => actions.fromSheet(widget.surface, () => manager.update(app, overApp: _overApp)));
      },
      failure: ref.watch(appFailuresProvider)[app.id],
      onRetry: () {
        uiTap('app-retry', {'id': app.id});
        if (handedOver(SheetHandOver.install)) return;
        _withAccess(app, 'Before ${app.name} is installed', {Access.install}, () => actions.fromSheet(widget.surface, () => manager.install(app, overApp: _overApp)));
      },
      newerVersion: manager.newerVersion(app.id),
      heldVersion: manager.heldVersion(app.id),
      rollbackVersion: manager.rollbackVersion(app.id),
      noFixYet: manager.noFixYet(app.id),
      onRollback: (version) {
        uiTap('app-rollback', {'id': app.id});
        if (handedOver(SheetHandOver.rollback)) return;
        _withAccess(app, 'Before ${app.name} is installed', {Access.install}, () {
          logModalShow('app_rollback', reason: app.id);
          setState(() {
            _rollbackApp = (app, version);
            _rollbackSize = null;
          });
          manager.lookup(app).then((r) {
            if (mounted && _rollbackApp?.$1 == app) setState(() => _rollbackSize = r?.size);
          });
        });
      },
      onRevoked: () {
        uiTap('app-revoked', {'id': app.id});
        if (handedOver(SheetHandOver.remove)) return;
        logModalShow('app_revoked', reason: app.id);
        setState(() => _revokedApp = app);
      },
    );
  }

  List<Widget> _dialogs() {
    final wifi = ref.watch(vehicleProvider.select((v) => v.wifiConnected));
    final manager = ref.read(appManagerProvider.notifier);
    return [
      if (_confirmApp case final app?)
        Positioned.fill(
          child: ConfirmCard(
            width: 420,
            title: 'Install ${app.name}?',
            body: 'The newest ${app.appName.isEmpty ? app.name : app.appName} release will be '
                "downloaded from ${app.source} and checked against its developer's signing key "
                'before it is installed.\n'
                '${_confirmSize == null ? '' : 'The download is ${megabytes(_confirmSize!)}.\n'}'
                '${wifi ? '' : 'You are not on Wi-Fi: the download may fail on mobile data.\n'}'
                '${app.license} license.',
            primaryLabel: 'Install',
            onPrimary: () {
              logModalDismiss('install_confirm', reason: 'user', extra: {'button': 'install', 'id': app.id});
              setState(() => _confirmApp = null);
              ref.read(appsSheetActionsProvider).fromSheet(widget.surface, () => manager.install(app, overApp: _overApp));
            },
            secondaryLabel: 'Cancel',
            onSecondary: () {
              logModalDismiss('install_confirm', reason: 'user', extra: {'button': 'cancel', 'id': app.id});
              setState(() => _confirmApp = null);
            },
          ),
        ),
      if (_ownApp case final app?)
        Positioned.fill(
          child: OwnAppInstallCard(
            app: app,
            older: [
              for (final o in appCatalog)
                if (o.replacedBy == app.id && (ref.watch(appManagerProvider)[o.id]?.present ?? false)) o.appName.isEmpty ? o.name : o.appName,
            ].firstOrNull,
            size: _ownAppSize,
            wifi: wifi,
            onInstall: _ownAppInstall,
            onNotNow: _ownAppNotNow,
          ),
        ),
      if (_revokedApp case final app?)
        Positioned.fill(
          key: const ValueKey('revoked-dialog'),
          child: ConfirmCard(
            width: 520,
            title: 'Remove ${app.name}',
            titleColor: DashColors.warning,
            body: '${app.name} has been taken off OpenDash\'s list of apps because it can no longer be trusted. '
                'It gets no more updates, and it is safest to remove it.\n\n'
                'Remove asks for your passcode, then opens its page in Android. Tap Uninstall there.',
            primaryLabel: 'Remove',
            onPrimary: () {
              _closeRevoked('remove');
              if (_overApp) {
                ref.read(appsSheetActionsProvider).toDash(focus: app.id, then: SheetHandOver.remove, id: app.id);
              } else {
                manager.openAppInfo(app);
              }
            },
            secondaryLabel: 'Not now',
            onSecondary: () => _closeRevoked('not_now'),
          ),
        ),
      if (_rollbackApp case (final app, final version))
        Positioned.fill(
          key: const ValueKey('rollback-dialog'),
          child: ConfirmCard(
            width: 520,
            title: 'Go back to $version',
            titleColor: DashColors.warning,
            body: ('Going back removes ${app.name} and its data, then installs $version.\n'
                    '${_rollbackSize == null ? '' : 'The download is ${megabytes(_rollbackSize!)}.\n'}'
                    '${wifi ? '' : 'You are not on Wi-Fi: the download may fail on mobile data.'}')
                .trimRight(),
            primaryLabel: 'Go back',
            onPrimary: () {
              _closeRollback('go_back');
              manager.rollback(app);
            },
            secondaryLabel: 'Cancel',
            onSecondary: () => _closeRollback('cancel'),
          ),
        ),
      if (_removeAsk case final a?)
        Positioned.fill(
          key: const ValueKey('app-remove-dialog'),
          child: _removable(a)
              ? ConfirmCard(
                  width: 520,
                  title: 'Remove ${a.label}?',
                  body: 'Android asks you to confirm, then removes the app and everything it keeps on the scooter. '
                      'App info opens Android\'s page for it: storage, permissions, Force stop.',
                  primaryLabel: 'Remove',
                  extraLabel: 'App info',
                  onExtra: () {
                    _closeRemoveAsk('app_info');
                    ref.read(appsSheetActionsProvider).appInfo(widget.surface, a.package!);
                  },
                  onPrimary: () {
                    _closeRemoveAsk('remove');
                    final notifier = ref.read(removeAppsProvider.notifier);
                    if (_overApp) {
                      notifier.handOverOne(a.package!);
                    } else {
                      notifier.removeOne(a.package!);
                    }
                  },
                  secondaryLabel: 'Cancel',
                  onSecondary: () => _closeRemoveAsk('cancel'),
                )
              : ConfirmCard(
                  width: 520,
                  title: '${a.label} stays',
                  body: 'OpenDash does not remove itself, its helper, the scooter\'s own software, '
                      'Android\'s apps, the keyboard or the home screen.',
                  primaryLabel: 'Got it',
                  onPrimary: () => _closeRemoveAsk('ok'),
                ),
        ),
      if (ref.watch(replacedCardProvider) case final card? when (ref.watch(appManagerProvider)[card.old.id]?.present ?? false))
        Positioned.fill(
          child: ReplacedAppCard(
            card: card,
            bothInstalled: ref.watch(appManagerProvider)[card.replacement.id]?.present ?? false,
            onGet: _replacedGet,
            onOpen: _replacedOpen,
            onRemove: _replacedRemove,
            onDismiss: () => ref.read(replacedCardProvider.notifier).dismiss(),
          ),
        ),
      if (!_overApp) const Positioned.fill(child: WarnedOpenScreen()),
      if (_navPicker)
        if (ref.watch(stockNavigationProvider) case final nav? when nav.picks)
        Positioned.fill(
          key: const ValueKey('navigation-picker-dialog'),
          child: NavigationPicker(
            support: nav,
            onOpen: () {
              uiTap('navigation-pick', {'screen': 'open'});
              _closeNavPicker('open', go: true);
            },
            onPick: (screen) {
              uiTap('navigation-pick', {'screen': screen.name});
              _closeNavPicker('pick', go: true, screen: screen);
            },
            onCancel: () => _closeNavPicker('cancel'),
          ),
        ),
      if (_stockDialog)
        Positioned.fill(
          key: const ValueKey('stock-dashboard-dialog'),
          child: ConfirmCard(
            width: 520,
            title: 'Stock dashboard',
            body: 'Launches the original stock dashboard.\n\n'
                'To return to OpenDash: tap "← OpenDash" at the top of the screen. '
                'Restarting the scooter (stock Settings → Reboot Scooter) also '
                'brings OpenDash back, button or no button.',
            primaryLabel: 'Open stock dashboard',
            onPrimary: () {
              _closeStockDialog('open_stock');
              ref.read(appsSheetActionsProvider).openStock(widget.surface);
            },
            secondaryLabel: 'Cancel',
            onSecondary: _closeStockDialog,
          ),
        ),
    ];
  }
}

/// One app: its own icon (or the catalogue's glyph), its name under it,
/// and a warning mark when OpenDash does not trust it.
class _Tile extends ConsumerWidget {
  const _Tile({required this.app, required this.onTap, required this.onLongPress});
  final SheetApp app;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    final entry = app.entry;
    final status = entry == null ? null : ref.watch(appManagerProvider.select((m) => m[entry.id]));
    final busy = status == AppStatus.queued || status == AppStatus.downloading || status == AppStatus.installing;
    final progress = entry == null ? null : ref.watch(appDownloadProgressProvider.select((m) => m[entry.id]));
    final failed = app.toInstall && ref.watch(appFailuresProvider.select((m) => m.containsKey(entry!.id)));
    // Not installed yet: what a tap does, or how far the install has got.
    final toInstall = !app.toInstall
        ? null
        : failed
            ? 'Tap to try again'
            : switch (status) {
                AppStatus.queued => 'Waiting…',
                AppStatus.downloading => progress == null ? 'Downloading…' : 'Downloading ${(progress * 100).floor()}%',
                AppStatus.ready => 'Ready to install',
                AppStatus.installing => 'Installing…',
                _ => 'Tap to install',
              };
    // A banner over the dash pushes the sheet down and leaves a row a
    // little less than the full icon and its name: the icon gives way,
    // the name (20 px, the floor) does not.
    return LayoutBuilder(builder: (context, box) {
    // A second line under the name: how to get it, or the mark that says
    // what is wrong with it (owner, 2026-12-24: Brave's retirement went
    // unseen behind a plain tile).
    final mark = app.flagged
        ? ('Not trusted', theme.critical, 'warn')
        : app.replaced
            ? ('Replaced', theme.warning, 'replaced')
            : null;
    final more = app.more;
    final size = (box.maxHeight - _labelRoom - (app.howTo || toInstall != null || mark != null || more != null ? _captionRoom : 0)).clamp(48.0, AppsSheet.icon);
    // The way back: the gauge the island's Dashboard key shows, not a
    // letter (OpenDash is not in Android's own list of app icons).
    final dashboard = identical(app, AppsSheet.dashboardTile);
    final themes = identical(app, AppsSheet.themesTile);
    final icon = app.id == stockNavigationId
        ? OlaMapsIcon(size: size)
        : !dashboard && !themes && more == null && (app.installed != null || entry == null)
        ? InstalledAppIcon(app.package ?? app.id, label: app.label, size: size)
        : Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: theme.ink,
              borderRadius: BorderRadius.circular(DashRadius.button),
              border: Border.all(color: theme.slate, width: 1.5),
            ),
            child: Center(
              child: dashboard || themes
                  ? Icon(dashboard ? Icons.speed_rounded : Icons.palette_outlined, key: ValueKey('apps-tile-${app.id}-icon'), color: theme.bone, size: size * 52 / AppsSheet.icon)
                  : more != null
                  ? StoreMoreIcon(key: ValueKey('apps-tile-${app.id}-icon'), color: theme.bone, size: size * 52 / AppsSheet.icon)
                  : AppIcon(app: entry!, color: theme.bone, size: size * 52 / AppsSheet.icon),
            ),
          );
    final shownIcon = app.toInstall ? Opacity(opacity: 0.55, child: icon) : icon;
    return GestureDetector(
      key: ValueKey('apps-tile-${app.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: size + 16,
            height: size,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                shownIcon,
                // Not on the scooter yet: a download mark where a flagged
                // app has its warning.
                if (app.toInstall && !busy)
                  Positioned(
                    key: ValueKey('apps-tile-get-${app.id}'),
                    right: 0,
                    top: -6,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(color: theme.bone, shape: BoxShape.circle, border: Border.all(color: theme.ink, width: 2)),
                      child: Icon(Icons.download_rounded, size: 22, color: theme.ink),
                    ),
                  ),
                // An update on its way: its share under the icon, or a
                // running bar while the size is not known or it installs.
                if (busy)
                  Positioned(
                    key: ValueKey('apps-tile-progress-${app.id}'),
                    left: 8,
                    right: 8,
                    bottom: -10,
                    child: status == AppStatus.downloading && progress != null
                        ? DownloadBar(progress)
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(minHeight: 6, color: theme.bone, backgroundColor: theme.slate),
                          ),
                  ),
                if (app.flagged)
                  Positioned(
                    key: ValueKey('apps-tile-warn-${app.id}'),
                    right: 0,
                    top: -6,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(color: theme.critical, shape: BoxShape.circle, border: Border.all(color: theme.ink, width: 2)),
                      child: Icon(Icons.priority_high_rounded, size: 22, color: theme.ink),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(app.label,
                maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: DashText.value(20, color: theme.bone)),
          ),
          if (app.howTo)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text('How to install',
                  key: ValueKey('apps-tile-how-to-${app.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: DashText.caption(DashType.floor, color: theme.ash)),
            ),
          if (more != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(moreInStoreCaption(more),
                  key: const ValueKey('apps-tile-more-count'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: DashText.caption(DashType.floor, color: theme.ash)),
            ),
          if (toInstall != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(toInstall,
                  key: ValueKey('apps-tile-install-${app.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: DashText.caption(DashType.floor, color: theme.ash)),
            ),
          if (mark case (final text, final color, final kind))
            Padding(
              padding: const EdgeInsets.only(top: 2, left: 6, right: 6),
              child: MarkChip(key: ValueKey('apps-mark-$kind-${app.id}'), label: text, color: color, ink: theme.ink),
            ),
        ],
      ),
    );
    });
  }

  /// The gap and one line of the 20 px name under the icon.
  static const _labelRoom = 8.0 + 28.0;

  /// The how-to, to-install or Get more tile's second line, or its mark, at the text floor.
  static const _captionRoom = 30.0;
}

class _Button extends ConsumerWidget {
  const _Button({super.key, required this.label, required this.onTap, this.icon, this.filled = false, this.height = DashTouch.control});
  final String label;
  final IconData? icon;
  final bool filled;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    final ink = filled ? theme.ink : theme.bone;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Container(
        height: height,
        constraints: const BoxConstraints(minWidth: DashTouch.min),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(
          color: filled ? theme.bone : theme.ink,
          borderRadius: BorderRadius.circular(DashRadius.button),
          border: filled ? null : Border.all(color: theme.slate, width: 1.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[Icon(icon, size: 26, color: ink), const SizedBox(width: 8)],
            Text(label, style: DashText.value(22, color: ink)),
          ],
        ),
      ),
    );
  }
}

class _Chip extends ConsumerWidget {
  const _Chip({super.key, required this.label, required this.active, required this.onTap, this.warn = false, this.badge});
  final String label;
  final bool active;
  final bool warn;
  final int? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    final ink = active ? theme.ink : (warn ? DashColors.warning : theme.bone);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        height: DashTouch.control,
        constraints: const BoxConstraints(minWidth: DashTouch.min),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(
          color: active ? theme.bone : theme.ink,
          borderRadius: BorderRadius.circular(DashRadius.button),
          border: active ? null : Border.all(color: warn ? DashColors.warning.withValues(alpha: 0.7) : theme.slate, width: 1.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (warn) ...[Icon(Icons.warning_rounded, size: 22, color: ink), const SizedBox(width: 8)],
            Text(label, style: DashText.value(22, color: ink)),
            if (badge case final n?) ...[
              const SizedBox(width: 10),
              Container(
                key: const ValueKey('apps-store-badge'),
                constraints: const BoxConstraints(minWidth: 30),
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(color: DashColors.warning, borderRadius: BorderRadius.circular(DashRadius.button)),
                alignment: Alignment.center,
                child: Text('$n', style: DashText.value(20, color: const Color(0xFF14161A))),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Arrow extends ConsumerWidget {
  const _Arrow({super.key, required this.icon, required this.enabled, required this.onTap});
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled
          ? () {
              HapticFeedback.selectionClick();
              uiTap('apps-page');
              onTap();
            }
          : null,
      child: SizedBox(
        width: DashTouch.min,
        height: DashTouch.control,
        child: Icon(icon, size: 40, color: enabled ? theme.bone : theme.slate),
      ),
    );
  }
}

/// The sheet over the dash while [appLauncherOpenProvider] says so: on
/// the dash's blurred still, under the alert banner and the call bar.
/// A tap beside it, or a swipe down on it, closes it.
class DashAppsSheet extends ConsumerWidget {
  const DashAppsSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(appLauncherOpenProvider);
    final shift = ref.watch(alertBannerShiftProvider) + ref.watch(callBarShiftProvider);
    final bottom = ref.watch(stripAtBottomProvider);
    void close() => ref.read(appLauncherOpenProvider.notifier).close();
    return ViewKeep(
      id: 'apps',
      reset: open,
      child: AnimatedSwitcher(
        duration: DashMotion.normal,
        reverseDuration: DashMotion.fast,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, anim) => SheetEntrance(animation: anim, fromBottom: bottom, child: child),
        child: !open
            ? const SizedBox.shrink()
            : Stack(
                key: const ValueKey('dash-apps-sheet'),
                fit: StackFit.expand,
                children: [
                  AppsSheetBackdrop(surface: AppSurface.dash, onTap: close),
                  // Clear of the status strip, which stays over every page.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: shift + (bottom ? 0 : StatusBar.height - AppsSheet.margin),
                    bottom: bottom ? StatusBar.height - AppsSheet.margin : 0,
                    child: EdgeSwipe(
                      target: 'apps-swipe-down',
                      down: true,
                      claim: true,
                      onSwipe: () {
                        uiSwipe('apps-swipe-down');
                        close();
                      },
                      child: const AppsSheet(surface: AppSurface.dash),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// The root over another app: the one engine draws only this, on
/// transparent, laid out on the 1280x768 canvas like the dash. A tap on
/// the tint beside the sheet closes it.
/// Built by the app's root, outside its Navigator: the Overlay here is
/// what the search field's text selection needs above it.
class OverlayAppsSheet extends StatefulWidget {
  const OverlayAppsSheet({super.key});

  @override
  State<OverlayAppsSheet> createState() => _OverlayAppsSheetState();
}

class _OverlayAppsSheetState extends State<OverlayAppsSheet> {
  final _entry = OverlayEntry(builder: (_) => const _OverlaySheetBody());

  @override
  void dispose() {
    _entry
      ..remove()
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

class _OverlaySheetBody extends ConsumerWidget {
  const _OverlaySheetBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => ref.read(overlaySheetProvider.notifier).touched(),
        child: Material(
        type: MaterialType.transparency,
        // Its own window over an app: nothing animated it in, so it popped
        // up at once after a pull or the Apps key (owner, 2026-12-06).
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: DashMotion.normal,
          curve: Curves.easeOutCubic,
          builder: (context, t, child) => SheetEntrance(animation: AlwaysStoppedAnimation(t), child: child!),
          child: Center(
          child: FittedBox(
            child: SizedBox(
              width: 1280,
              height: 768,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AppsSheetBackdrop(
                    surface: AppSurface.overlay,
                    onTap: () => ref.read(appsSheetActionsProvider).close(AppSurface.overlay, 'outside'),
                  ),
                  const SettingsLookScope(child: AppsSheet(surface: AppSurface.overlay)),
                ],
              ),
            ),
          ),
        ),
        ),
        ),
      );
}


/// How the Apps sheet comes in, over the dash and over an app alike: it
/// fades in, settles from slightly smaller, and moves in a little from the
/// edge it was pulled from.
class SheetEntrance extends StatelessWidget {
  const SheetEntrance({super.key, required this.animation, this.fromBottom = false, required this.child});

  final Animation<double> animation;
  final bool fromBottom;
  final Widget child;

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(begin: Offset(0, fromBottom ? 0.04 : -0.04), end: Offset.zero).animate(animation),
          child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(animation), child: child),
        ),
      );
}
