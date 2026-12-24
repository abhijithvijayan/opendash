import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../constants.dart' show openDashProjectionPackages;
import '../models/app_catalog.dart';
import '../models/vehicle_data.dart';
import '../providers/vehicle_provider.dart';
import '../providers/vehicle_commands.dart' show hillHoldNoticeId;
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart' show RecentApp;
import '../services/prefs_service.dart';
import '../theme/colors.dart';
import 'helper_status.dart';
import '../theme/signal_colors.dart';
import 'access_state.dart';
import 'alert_state.dart';
import 'apps_sheet_state.dart';
import 'apps_passcode.dart';
import 'apps_state.dart';
import 'crash_recovery.dart';
import 'format_settings.dart';
import '../themes/engine/core_kit.dart' show socPrecise;
import '../themes/engine/readouts.dart' show parkAssistModeLabel;
import 'backup_controls.dart';
import 'island_guide.dart';
import 'low_memory.dart';
import 'last_known.dart';
import 'prompt_surface.dart';
import 'range_readout.dart';
import 'recent_apps.dart';
import 'terms.dart';
import 'riding_lockout.dart';
import 'safety_screen.dart';
import 'safety_watchdog.dart';
import 'settings_state.dart';
import 'theme_state.dart';
import 'toast_state.dart';

/// Shown over the Diagnostics tab while riding. Diagnostics is the one
/// OpenDash screen allowed to stay open on the move (you open it stopped,
/// then ride — it never opens while moving); the full-screen tab covers the
/// dial, so the island floats the speedo on top, the same way it does over a
/// projection app. Not a real installed app — it only gives [_derive] an app
/// context so the island will render over our own screen.
const _diagnosticsRideApp = CatalogApp(
  id: 'diagnostics-ride',
  name: 'Diagnostics',
  package: '',
  description: '',
  releaseUrl: '',
  license: '',
);

/// The Kotlin side of the island (`DashIsland.kt`): it draws what it is
/// sent and reports what it showed, or hands it to OpenDash Helper to draw
/// (`HelperBridge.kt`; the same `IslandWindow.kt` either way).
abstract class IslandBridge {
  set onEvent(void Function(String method, Map<Object?, Object?> args)? handler);
  void set(Map<String, Object?> model);
  void hide(String reason);
  void ping();

  /// What OpenDash Helper is told (`HelperBridge.kt`): locked, moving, in
  /// front, the theme's colours and the projection apps' packages.
  void helper(Map<String, Object?> state);
}

class ChannelIslandBridge implements IslandBridge {
  static const _channel = MethodChannel('in.abhijithvijayan.opendash.island');

  @override
  set onEvent(void Function(String method, Map<Object?, Object?> args)? handler) {
    // No binding in a plain provider test.
    try {
      _channel.setMethodCallHandler(handler == null
          ? null
          : (call) async => handler(call.method, (call.arguments as Map?) ?? const {}));
    } catch (_) {}
  }

  @override
  void set(Map<String, Object?> model) => _send('set', model);

  @override
  void hide(String reason) => _send('hide', {'reason': reason});

  @override
  void ping() => _send('ping', null);

  @override
  void helper(Map<String, Object?> state) => _send('helper_state', state);

  void _send(String method, Object? args) {
    try {
      _channel.invokeMethod<void>(method, args).catchError((Object e) {
        logEvent('island', 'channel_error', {'method': method, 'error': e.toString()});
      });
    } catch (_) {}
  }
}

class NoIslandBridge implements IslandBridge {
  @override
  set onEvent(void Function(String method, Map<Object?, Object?> args)? handler) {}
  @override
  void set(Map<String, Object?> model) {}
  @override
  void hide(String reason) {}
  @override
  void ping() {}
  @override
  void helper(Map<String, Object?> state) {}
}

final islandBridgeProvider = Provider<IslandBridge>(
    (_) => !kIsWeb && defaultTargetPlatform == TargetPlatform.android ? ChannelIslandBridge() : NoIslandBridge());

/// What the island draws, as sent to Kotlin. Two models with the same
/// content are equal whatever their sequence number.
class IslandModel {
  IslandModel(this.seq, this.content) : _key = jsonEncode(content);
  final int seq;
  final Map<String, Object?> content;
  final String _key;

  String get state => content['state']! as String;
  Map<String, Object?>? get attention => content['att'] as Map<String, Object?>?;
  bool get critical => attention?['priority'] == 'critical' && attention?['kind'] != 'toast';

  /// With a countdown (`ends_at`, in [DashIsland.nowMs]), the clock's
  /// reading as it goes, which Kotlin turns into its own (`IslandModel.onUptime`).
  Map<String, Object?> toMap() => {
        ...content,
        'seq': seq,
        'autoTuck': true,
        if (content['ends_at'] != null) 'now': DashIsland.nowMs,
      };

  bool sameContent(IslandModel? other) => other != null && other._key == _key;
}

/// The mock build's island preview (`lib/dev/island_preview.dart`): the
/// stand-in background it is drawn over, or null when it is off. While it is
/// on, the island behaves as if CarPlay were in front.
final islandPreviewProvider = NotifierProvider<IslandPreviewMode, String?>(IslandPreviewMode.new);

class IslandPreviewMode extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? background) => state = background;
}

final dashIslandProvider = NotifierProvider<DashIsland, IslandModel?>(DashIsland.new);

/// Decides what the island over another app shows. Every rule is the
/// dashboard's own: this only picks from the providers that already hold
/// them, and every tap calls the method the dashboard's control calls.
/// What the Apps sheet opens over ([DashIsland]): the app, Android Settings
/// where its pages may hide the sheet, or a page that always hides it (the
/// dash brings the sheet instead).
enum AppsOver { app, settings, dash }

class DashIsland extends Notifier<IslandModel?> {
  static const tuckAfter = Duration(seconds: 5);
  static const panelAutoClose = Duration(seconds: 8);
  static const panelAutoCloseMoving = Duration(seconds: 5);

  /// A panel the rider opened this recently stays when the scooter starts
  /// or stops moving (on the move it closes after [panelAutoCloseMoving]
  /// as any other). The owner tapped it open 20 ms after rolling off and
  /// the ride's start shut it 0.4 s later (2026-12-24, 13:35:38).
  static const panelKeptAfterOpen = Duration(seconds: 3);

  /// Moving again within this of stopping is the same ride: an open panel
  /// is not closed for it. In traffic the scooter stops and goes every few
  /// seconds, and each start closed what the rider had just opened.
  static const shortStop = Duration(seconds: 10);

  /// A touch on the app this soon after the panel opened is not the rider
  /// closing it: over OpenPlay the panel closed 0.1 to 0.9 s after the pull
  /// or tap that opened it, with no tap of the rider's on the app
  /// (2026-12-24, four times in 25 s). Most likely the rest of the rider's
  /// own press, which the scooter's screen splits into several, landing
  /// beside the island as it grows.
  static const outsideGrace = Duration(seconds: 1);

  /// A tap on the island this soon after a tap or pull opened or closed
  /// the panel is the same press, split by the scooter's screen: over
  /// OpenPlay the panel flipped open and shut on taps 98 to 751 ms apart
  /// while the owner was holding the island (2026-12-24, 18:21).
  static const toggleGrace = Duration(milliseconds: 800);
  static const volumeFor = Duration(seconds: 2);
  static const confirmWithin = Duration(seconds: 1);
  static const keepAliveEvery = Duration(seconds: 1);

  /// The last of [tuckAfter] says "Tucking away" (the owner did not know
  /// when the island would go, 2026-12-06).
  static const tuckWarning = Duration(seconds: 1);

  /// For the first [tuckHintsShown] idle tucks, the last [tuckHintFor] also
  /// say how to bring the island back, after [tuckWarning] of "Tucking away".
  /// The hint comes on top of [tuckAfter] less [tuckWarning] of quiet, as
  /// without one: taken from it, a new rider saw the way-back row for 2 s
  /// (audit 2026-12-12 I6).
  static const tuckHintFor = Duration(seconds: 3);
  static const tuckHintsShown = 3;

  /// A hold on the move picks nothing up: the island says so this long.
  static const heldMovingFor = Duration(seconds: 2);
  static const heldMovingText = 'Move it when stopped';
  static const tuckingText = 'Tucking away';

  /// Dart's clock for the model's deadlines, in ms.
  static int get nowMs => AnalyticsLogger.instance.monoMicros ~/ 1000;

  /// Why Kotlin removes the window without being told: Dart was silent for
  /// 10 s (`DashIsland.kt`), or the display supply was cut
  /// (`VehicleChannel.publish`).
  static const removedByKotlin = {'dart_silent', 'display_off'};

  /// Apps on the open panel's bottom row, beside the way back and Back: at
  /// three each button is still about 112 px wide on the 680 px panel.
  static const appsShown = 3;

  /// The helper contract version (`HelperContract.SHEET_SINCE`) from which
  /// the helper knows the `sheet` state, reports pulls and draws the guide.
  static const sheetSince = 5;

  /// What the island module (`IslandGesture.kt`) reports as `gesture`.
  static const gestureKinds = ['pull_down', 'pull_up', 'hold', 'held_moving', 'hold_short'];

  late IslandBridge _bridge;
  bool _restore = false;
  int _seq = 0;
  int _shownSeq = -1;
  int _criticalSeq = -1;
  bool _panelOpen = false;
  String? _panelApp;
  bool _tucked = false;

  /// Where the idle tuck has got to: 0 counting quietly, 1 "Tucking away",
  /// 2 how to bring it back. [_tuckEndsMs]: when it tucks ([nowMs]).
  int _tuckPhase = 0;
  int _tuckEndsMs = 0;
  int _tuckSpanMs = 0;
  int _panelEndsMs = 0;
  int _panelSpanMs = 0;
  bool _heldMoving = false;
  Timer? _heldMovingTimer;

  /// Running for [panelKeptAfterOpen] after the rider opened the panel.
  Timer? _panelFresh;

  /// Running for [outsideGrace] after the panel opened.
  Timer? _outsideGrace;
  Timer? _toggleGrace;

  /// Running for [shortStop] after the riding lockout let go.
  Timer? _stopped;

  int? _tuckHints;
  bool get _tuckHint => (_tuckHints ??= PrefsService.getInt(PrefsKeys.islandTuckHints, 0)) < tuckHintsShown;

  /// The island keeps to the bottom edge (Kotlin's word, `DashIsland.kt`
  /// `tellEdge`): pulls are mirrored there, so away from the edge opens
  /// and toward it tucks, and the guide says up and down to match.
  bool _atBottom = false;
  bool _carried = false;
  Timer? _tuckTimer;
  String _hiddenReason = 'no_app';
  Timer? _panelTimer;
  Timer? _keepAlive;
  Timer? _toastTimer;
  Timer? _confirm;
  DashAlert? _transient;
  ToastData? _toast;
  int? _volume;
  Timer? _volumeTimer;
  Set<AlertKey> _seen = {};

  /// OpenDash Helper is linked and its accessibility service is on: it draws
  /// the navigation row (Dashboard, Back, Apps) instead of the island body
  /// over non-ride apps. Apps opens the Apps sheet. Without it, the compact
  /// island and its Dashboard button are the way back.
  bool _helperDraws = false;
  int _helperVersion = 0;
  String? _helperSent;

  /// Whoever draws the island understands pulls: OpenDash's own window, or
  /// a helper of contract [sheetSince] or later. An older helper is never
  /// sent the key, and keeps dragging on any travel as it always has.
  bool get _pullsUnderstood => !_helperDraws || _helperVersion >= sheetSince;

  /// OpenDash Helper draws the island over apps now.
  bool get helperDraws => _helperDraws;

  /// A replayed island guide would be drawn ([_guide]).
  bool get guideCanShow => _helperDraws && _helperVersion >= sheetSince;

  /// All apps opens the Apps sheet over the app, not the dash: only where
  /// whoever draws the island knows the `sheet` state (an older helper
  /// would draw its island over the sheet).
  bool get sheetOverApps => kOverlaySheet && _pullsUnderstood;

  /// Where Apps opens for what is in front, read at the tap: the app OpenDash
  /// opened can be long gone (a Wi-Fi page left for an app opened another
  /// way), and then every Apps tap brought the dash forward.
  ///
  /// Android hides other apps' overlays over the installer and the
  /// permission screens on every version, over all of Settings from Android
  /// 12 on, and on 10 over some Settings pages only (the "Display over other
  /// apps" and "Install unknown apps" switches, device admin): Android names
  /// only the package in front, and those pages are Settings' own sub-pages,
  /// so which one cannot be told. A Gen 3 rider's sheet opened over Settings
  /// and was never seen (2026-12-07); on the owner's Gen 1 the sheet opened
  /// over Settings as it always had (2026-12-12). So: the dash over the
  /// pages that always hide it, the sheet over the app, and over a Settings
  /// page before Android 12 the sheet too, handed to the dash if no finger
  /// lands on it soon ([OverlaySheet.unseenOverAndroidAfter]).
  AppsOver _appsOver(String? front) {
    // Asked again over the same page soon after a sheet closed untouched
    // there: it may be hidden on this page, and the rider plainly wants Apps.
    if (front == _sheetFront && ref.read(overlaySheetProvider.notifier).closedUnseenRecently) {
      return AppsOver.dash;
    }
    final over = _appsOverPage(front);
    if (over != AppsOver.dash) _sheetFront = front;
    return over;
  }

  /// The page in front when the last overlay sheet opened.
  String? _sheetFront;

  AppsOver _appsOverPage(String? front) {
    if (front != null) {
      if (androidDialogPackages.contains(front)) return AppsOver.dash;
      if (front == androidSettingsPackage) return _settingsHidesOverlays ? AppsOver.dash : AppsOver.settings;
      return AppsOver.app;
    }
    // Without usage access the app opened last stands in for Android.
    final app = ref.read(outsideAppProvider);
    if (app == null) return AppsOver.app;
    if (androidDialogFlows.contains(app.id)) return AppsOver.dash;
    if (app.id == CatalogApp.androidSettingsId || app.id.startsWith('system-')) {
      return _settingsHidesOverlays ? AppsOver.dash : AppsOver.settings;
    }
    return AppsOver.app;
  }

  /// Settings hides other apps' overlays on all its pages from Android 12.
  bool get _settingsHidesOverlays => (ref.read(androidSdkProvider) ?? 0) >= 31;

  static const androidSettingsPackage = 'com.android.settings';

  /// Android's pages that hide other apps' overlays wherever they appear:
  /// the installer's and the permission screens' dialogs (AOSP's and
  /// Google's), small, over the app, the island's way back the only one there.
  static const androidDialogPackages = {
    'com.android.packageinstaller',
    'com.google.android.packageinstaller',
    'com.android.permissioncontroller',
    'com.google.android.permissioncontroller',
  };

  /// Settings and those dialogs: Android's own pages.
  static const androidPagePackages = {androidSettingsPackage, ...androidDialogPackages};

  /// The flows OpenDash opens in those dialogs, for a rider without usage access.
  static const androidDialogFlows = {'system-installer', 'system-uninstall'};

  /// One of those dialogs is in front: the way back does not tuck under it.
  bool get _overDialog => _front != null && androidDialogPackages.contains(_front);

  /// What Android says is in front now, read at the tap: the island's own
  /// read every other second can be a page behind.
  String? _frontNow() {
    try {
      final front = ref.read(platformServiceProvider).foregroundPackage();
      if (front != null && front.isNotEmpty) _front = front;
    } catch (_) {}
    return _front;
  }

  /// Android's word on what is in front lags a launch: NewPipe opened from
  /// Apps just after its install was still "the installer" two seconds
  /// later, and Apps went to the dash, out of NewPipe (owner's Gen 1,
  /// 2026-12-12). For [frontSettles] after OpenDash opened an app, the
  /// Android page Android named as the app was opened is the page before
  /// it, not one over it: the app OpenDash opened is believed. A page the
  /// app itself opens is a new name, and is.
  String? _frontForApps() {
    final front = _frontNow();
    final app = ref.read(outsideAppProvider);
    if (front == null || app == null || app.package.isEmpty || front == app.package || !androidPagePackages.contains(front)) {
      return front;
    }
    final outside = ref.read(outsideAppProvider.notifier);
    final sinceMs = (AnalyticsLogger.instance.monoMicros - outside.setAtMicros) ~/ 1000;
    if (sinceMs >= frontSettles.inMilliseconds || outside.frontAtSet != front) return front;
    logEvent('island', 'front_unsettled', {'app': app.id, 'package': front, 'since_ms': sinceMs});
    return app.package;
  }

  /// How long after a launch Android's word on what is in front may still
  /// name the page before it.
  static const frontSettles = Duration(seconds: 5);

  /// How long an untouched sheet stays before the dash takes it: soon over a
  /// Settings page or a page the island cannot name, as Android may have
  /// hidden it there and nothing else is on screen.
  Duration _unseenFor(AppsOver over, String? front) {
    final app = ref.read(outsideAppProvider);
    final known = over == AppsOver.app && front != null && app != null && (front == app.package || front == ownPackage);
    return known ? OverlaySheet.unseenAfter : OverlaySheet.unseenOverAndroidAfter;
  }

  /// The rider has opened the panel at least once (kept in prefs): until
  /// then a parked island says it opens.
  bool? _opened;
  bool get _openedOnce => _opened ??= PrefsService.getBool(PrefsKeys.islandOpened, false);

  @override
  IslandModel? build() {
    _bridge = ref.read(islandBridgeProvider);
    _bridge.onEvent = _onEvent;
    ref.onDispose(() {
      _idleTimer?.cancel();
      _bridge.onEvent = null;
      for (final t in [_tuckTimer, _panelTimer, _keepAlive, _toastTimer, _volumeTimer, _confirm, _presenceEnd, _heldMovingTimer, _panelFresh, _outsideGrace, _toggleGrace, _stopped]) {
        t?.cancel();
      }
    });
    void on(ProviderListenable<Object?> p) => ref.listen<Object?>(p, (_, _) => _sync('data'));
    // Kotlin can report the cover before Dart has heard the launch answer.
    ref.listen(outsideAppProvider, (_, _) {
      _applyCover();
    });
    ref.listen(ownScreenVisibleProvider, (_, shown) {
      if (shown) _coverApplied = false;
    });
    on(outsideAppProvider);
    on(islandPreviewProvider);
    on(ownScreenVisibleProvider);
    on(diagnosticsOpenProvider);
    on(vehicleProvider.select(_shown));
    on(rangeReadoutProvider);
    on(useMilesProvider);
    on(backupControlsProvider);
    // A parked panel left open closes when riding starts (what it offers
    // parked is not for the ride), and a riding one when it stops. Not one
    // the rider has just opened, nor at a start that ends a short stop:
    // on the move it is the riding panel, and closes after
    // [panelAutoCloseMoving].
    ref.listen(ridingLockoutProvider, (_, moving) {
      final resumed = moving && (_stopped?.isActive ?? false);
      _stopped?.cancel();
      _stopped = moving ? null : Timer(shortStop, () => _stopped = null);
      final fresh = _panelFresh?.isActive ?? false;
      if (_panelOpen && (fresh || resumed)) {
        logEvent('island', 'panel_kept', {'why': fresh ? 'just_opened' : 'short_stop', 'moving': moving});
        if (moving) _armPanelClose();
      } else {
        _panelOpen = false;
        _panelTimer?.cancel();
      }
      _resetTuck(!moving && _panelApp == _diagnosticsRideApp.id);
      _sync(moving ? (resumed ? 'ride_resumed' : 'ride_started') : 'stopped');
    });
    on(visibleAlertsProvider);
    on(safetyWatchdogProvider);
    on(safetyScreenProvider.select((s) => s.screen != null));
    on(activePaletteProvider);
    on(termsPendingProvider);
    on(stockChosenProvider);
    on(recentAppsProvider);
    on(islandGuideProvider);
    on(lowMemoryProvider);
    ref.listen(overlaySheetProvider, (was, now) {
      if (now != null) {
        _panelOpen = false;
        _panelTimer?.cancel();
        _resetTuck(false);
      } else if (was == SheetOrigin.island && !_sheetClosedFor) {
        // Close shrinks the sheet back to the panel it came from.
        _panelOpen = true;
        _armPanelClose();
      }
      _sheetClosedFor = false;
      _sync(now != null ? 'sheet' : 'sheet_closed');
      final held = _heldToast;
      _heldToast = null;
      if (now == null && held != null && state != null) _showToast(held);
    });
    // Not appManagerProvider: it asks this notifier to host critical alerts,
    // and what is installed is read when the model is built.
    ref.listen(toastProvider, (_, toast) {
      if (toast == null || state == null) return;
      // Under the Apps sheet a notice waits for the island to come back.
      if (ref.read(overlaySheetProvider) != null) {
        _heldToast = toast;
        return;
      }
      _showToast(toast);
    });
    // The handlebar volume buttons: the dashboard's own popup is behind the app.
    ref.listen(vehicleProvider.select((v) => v.volume), (_, volume) {
      if (state == null) return;
      _volume = volume;
      _volumeTimer?.cancel();
      _volumeTimer = Timer(volumeFor, () {
        _volume = null;
        _sync('timeout');
      });
      _sync('volume');
    });
    _keepAlive = Timer.periodic(keepAliveEvery, (t) {
      // Once: anything that sent a model meanwhile already put it back.
      final restore = _restore;
      _restore = false;
      if (state == null) {
        if (restore) _sync('restore');
        return;
      }
      _bridge.ping();
      if (t.tick.isEven) _readFront();
    });
    HelperStatusNotifier.ask = askHelper;
    ref.onDispose(() {
      if (HelperStatusNotifier.ask == askHelper) HelperStatusNotifier.ask = null;
    });
    _sendHelper(); // Request helper status even when the first frame is already parked and quiet.
    final first = _derive();
    if (first != null) _bridge.set(first.toMap());
    return first;
  }

  /// The scooter's data is arriving: bound to HHMIS, neither stale nor
  /// silent. Not the same as a trusted speed, which also needs the motor's
  /// rpm to agree. The mock is its own source.
  static bool dataLive(VehicleData v) => !v.hhmisBacked || (v.hhmisKnown && !v.hhmisSilent);

  /// Only what the island draws: the vehicle data changes 30 times a second
  /// on a ride and 100 on the charger, almost never in one of these.
  static Object _shown(VehicleData v) => (
        (v.speed, v.batterySoc, v.rawBatterySoc, v.range, v.speedTrusted),
        (v.hhmisConnected, v.hhmisStale, v.hhmisSilent),
        (v.locked, v.vehicleState, v.driveMode, v.isCharging),
        (v.turnLeft, v.turnRight, v.hazard, v.highBeam),
        (v.trunkOpen, v.trunkStateKnown, v.callIncoming, v.callerLabel),
        (v.hillHoldActive, v.cruiseMode, v.sideStand),
        v.notice?.action == AlertAction.ackLowBattery || v.notice?.command == hillHoldNoticeId ? v.notice : null,
      );

  ToastData? _heldToast;
  String? _helperLogged;
  int _helperAsk = 0;

  /// [HelperStatusNotifier.ask].
  void askHelper() {
    _helperAsk++;
    _sendHelper();
  }

  /// The sheet is being closed for a safety reason: it does not shrink back
  /// to the panel, the island holds what closed it.
  bool _sheetClosedFor = false;

  /// Something holds the island (an alert that is critical or waits for an
  /// answer, a lock countdown, "Data not live"): the Apps sheet does not
  /// open over it.
  bool _held = false;

  /// The Apps sheet has been asked for and its window is not up yet: the
  /// island already steps aside (state `sheet`), so the open panel is never
  /// drawn over the sheet (2026-12-06).
  bool _sheetOpening = false;

  bool get _sheetWanted => _sheetOpening || ref.read(overlaySheetProvider) != null;

  void _showToast(ToastData toast) {
    _toast = toast;
    _toastTimer?.cancel();
    _toastTimer = Timer(toast.duration, () {
      _toast = null;
      _sync('timeout');
    });
    _sync('toast');
  }

  /// Safety wins over the Apps sheet (spec §8.1): it closes at once, the
  /// engine handed back first, and this pass already builds the island
  /// holding what closed it.
  bool _closeSheetFor(String? reason) {
    if (reason == null || ref.read(overlaySheetProvider) == null) return false;
    _sheetClosedFor = true;
    scheduleMicrotask(() {
      if (ref.mounted) ref.read(overlaySheetProvider.notifier).close(reason);
    });
    return true;
  }

  /// The package Android says is in front while the island is up: null
  /// until it has answered or without usage access, which the rider grants
  /// in Settings → Connectivity.
  String? _front;

  /// Asked every other second while the island is up. What is in front is
  /// not always the app that was opened: CarPlay's setup has gone into an
  /// Android settings page, and the island over it had no way back
  /// to CarPlay.
  Future<void> _readFront() async {
    String? front;
    try {
      front = ref.read(platformServiceProvider).foregroundPackage();
    } catch (_) {
      return;
    }
    if (!ref.mounted || state == null) return;
    final next = front == null || front.isEmpty ? null : front;
    if (next == _front) return;
    _front = next;
    _present();
    logEvent('island', 'front', {'app': ref.read(outsideAppProvider)?.id, 'package': _front, 'same': !_elsewhere(ref.read(outsideAppProvider))});
    _sync('front');
  }

  /// Another app's screen is over [app]. Unknown counts as "possibly":
  /// without usage access the way back is always offered.
  bool _elsewhere(CatalogApp? app) {
    final front = _front;
    if (app == null || app.package.isEmpty) return false;
    return front == null || (front != app.package && front != ownPackage);
  }

  static const ownPackage = 'in.abhijithvijayan.opendash';

  /// How long after the last sign of the rider the scooter is still told
  /// it is in use while another app is in front.
  // TODO(island-presence): three minutes is a choice, not a measurement.
  static const presenceFor = Duration(minutes: 3);
  String? _presentFor;
  int _presentUntilMicros = 0;
  Timer? _presenceEnd;

  /// A sign that the rider is there: the app was just opened, the island or
  /// the app under it was touched, or the screen in front changed.
  ///
  /// The vehicle locks a parked scooter 61 s after the last touch it is
  /// told of, and the island only hears touches Android passes on. On its
  /// own settings pages it passes none: the scooter was seen to lock twice,
  /// a minute into Android Settings, while the rider was changing
  /// permissions there. So for [presenceFor] after each sign the island
  /// reports "in use" itself (`awake`). Left alone, the scooter still
  /// locks: about four minutes after the last sign instead of one.
  void _present() {
    final wasAwake = _awake;
    _lastSignMicros = AnalyticsLogger.instance.monoMicros;
    _presentUntilMicros = AnalyticsLogger.instance.monoMicros + presenceFor.inMicroseconds;
    _presenceEnd?.cancel();
    _presenceEnd = Timer(presenceFor, () => _sync('presence_end'));
    if (!wasAwake && state != null) _sync('presence');
  }

  bool get _awake => AnalyticsLogger.instance.monoMicros < _presentUntilMicros;

  /// Android keeps the touches on its own pages to itself: Android Settings,
  /// a page OpenDash sent the rider to, or a settings page an app opened.
  /// Only there is the scooter told "in use" for [presenceFor]. A projection
  /// app's touches are heard, so the vehicle's own minute applies there as
  /// it does on the dashboard (seen: parked with CarPlay in front for two
  /// minutes, nothing locked, and nothing said when it would).
  bool _silentPage(CatalogApp app) =>
      app.id == CatalogApp.androidSettingsId || app.id.startsWith('system-') || (_front != null && _elsewhere(app));

  int _lastSignMicros = 0;
  bool _lockApplied = false;
  bool _lockOverdue = false;
  bool? _loggedLight;
  int _lockAppliesSinceMicros = 0;
  Timer? _idleTimer;
  bool _idleWarned = false;

  /// Seconds until the vehicle locks the scooter for want of a touch, in
  /// the last [AidlVehicleNotifier.idleLockWarning] of them; null before
  /// that, and wherever that lock does not apply. Arms the timer that
  /// brings the island back here when the next second, or the start of the
  /// warning, is due.
  int? _lockIn(VehicleData v, CatalogApp app) {
    _idleTimer?.cancel();
    _idleTimer = null;
    // The stock dashboard reports its own touches; OpenDash's count for
    // nothing there.
    // Only with the side stand down, as in `_updateIdleLock`.
    final applies = !v.locked &&
        v.provenStopped &&
        v.sideStand &&
        v.vehicleState == VehicleState.parked &&
        !v.isCharging &&
        app.id != CatalogApp.stockDashboardId;
    final now = AnalyticsLogger.instance.monoMicros;
    // The lock is not due a minute after a touch made while riding: the
    // island once said "Locking in 10 s" at the stop, 51 s after
    // the last touch, and the scooter was still unlocked 43 s later. The
    // minute starts no earlier than the stop.
    // TODO(idle-lock-after-ride): as in AidlVehicleNotifier._updateIdleLock: one observation. With a projection app
    // in front the scooter once went two minutes without locking; why is not known.
    if (applies && !_lockApplied) _lockAppliesSinceMicros = now;
    _lockApplied = applies;
    if (!applies) return null;
    final sign = _silentPage(app) && _presentUntilMicros > _lastSignMicros ? _presentUntilMicros : _lastSignMicros;
    final from = sign > _lockAppliesSinceMicros ? sign : _lockAppliesSinceMicros;
    final leftMicros = from + AidlVehicleNotifier.idleLockAfter.inMicroseconds - now;
    final warnMicros = AidlVehicleNotifier.idleLockWarning.inMicroseconds;
    if (leftMicros > warnMicros) {
      _idleTimer = Timer(Duration(microseconds: leftMicros - warnMicros), () => _sync('idle'));
      return null;
    }
    // The lock is the scooter's and this is a guess at it. One that is
    // this late was wrong: "Locking" once stood for 40 s over a
    // scooter that stayed unlocked. It goes, until the next sign of the
    // rider starts a new minute.
    _lockOverdue = leftMicros < -AidlVehicleNotifier.idleLockOverdue.inMicroseconds;
    if (_lockOverdue) return null;
    final left = (leftMicros / 1000000).ceil().clamp(0, AidlVehicleNotifier.idleLockWarning.inSeconds);
    _idleTimer = Timer(
      left > 0 ? const Duration(seconds: 1) : AidlVehicleNotifier.idleLockOverdue + const Duration(seconds: 1),
      () => _sync('idle'),
    );
    return left;
  }

  /// The helper hears what it needs to decide when to show, whether or not
  /// the island is up: it also draws over screens the island never covers.
  void _sendHelper() {
    final theme = ref.read(activePaletteProvider);
    final state = <String, Object?>{
      'locked': ref.read(vehicleProvider).locked,
      'moving': ref.read(ridingLockoutProvider),
      'own_front': ref.read(ownScreenVisibleProvider),
      'projection': {
        for (final a in appCatalog)
          if (a.usableWhileRiding && a.package.isNotEmpty) a.package,
        // OpenDash's own projection apps, before the catalogue lists them.
        ...openDashProjectionPackages,
      }.toList(),
      'stock_chosen': ref.read(stockChosenProvider),
      'light': theme.isLight,
      'bone': theme.bone.toARGB32(),
      'ash': theme.ash.toARGB32(),
      'ask': _helperAsk,
    };
    final key = jsonEncode(state);
    if (key == _helperSent) return;
    _helperSent = key;
    _bridge.helper(state);
  }

  void _sync(String cause) {
    _sendHelper();
    final app = ref.read(outsideAppProvider);
    if (app?.id != _presentFor) {
      _presentFor = app?.id;
      if (app != null) {
        _lastSignMicros = AnalyticsLogger.instance.monoMicros;
        _presentUntilMicros = AnalyticsLogger.instance.monoMicros + presenceFor.inMicroseconds;
        _presenceEnd?.cancel();
        _presenceEnd = Timer(presenceFor, () => _sync('presence_end'));
      }
    }
    final was = state;
    final next = _derive();
    if (next == null) {
      if (was == null) return;
      state = null;
      _panelTimer?.cancel();
      ref.read(promptSurfaceVisibleProvider.notifier).islandShown(false);
      _bridge.hide(_hiddenReason);
      logEvent('island', 'state', {'from': was.state, 'to': 'hidden', 'cause': _hiddenReason});
      // The rider tapped their way back: their touches here never reached
      // the dashboard's idle-lock clock.
      if (_hiddenReason == 'foreground') ref.read(vehicleProvider.notifier).notePresent();
      return;
    }
    if (next.sameContent(was)) return;
    final kind = next.attention?['kind'];
    if (next.critical && kind != was?.attention?['kind']) _criticalSeq = next.seq;
    if (kind != null && kind != was?.attention?['kind']) {
      logEvent('island', 'attention', {
        'kind': kind,
        'priority': next.attention!['priority'],
        'seq': next.seq,
        'moving': ref.read(ridingLockoutProvider),
      });
    }
    if (next.state != was?.state) {
      logEvent('island', 'state', {'from': was?.state ?? 'hidden', 'to': next.state, 'cause': was == null ? 'show' : cause});
    }
    state = next;
    _bridge.set(next.toMap());
  }

  /// Kotlin: OpenDash is no longer the top resumed activity
  /// (`MainActivity.onTopResumedActivityChanged`).
  bool _covered = false;
  bool _coverApplied = false;

  /// Flutter hears that OpenDash is behind an app only at Activity.onStop,
  /// and Android stops the old activity once the new one's main thread is
  /// idle, or after 10 s: over Weather the island came 3.5-4 s late. Losing
  /// the top is immediate; it counts here only when OpenDash itself just
  /// opened what is in front ([outsideAppProvider]), so a system dialog
  /// over the dashboard changes nothing. onStop stays the fallback.
  void _applyCover() {
    final app = ref.read(outsideAppProvider);
    if (_covered && !_coverApplied && app != null && ref.read(ownScreenVisibleProvider)) {
      _coverApplied = true;
      logEvent('app', 'covered', {'by': app.id});
      _screen(false);
    } else if (!_covered && _coverApplied) {
      _coverApplied = false;
      _screen(true);
    }
  }

  void _screen(bool shown) {
    final vehicle = ref.read(vehicleProvider.notifier);
    if (vehicle is AidlVehicleNotifier) {
      shown ? vehicle.onLifecycleResume() : vehicle.onLifecyclePause();
    } else {
      ref.read(promptSurfaceVisibleProvider.notifier).screenShown(shown);
    }
  }

  /// What Kotlin would have sent, from the Chrome preview.
  void previewEvent(String method, Map<Object?, Object?> args) => _onEvent(method, args);

  IslandModel? _derive() {
    final preview = ref.read(islandPreviewProvider) != null;
    final ownScreen = ref.read(ownScreenVisibleProvider);
    final diagnostics = ownScreen && !preview && ref.read(diagnosticsOpenProvider);
    final app = diagnostics
        ? _diagnosticsRideApp
        : ref.read(outsideAppProvider) ?? (preview ? appCatalog.firstWhere((a) => a.id == 'carplay') : null);
    if (app?.id != _panelApp) {
      _panelApp = app?.id;
      _carried = false;
      _resetTuck(diagnostics && !ref.read(ridingLockoutProvider));
      _panelOpen = false;
      _panelTimer?.cancel();
    }
    final v = ref.read(vehicleProvider);
    final closing = _closeSheetFor(v.locked
        ? 'locked'
        : ref.read(safetyScreenProvider).screen != null
            ? 'safety_screen'
            : ref.read(ridingLockoutProvider)
                ? 'riding'
                : !dataLive(v)
                    ? 'not_live'
                    : null);
    final others = [
      for (final a in ref.read(visibleAlertsProvider))
        if (a.priority != AlertPriority.critical) a,
    ];
    final active = {for (final a in others) a.key};
    final hidden = app == null
        ? 'no_app'
        // Our own screen hides the island, except the riding Diagnostics tab,
        // which is the whole point: show the speedo over it.
        : ownScreen && !preview && !diagnostics
            ? 'foreground'
            : v.locked
                ? 'locked'
                // Nothing of OpenDash's own works before the terms are accepted.
                : ref.read(termsPendingProvider)
                ? 'terms'
                : ref.read(safetyScreenProvider).screen != null
                    ? 'safety_screen'
                    : null;
    if (hidden != null || app == null) {
      _idleTimer?.cancel();
      if (_idleWarned) _noteIdleWarning(null, ref.read(vehicleProvider));
      _resetTuck(false);
      _hiddenReason = hidden ?? 'no_app';
      _front = null;
      _panelOpen = false;
      _transient = null;
      _toast = null;
      _volume = null;
      // Nothing that was up on the dashboard is announced again here.
      _seen = active;
      return null;
    }
    final theme = ref.read(activePaletteProvider);
    // The stock dashboard takes the data feed, and Android's own screens are
    // not a place to ride from: over those the island is only the way back.
    if (app.id == CatalogApp.stockDashboardId || (app.id.startsWith('system-') && !_panelOpen)) {
      final v = ref.read(vehicleProvider);
      final lockIn = _lockIn(v, app);
      final moving = v.speedTrusted && ref.read(ridingLockoutProvider);
      final sheetUp = !closing && !_closeSheetFor(lockIn != null ? 'lock_countdown' : null) && _sheetWanted;
      _held = lockIn != null;
      // Over Android's own pages the row is the only way back: no idle tuck
      // there (a pull may still tuck it).
      final tucked = _quietTab(!moving && lockIn == null && !sheetUp, waiting: app.id.startsWith('system-'));
      // "Tucking away" is the island's line: with the helper's row alone
      // there was no island to say it on, and the row tucked unannounced
      // over Android Settings (2026-12-06).
      final showControls = _helperDraws && lockIn == null && !tucked && _tuckPhase == 0;
      _noteIdleWarning(lockIn, v);
      final sub = lockIn != null ? _lockRow(lockIn) : _shortLine(moving);
      return IslandModel(++_seq, {
        'app': app.id,
        'state': sheetUp ? 'sheet' : tucked ? 'tucked' : showControls ? 'controls' : 'compact',
        'tucked': tucked,
        if (sheetUp) 'sheet_seen': true,
        'tucking': _tuckPhase > 0 && !tucked,
        'pill': true,
        // It may be moved unless the scooter is known to be moving. Over
        // the stock dashboard OpenDash has no live data (stock holds the
        // feed), and "not known" used to count as moving, so it could not
        // be dragged there.
        'moving': moving,
        'awake': v.provenStopped && _awake && _silentPage(app),
        'sub': ?sub,
        ..._countdown(),
        // The helper's row is the way back here. The window stays (it is
        // what keeps the scooter told the rider is there), drawing nothing,
        // until a lock countdown has something to say.
        'ghost': showControls,
        'expandable': _helperDraws && app.id != CatalogApp.stockDashboardId,
        // Here a pull only brings the tucked row back.
        if (_pullsUnderstood) 'pulls': tucked && !sheetUp,
        'light': theme.isLight,
        'bone': theme.bone.toARGB32(),
        'ash': theme.ash.toARGB32(),
      });
    }

    // A warning stays on the island for as long as it is true, as it does
    // on the dashboard. It used to shrink to a coloured dot after six
    // seconds, which said nothing and did not feel right. The newest one
    // shows; when it clears, any other that still holds takes its place.
    _seen.retainAll(active);
    if (_transient != null && !active.contains(_transient!.key)) _transient = null;
    for (final a in others) {
      // A countdown keeps its alert key while its body changes every second.
      if (_seen.add(a.key) || _transient?.key == a.key) _transient = a;
    }
    _transient ??= others.isEmpty ? null : others.first;

    final moving = ref.read(ridingLockoutProvider);
    var attention = _attention(v, notForRiding: diagnostics || app.usableWhileRiding ? null : app);
    // A warning or a note does not take the panel from a rider who has it
    // open, and does not keep it shut: the speed-limit warning once
    // closed the panel under a finger, and stood for six seconds
    // in the way of opening it. With the panel open it is the note in the
    // row. Only what needs an answer or is critical takes the island.
    final passive = attention != null &&
        attention['priority'] != 'critical' &&
        !_answered.contains(attention['kind']);
    final held = passive && _panelOpen ? attention : null;
    if (held != null) attention = null;
    if (attention != null) _panelOpen = false;
    // A toast never takes the panel away from a rider who is using it, and
    // only one that says something went wrong grows the island.
    final toast = attention?['kind'] == 'toast' ? null : _toast;
    final light = theme.isLight;
    if (light != _loggedLight) {
      _loggedLight = light;
      logEvent('island', 'look', {'light': light, 'theme': theme.name});
    }
    Color onGlass(Color c) => light ? Color.lerp(c, const Color(0xFF000000), 0.22)! : c;
    final accent = onGlass(DashColors.accentFrom(v, theme));
    // The tell-tales come from the scooter as they are: they show while its
    // data is live. Only the speed waits for its own check (a speed the
    // motor's rpm does not back is '––', and is not "Data not live").
    final live = dataLive(v);
    // As the dashboard's key: a boot that reads open or unknown may be a
    // stale latch (2026-12-01), so only one known to be open hides it.
    final canOpenBoot = live && !moving && v.provenStopped && !(v.trunkStateKnown && v.trunkOpen);
    // A stand-in for a broken handlebar switch, only once the rider has
    // turned it on (Settings → My scooter → Backup controls).
    final beamKey = ref.read(backupControlsProvider).contains(BackupControl.highBeam);
    final speedShown = v.speedTrusted;
    final useMiles = ref.read(useMilesProvider);
    // The dashboard's figure (True Range once learned), not the VCU's.
    final rangeKm = ref.read(rangeReadoutProvider).shownKm ?? ref.read(staleRangeProvider);
    final rangeNote = rangeKm == null ? '' : '${toDisplayDistance(rangeKm, useMiles)} ${distanceUnit(useMiles)}';
    final parked = v.vehicleState == VehicleState.parked;

    final lockIn = _lockIn(v, app);
    _noteIdleWarning(lockIn, v);
    // Helper never draws its navigation row over OpenDash. A ghost model
    // here would leave both the ride readout and the parked tab invisible.
    final helperRow = _helperDraws && !diagnostics;
    final holding = attention != null && (attention['priority'] == 'critical' || _answered.contains(attention['kind']));
    final sheetUp = !closing &&
        !_closeSheetFor(holding
            ? (attention['priority'] == 'critical' ? 'critical' : 'answer')
            : lockIn != null
                ? 'lock_countdown'
                : null) &&
        _sheetWanted;
    _held = holding || lockIn != null || !live;
    // A guide step on screen waits for the rider: no idle tuck under it.
    final guideUp = !_tucked && _guide(diagnostics || moving || sheetUp || _held || attention != null) != null;
    final tucked = _quietTab(!moving && !_panelOpen && live && attention == null &&
        lockIn == null && _volume == null && _toast == null && !sheetUp, waiting: guideUp || _overDialog);
    final showControls = !tucked && lockIn == null && helperRow &&
        _tuckPhase == 0 &&
        !app.usableWhileRiding &&
        !_panelOpen &&
        attention == null &&
        live;

    // Tenths as everywhere else core draws the battery (`shownSocTenthProvider`).
    final precise = ref.read(chargingPercentDecimalProvider) ? socPrecise(v) : null;
    final soc = precise?.$1 ?? v.batterySoc;
    final socText = '$soc${precise?.$2 ?? ''}';
    final content = <String, Object?>{
      'app': app.id,
      // Draw over OpenDash's own screen too (the Diagnostics tab covering the
      // dial), which the native side otherwise suppresses while in front.
      'over_self': diagnostics,
      'tucked': tucked,
      // Nothing of the helper's goes over the sheet: its Dashboard key sat
      // over the sheet's corner and took a tap meant for the sheet (owner's
      // Gen 1, 2026-12-12). A helper of contract 5 or 6 keeps its row until
      // the sheet is said to be seen, so it is always said to be. A sheet
      // Android hides is OpenDash's to notice ([OverlaySheet.open]).
      if (sheetUp) 'sheet_seen': true,
      // "Tucking away" on the island: the helper's row steps aside under it.
      'tucking': _tuckPhase > 0 && !tucked,
      // The sheet up over the app: the island draws nothing but its window
      // stays (it is what tells the scooter the rider is there).
      'state': sheetUp
          ? 'sheet'
          : tucked
              ? 'tucked'
              : attention != null
                  ? 'attention'
                  : _panelOpen
                      ? 'panel'
                      : showControls
                          ? 'controls'
                          : 'compact',
      // Outside ride apps the helper keeps only the way-back row visible.
      // Apps opens the Apps sheet over it; ride apps keep the compact island
      // available and open the panel directly when tapped.
      'ghost': showControls,
      'expandable': helperRow && !app.usableWhileRiding,
      // Never on the move, nor on an island holding an alert, a lock
      // countdown or "Data not live" (it never tucks then either).
      if (_pullsUnderstood) 'pulls': !moving && live && attention == null && lockIn == null && !sheetUp,
      'moving': moving,
      'light': light,
      'bone': theme.bone.toARGB32(),
      'ash': theme.ash.toARGB32(),
      'accent': accent.toARGB32(),
      'critical': theme.critical.toARGB32(),
      'warning': onGlass(theme.warning).toARGB32(),
      // The lamp tell-tales' fixed colours (SignalColors), not the
      // palette's: the day shades are already dark enough for light glass.
      'beam': SignalColors.highBeamFor(light: light).toARGB32(),
      'turn': SignalColors.turnFor(light: light).toARGB32(),
      'speed': !live
          ? '––'
          : v.isCharging
          ? socText
          : parked
          ? 'P'
          : speedShown
          ? '${toDisplayDistance(v.speed, useMiles)}'
          : '––',
      'unit': !live || parked ? '' : v.isCharging ? '%' : speedShown ? speedUnit(useMiles) : '',
      // The drive mode, in words: the bar's colour alone did not say it.
      // Above the unit, where the row has room.
      'mode': !live || parked || v.isCharging ? '' : v.parkAssist ? parkAssistModeLabel : v.reverse ? 'REVERSE' : v.driveMode.label,
      // No figure before the scooter has sent one: a dashboard that had
      // just started showed "0%".
      'soc': live && v.socKnown && !v.isCharging ? soc : null,
      // "84.7" with tenths on; a helper older than this draws 'soc'.
      'socText': live && v.socKnown && !v.isCharging ? socText : null,
      'socColor': onGlass(v.batterySoc < 10 ? theme.critical : v.batterySoc <= 20 ? theme.warning : DashColors.accentFrom(v, theme)).toARGB32(),
      // The row itself only has room for a short word.
      'note': !live
          ? 'Data not live'
          : held != null
              ? held['panelNote'] ?? held['title']
              : _panelOpen && toast != null
                  ? toast.message
                  : v.cruiseMode == CruiseMode.active
                  ? 'Cruise'
                  : v.isCharging
                      ? 'Charging'
                      : parked || _panelOpen
                          ? rangeNote
                          : '',
      'noteStrong': !live || held != null || (_panelOpen && toast != null),
      'noteColor': (!live || held?['priority'] == 'warning'
              ? onGlass(theme.warning)
              : held != null || (_panelOpen && toast != null)
                  ? theme.bone
                  : theme.ash)
          .toARGB32(),
      // A message or the volume gets a line of its own under the row for
      // its few seconds: beside the battery it was cut off, and making the
      // island wide enough for it made it too wide.
      'sub': !live || _panelOpen || attention != null
          ? null
          : lockIn != null
              ? _lockRow(lockIn)
              : _shortLine(moving) ??
                  (toast != null
                      ? {'text': toast.message}
                      : _volume != null
                          ? {'text': 'Volume', 'bar': _volume! / 100}
                          : v.hillHoldActive
                              ? {'text': 'Hill hold'}
                              // Nothing on the closed island said it opens.
                              // Told until the rider has opened it once, and
                              // never on the move.
                              : !moving && !_openedOnce
                                  ? {'text': 'Tap for more'}
                                  : null),
      // The open panel's auto-close, or the idle tuck's last moments: a
      // bar drains to it (Kotlin draws it; a touch on the panel refills it).
      ..._countdown(),
      // A small handle on the closed island: a tap on the row opens it.
      // None on the move (spec 5.7).
      'opens': live && !moving && !_panelOpen && attention == null,
      'left': live && (v.turnLeft || v.hazard),
      'right': live && (v.turnRight || v.hazard),
      // One tap when stopped, as on the dashboard's own boot button.
      'trunk': canOpenBoot,
      'highBeam': live && v.highBeam,
      'trunkOpen': live && v.trunkOpen && v.trunkStateKnown,
      // Never lit now: a warning is shown in words while it holds.
      'dot': false,
      'awake': !moving && _awake && _silentPage(app),
      'att': attention,
      'controls': [
        {'id': 'hazard', 'label': 'Hazard', 'on': v.hazard, 'enabled': true},
        if (beamKey) {'id': 'highBeam', 'label': 'High beam', 'on': v.highBeam, 'enabled': true},
        if (canOpenBoot) {'id': 'trunk', 'label': 'Open trunk', 'on': false, 'enabled': true},
      ],
      // Android's Back for the app in front: the head unit has no button
      // for it. Stopped only, as the apps are. Shown whether or not
      // OpenDash's accessibility service is on (Access.back): without it a
      // tap asks for it ([_askForBack]) rather than the button vanishing.
      'navBack': !diagnostics && !moving,
      // The expanded panel replaces the helper row and owns its Dashboard action.
      'wayBack': true,
      // Only the way back to the app another screen is over (2026-12-06):
      // with Hazard, Trunk, Back, Dashboard and up to three recent apps the
      // keys shrank and their names were cut off. The Apps sheet, one key
      // away, has every app and a Recent row.
      'apps': [
        if (!diagnostics) for (final a in _switchable(app).take(1).where((a) => a.id == app.id)) {'id': a.id, 'label': a.chipName},
      ],
      // A step of the guide, drawn by the helper round its island and row:
      // only a helper that knows it, over an app, stopped, nothing holding
      // the island.
      'guide': _guide(diagnostics || moving || tucked || sheetUp || _held || attention != null, row: showControls),
      // The way to every app, from the open panel; stopped only.
      'allApps': !diagnostics && !moving && !_held,
    };
    return IslandModel(++_seq, content);
  }

  /// Back was tapped without OpenDash's accessibility service: OpenDash
  /// comes to the front and asks for it, every time until it is on, then
  /// goes back to the app it was over, where Back now works. Turned down,
  /// the dashboard's "← name" button is the way back to that app.
  void _askForBack() {
    final app = ref.read(outsideAppProvider);
    final apps = ref.read(appManagerProvider.notifier);
    logEvent('island', 'back_access', {'app': ?app?.id});
    _panelOpen = false;
    apps.returnFromIsland();
    // With the helper carried, its Back is the one to switch on.
    final access = ref.read(helperStatusProvider).carried ? Access.helper : Access.back;
    ref.read(accessProvider.notifier).ask(
      title: 'Turn on the Back button',
      accesses: [access],
      required: {access},
      all: true,
      scope: 'island-back',
      then: () {
        if (app == null || app.id == CatalogApp.stockDashboardId || !appCatalog.any((a) => a.id == app.id)) return;
        apps.launch(app);
      },
    );
  }

  bool _backReady() {
    try {
      return ref.read(platformServiceProvider).hasIslandBack();
    } catch (_) {
      return false;
    }
  }

  /// The apps the open panel offers, stopped only. The app itself comes
  /// first when another screen is over it: from CarPlay's own setup the
  /// rider went into an Android settings page and the island, still up,
  /// offered OpenDash and Android Auto but no way back to CarPlay. With
  /// usage access that is known; without it, a projection app's entry is
  /// always there. Then the apps last opened from Apps (riders asked to
  /// switch apps from the island), then the installed projection apps.
  List<CatalogApp> _switchable(CatalogApp app) {
    if (ref.read(ridingLockoutProvider)) return const [];
    final status = ref.read(appManagerProvider);
    // A withdrawn app is not offered: OpenDash no longer opens it.
    final list = <CatalogApp>[if ((_front == null ? app.projection : _elsewhere(app)) && !revokedNow(app.id)) app];
    final candidates = [
      // Newest first, from what Android says was in front (usage access).
      for (final r in ref.read(recentAppsProvider) ?? const <RecentApp>[]) ...appCatalog.where((a) => a.package == r.package),
      for (final id in ref.read(appManagerProvider.notifier).recent) ...appCatalog.where((a) => a.id == id),
      ...appCatalog.where((a) => a.projection),
    ];
    for (final a in candidates) {
      if (list.length >= appsShown) break;
      if (a.id == app.id || list.contains(a) || !islandSwitchable(a, askPasscode: ref.read(appsPasscodeProvider)) || a.revoked || !(status[a.id]?.present ?? false)) continue;
      list.add(a);
    }
    return list;
  }

  /// [notForRiding]: the app in front, when it is not one for the ride.
  Map<String, Object?>? _attention(VehicleData v, {CatalogApp? notForRiding}) {
    // TODO(island auto-park): never run on the scooter. Auto-lock was off on
    // the one ride logged (15 `safety.watchdog_suppressed`), so the countdown
    // in the island, "Keep riding" and the Locking… row are proven only by
    // the tests. Before relying on it: switch auto-lock on, drop the stand
    // while rolling behind CarPlay, and read `island.attention {kind:
    // auto_park}`, `ui.tap island-keep-riding` and `safety.watchdog_cancel`.
    final watchdog = ref.read(safetyWatchdogProvider);
    if (watchdog.armed) {
      return {
        'kind': 'auto_park',
        'priority': 'warning',
        'badge': '${watchdog.remainingSeconds}',
        'title': 'Parking in ${watchdog.remainingSeconds} s',
        'body': 'Stopped with the stand down',
        'action': 'Keep riding',
      };
    }
    if (watchdog.awaitingLock) {
      return {'kind': 'auto_park_lock', 'priority': 'warning', 'badge': '!', 'title': 'Locking…', 'body': 'Tap to open OpenDash'};
    }
    if (v.callIncoming) {
      return {
        'kind': 'call',
        'priority': 'info',
        'badge': 'i',
        'title': 'Incoming call',
        'body': v.callerLabel,
        'action': 'Accept',
        'action2': 'Reject',
      };
    }
    for (final a in ref.read(visibleAlertsProvider)) {
      if (a.priority == AlertPriority.critical) return _alert(a);
    }
    // A MoveOS 5 low-battery deration: the scooter will not start again
    // until the rider answers it, so it waits on the island too.
    final notice = v.notice;
    if (notice != null && notice.action == AlertAction.ackLowBattery) {
      return {
        'kind': derationKind,
        'priority': 'warning',
        'badge': '!',
        'title': notice.title,
        'body': notice.body,
        'action': AlertAction.ackLowBattery.label,
      };
    }
    // Parked Diagnostics filters warnings from its toolbar. The brief release
    // countdown still belongs on the island, including while it is tucked.
    if (notice != null && notice.command == hillHoldNoticeId &&
        !ref.read(dismissedAlertsProvider).contains(const AlertKey(AlertKind.vehicleNotice, hillHoldNoticeId))) {
      return {
        ..._alert(DashAlert(AlertKind.vehicleNotice, notice.priority, notice.title, notice.body)),
        'panelNote': '${notice.title} · ${notice.body}',
      };
    }
    // Memory running out: the app using it named, Close at a stop (or on
    // the move when Android is about to kill the dashboard itself). Not
    // shown when nothing can be done about it.
    final low = ref.read(lowMemoryProvider);
    if (low != null && (low.apps.isNotEmpty || low.critical)) {
      return {
        'kind': memoryLowKind,
        'priority': low.critical ? 'warning' : 'info',
        'badge': '!',
        'title': 'Memory low',
        'body': low.appsLine,
        if (ref.read(lowMemoryProvider.notifier).canClose) 'action': low.closeLabel,
      };
    }
    if (_transient != null) return _alert(_transient!);
    final toast = _toast;
    if (toast != null && !_panelOpen && (toast.type == ToastType.warning || toast.type == ToastType.error)) {
      return {
        'kind': 'toast',
        'priority': toast.type == ToastType.error ? 'critical' : 'warning',
        'badge': '!',
        'title': toast.message,
        'body': '',
      };
    }
    // READY over an app that is not for the ride: the motor is live, so the
    // island says so for as long as it holds, as the side stand does. The
    // app stays usable (riding off brings the dashboard back anyway); only
    // the kind is logged, never the app's name.
    if (notForRiding != null && v.vehicleState.motorOn && dataLive(v)) {
      return {
        'kind': notForRidingKind,
        'priority': 'warning',
        'badge': '!',
        'title': 'Shift to Park',
        'body': "${notForRiding.name} isn't for riding",
      };
    }
    return null;
  }

  static Map<String, Object?> _alert(DashAlert a) => {
        'kind': a.kind.name,
        'priority': a.priority.name,
        'badge': a.priority == AlertPriority.info ? 'i' : '!',
        'title': a.title,
        'body': a.body,
      };

  /// A new critical alert came up with an app for the ride (phone
  /// projection, Maps) in front. True when
  /// the island takes it: [orElse] then runs only if Kotlin has not
  /// confirmed, within [confirmWithin], that it drew the alert.
  bool hostCritical(Set<String> kinds, void Function(String reason) orElse) {
    if (state == null || kinds.contains(AlertKind.thermalRunaway.name)) return false;
    _confirm?.cancel();
    _confirm = Timer(confirmWithin, () {
      final now = state;
      if (now == null) return;
      final shown = now.critical && kinds.contains(now.attention!['kind']) && _shownSeq >= _criticalSeq;
      final cleared = !ref
          .read(visibleAlertsProvider)
          .any((a) => a.priority == AlertPriority.critical && kinds.contains(a.kind.name));
      if (shown || cleared) return;
      logEvent('island', 'fallback_return', {'kinds': kinds.toList(), 'reason': 'timeout'});
      orElse('timeout');
    });
    return true;
  }

  /// "Locking in 8 s" under the row, with the time left as a bar, as the
  /// volume is shown. Any touch, on the island or under it, is a sign of
  /// the rider and takes it away.
  static Map<String, Object?> _lockRow(int seconds) => {
        'text': seconds > 0 ? 'Locking in $seconds s' : 'Locking now',
        'bar': seconds / AidlVehicleNotifier.idleLockWarning.inSeconds,
        // A countdown, not a share: Kotlin wrote "0%" beside "Locking".
        'percent': false,
      };

  /// A word under the row for a moment: a hold on the move refused, or
  /// the idle tuck coming.
  Map<String, Object?>? _shortLine(bool moving) => moving && _heldMoving
      ? {'text': heldMovingText}
      : _tuckPhase == 1
          ? {'text': tuckingText}
          : _tuckPhase == 2
              ? {'text': _atBottom ? 'Pull up to bring it back' : 'Pull down to bring it back'}
              : null;

  Map<String, Object?> _countdown() {
    if (_panelOpen && (_panelTimer?.isActive ?? false)) return {'ends_at': _panelEndsMs, 'ends_ms': _panelSpanMs};
    if (_tuckPhase > 0 && !_tucked) return {'ends_at': _tuckEndsMs, 'ends_ms': _tuckSpanMs};
    return const {};
  }

  void _noteIdleWarning(int? lockIn, VehicleData v) {
    final showing = lockIn != null;
    if (showing == _idleWarned) return;
    _idleWarned = showing;
    logEvent('safety', 'idle_lock_warning', {
      'shown': showing,
      'where': 'island',
      if (showing) 'in_s': lockIn else 'outcome': v.locked ? 'locked' : _lockOverdue ? 'overdue' : 'awake',
    });
  }

  void _onEvent(String method, Map<Object?, Object?> args) {
    final model = state;
    switch (method) {
      case 'shown':
        final seq = (args['seq'] as int?) ?? -1;
        final wasConfirmed = _shownSeq >= _criticalSeq;
        _shownSeq = seq;
        if (model == null) return;
        if (ref.read(outsideAppProvider)?.usableWhileRiding ?? false) {
          ref.read(promptSurfaceVisibleProvider.notifier).islandShown(true);
        }
        if (model.critical && !wasConfirmed && seq >= _criticalSeq) {
          logEvent('island', 'confirmed', {'seq': seq, 'kind': model.attention!['kind']});
        }
      // The Back service connected or went: what the access prompt and the
      // panel offer follow it.
      case 'back_service':
        ref.read(accessProvider.notifier).refresh();
        _sync('back_service');
      // OpenDash Helper linked, went, or its service was switched.
      case 'helper':
        final draws = args['drawsIsland'] == true;
        final version = args['version'] is int ? args['version'] as int : 0;
        final logged = {
          'connected': args['connected'] == true,
          'a11y': args['a11y'] == true,
          'running': args['running'] == true,
          'version': args['version'],
          'installed': args['installed'],
        };
        // Told again on every retry of a link that does not come: a line
        // only when something changed.
        if ('$logged' != _helperLogged) {
          _helperLogged = '$logged';
          logEvent('helper', 'state', logged);
        }
        _helperSent = null;
        ref.read(helperStatusProvider.notifier).report(args);
        if (draws != _helperDraws || version != _helperVersion) {
          _helperDraws = draws;
          _helperVersion = version;
          _carried = false;
          if (_panelOpen) _armPanelClose();
          _sync('helper');
        } else {
          _sendHelper();
        }
        ref.read(accessProvider.notifier).refresh();
      case 'hidden' || 'stale':
        if (method == 'stale' && args['on'] != true) return;
        ref.read(promptSurfaceVisibleProvider.notifier).islandShown(false);
        // Kotlin took the window down on its own while Dart still wanted it:
        // the model only goes out when it changes, so Dart forgets it and the
        // next keep-alive puts it back if it is still wanted.
        if (method == 'hidden' && removedByKotlin.contains(args['reason']) && state != null) {
          logEvent('island', 'state', {'from': state!.state, 'to': 'hidden', 'cause': args['reason']});
          state = null;
          _restore = true;
        }
      case 'covered':
        _covered = args['on'] == true;
        _applyCover();
      case 'dashboard':
        // Helper has already brought our activity forward.
        if (model?.content['guide'] != null) ref.read(islandGuideProvider.notifier).heard('dashboard');
        _closeDiagnostics();
      case 'present':
        // Kotlin's background sender told the vehicle "in use"
        // (`BackgroundTouch.kt`): the same sign for the dashboard's clock.
        ref.read(vehicleProvider.notifier).notePresent();
      case 'carried':
        _carried = args['on'] == true;
        if (_panelOpen) _armPanelClose();
        _sync('drag');
      case 'touch':
        // The finger lands on an island holding an alert or a countdown:
        // the touch wakes it, but the pull it becomes acts on nothing.
        _touchedHeld = _held;
        // On "Tucking away" the touch is what brings the island back, and
        // that is all the gesture does: the tap it ended in once opened the
        // trunk under the finger (api29_test, 2026-12-07).
        _waking = _tuckPhase > 0 && !_tucked;
        _resetTuck(_tucked);
        if (_panelOpen) _armPanelClose();
        // A finger on the island that is not (yet) a tap: a drag, say.
        _present();
        _sync('touch');
      case 'outside':
        _present();
        if (_panelOpen && (_outsideGrace?.isActive ?? false)) {
          logEvent('island', 'outside_ignored', const {'why': 'just_opened'});
        } else if (_panelOpen) {
          _setPanelOpen(false, 'outside');
        }
        _sync('touch');
      case 'gesture':
        _present();
        _resetTuck(_tucked);
        if (model == null || ref.read(vehicleProvider).locked) return;
        final raw = args['kind'] as String? ?? '';
        if (args['edge'] != null) _atBottom = args['edge'] == 'bottom';
        // From here on pull_down means away from the island's edge.
        final kind = _atBottom ? _mirrored(raw) : raw;
        final before = model.content['guide'] != null;
        final heldAtTouch = _touchedHeld;
        _touchedHeld = false;
        // A pull up still tucks: that is where the island was going.
        if (_waking && kind == 'pull_down') {
          _waking = false;
          logEvent('island', 'gesture', {'kind': kind, 'from': model.state, 'to': 'ignored', 'why': 'waking', 'bottom': _atBottom});
          return;
        }
        _waking = false;
        _gesture(kind, model, heldAtTouch: heldAtTouch, press: args);
        if (before) ref.read(islandGuideProvider.notifier).heard(kind);
      case 'edge':
        final bottom = args['edge'] == 'bottom';
        if (bottom == _atBottom) return;
        _atBottom = bottom;
        if (model?.content['guide'] != null) _sync('edge');
      case 'guide':
        if (model?.content['guide'] == null) return;
        if (args['choice'] == 'skip') {
          ref.read(islandGuideProvider.notifier).skip();
        } else if (args['choice'] == 'next') {
          ref.read(islandGuideProvider.notifier).next();
        }
      case 'tap':
        _present();
        // The helper's row keys (Apps) are no part of the island's
        // gesture: the row steps aside while it says "Tucking away". Nor
        // is the tucked tab's.
        if (_waking && !const {'more', 'apps', 'untuck'}.contains(args['id'])) {
          _waking = false;
          logEvent('island', 'tap_ignored', {'id': args['id'], 'why': 'waking'});
          return;
        }
        if (model != null && !ref.read(vehicleProvider).locked) {
          islandTapInHand = true;
          try {
            _tap(args['id'] as String? ?? '', model);
          } finally {
            islandTapInHand = false;
          }
        }
    }
  }

  static const derationKind = 'deration_ack';
  static const memoryLowKind = 'memory_low';

  /// READY with an app in front that is not for the ride.
  static const notForRidingKind = 'not_for_riding';

  /// Attention that waits for the rider's answer: never set aside.
  static const _answered = {'auto_park', 'auto_park_lock', 'call', derationKind};

  /// A warning or a note: it may be set aside for the panel. Not what is
  /// critical or waits for an answer.
  static bool _passive(IslandModel model) {
    final kind = model.attention?['kind'];
    return kind != null && !model.critical && !_answered.contains(kind);
  }

  void _closeDiagnostics() {
    if (!ref.read(diagnosticsOpenProvider)) return;
    ref.read(settingsScreenOpenProvider.notifier).close();
    ref.read(diagnosticsOpenProvider.notifier).close();
  }

  void _returnToDashboard(IslandModel model) {
    _panelOpen = false;
    _closeDiagnostics();
    if (model.content['over_self'] != true) ref.read(appManagerProvider.notifier).returnFromIsland();
  }

  void _tap(String id, IslandModel model) {
    final vehicle = ref.read(vehicleProvider.notifier);
    final apps = ref.read(appManagerProvider.notifier);
    final kind = model.attention?['kind'];
    if (_panelOpen) _armPanelClose();
    switch (id) {
      case 'untuck' when model.content['tucked'] == true:
        _resetTuck(false);
        uiTap('island-untuck');
        _sync('untuck');
      case 'row' when model.content['pill'] == true:
        uiTap('island-back', {'from': 'pill'});
        _returnToDashboard(model);
      // Nothing on the island can be trusted or used while the data is
      // not live, and OpenDash only mends its link to the scooter when it
      // is in front: the one useful tap is the way back.
      case 'row' when !dataLive(ref.read(vehicleProvider)):
        uiTap('island-back', {'from': 'not_live'});
        _returnToDashboard(model);
      case 'row' || 'att' when (_toggleGrace?.isActive ?? false) && (id == 'row' || _passive(model)):
        logEvent('island', 'tap_ignored', {'id': id, 'why': 'just_toggled', 'open': _panelOpen});
      case 'row':
        if (model.content['guide'] != null) ref.read(islandGuideProvider.notifier).heard('tap');
        if (_panelOpen) {
          _setPanelOpen(false, 'tap');
        } else if (model.attention == null || _passive(model)) {
          // The row above a warning opens the panel too: that is where the
          // rider's finger goes for it (seen in Chrome).
          uiTap('island-expand', {'from': ?kind});
          _setPanelOpen(true, 'tap');
        }
      // The row's Apps key, over any app. Helpers send it as 'more', its id
      // from when it read More, so either side may be the older one.
      case 'more' || 'apps' when !ref.read(ridingLockoutProvider) && sheetOverApps:
        // The row's step 1 is a tap on Apps.
        if (model.content['guide'] != null) ref.read(islandGuideProvider.notifier).heard('tap');
        final front = _frontForApps();
        final over = _appsOver(front);
        if (over == AppsOver.dash) {
          _openAllApps('helper_$id', over: over);
        } else {
          uiTap('island-all-apps', {'from': 'helper_$id', ...?_overLog(over)});
          _openSheet(SheetOrigin.nav, unseen: _unseenFor(over, front), refused: () => _setPanelOpen(true, 'sheet_refused'));
        }
      // A helper from before the sheet: its key reads More, and opens the panel.
      case 'more' when !ref.read(ridingLockoutProvider):
        if (!_panelOpen && (model.attention == null || _passive(model))) {
          uiTap('island-expand', {'from': 'helper_more'});
          _setPanelOpen(true, 'tap');
        }
      case 'hazard':
        uiTap('island-hazard');
        vehicle.toggleHazard();
      case 'highBeam' when ref.read(backupControlsProvider).contains(BackupControl.highBeam):
        uiTap('island-high-beam');
        vehicle.toggleHighBeam();
      case 'trunk' when model.content['trunk'] == true:
        uiTap('island-trunk');
        vehicle.openTrunk();
      case 'allApps' when model.content['allApps'] == true:
        _openAllApps('panel');
      case 'back':
        uiTap('island-back');
        _returnToDashboard(model);
      // The panel stays open: going back is often more than one page.
      case 'navBack' when model.content['navBack'] == true && !ref.read(ridingLockoutProvider):
        final ready = _backReady();
        uiTap('island-android-back', {'ready': ready});
        if (!ready) {
          _askForBack();
        } else {
          ref.read(platformServiceProvider).islandBack().then((ok) {
            if (ok) return;
            // The service went off between the read and the press.
            logEvent('island', 'android_back_failed', const {});
            if (ref.mounted) _askForBack();
          }).catchError((Object _) {});
        }
      case 'att' when kind == 'auto_park_lock':
        uiTap('island-back', {'from': kind});
        apps.returnFromIsland();
      // A tap on a warning or a note opens the panel, where it stays as
      // the note in the row. It never leaves the app: a brush against one
      // mid-ride once opened the dashboard.
      case 'att' when _passive(model):
        uiTap('island-expand', {'from': kind});
        _setPanelOpen(true, 'tap');
      case 'action' when kind == 'auto_park':
        uiTap('island-keep-riding');
        ref.read(safetyWatchdogProvider.notifier).cancel();
      case 'action' when kind == derationKind:
        uiTap('island-deration-ack');
        vehicle.ackLowBattery();
      case 'action' when kind == memoryLowKind:
        uiTap('island-memory-close');
        unawaited(ref.read(lowMemoryProvider.notifier).closeApps(from: 'island'));
      case 'action' when kind == 'call':
        uiTap('island-call-accept');
        vehicle.acceptCall();
      case 'action2' when kind == 'call':
        uiTap('island-call-reject');
        vehicle.rejectCall();
      default:
        final current = ref.read(outsideAppProvider);
        if (id.startsWith('app:') && current != null) {
          // Only what the panel offers now: never on the move.
          final target = _switchable(current).where((a) => a.id == id.substring(4)).firstOrNull;
          if (target == null) return;
          uiTap('island-app', {'id': target.id});
          _panelOpen = false;
          apps.launch(target);
        }
    }
  }

  /// A pull or a hold Kotlin recognised on the island or its tab
  /// (`IslandGesture.kt`). One step per pull: compact, panel, then the
  /// Apps sheet; up closes the panel, then tucks.
  static String _mirrored(String kind) => switch (kind) {
        'pull_down' => 'pull_up',
        'pull_up' => 'pull_down',
        _ => kind,
      };

  /// [kind] is already mirrored for an island at the bottom: `pull_down` is
  /// the pull away from its edge, `pull_up` the pull toward it.
  void _gesture(String kind, IslandModel model, {bool heldAtTouch = false, Map<Object?, Object?> press = const {}}) {
    final from = model.state;
    if (kind == 'held_moving') {
      // Kotlin's word that the model said moving; Dart's own is the one that counts.
      final moving = model.content['moving'] == true && ref.read(ridingLockoutProvider);
      logEvent('island', 'gesture', {'kind': 'hold_refused_moving', 'from': from, 'shown': moving});
      if (!moving) return;
      _heldMoving = true;
      _heldMovingTimer?.cancel();
      _heldMovingTimer = Timer(heldMovingFor, () {
        _heldMoving = false;
        _sync('timeout');
      });
      _sync('held_moving');
      return;
    }
    // A press held past a tap and let go before it picked the island up.
    if (kind == 'hold_short') {
      // How long and how far, from a Kotlin side that says: whether the
      // press was let go early or moved too far to be a hold.
      logEvent('island', 'hold', {
        'outcome': 'short',
        'from': from,
        if (press['ms'] is int) 'ms': press['ms'],
        if (press['travel'] is int) 'travel': press['travel'],
        'moving': model.content['moving'] == true,
      });
      return;
    }
    if (kind == 'hold') {
      logEvent('island', 'gesture', {'kind': kind, 'from': from, 'to': from, 'bottom': _atBottom});
      return;
    }
    if (model.content['pulls'] != true || heldAtTouch) {
      final why = ref.read(ridingLockoutProvider)
          ? 'moving'
          : !dataLive(ref.read(vehicleProvider))
              ? 'not_live'
              : 'held';
      logEvent('island', 'gesture', {'kind': kind, 'from': from, 'to': 'ignored', 'why': why, 'bottom': _atBottom});
      return;
    }
    switch ((kind, from)) {
      // Away from the edge it is tucked to.
      case ('pull_down', 'tucked'):
        _resetTuck(false);
        uiTap('island-untuck', {'from': 'pull'});
        _sync('untuck');
      case ('pull_down', 'compact'):
        uiTap('island-expand', {'from': 'pull'});
        _setPanelOpen(true, 'pull');
      case ('pull_down', 'panel'):
        _openAllApps('pull');
      case ('pull_down', 'controls'):
        final front = _frontForApps();
        final over = _appsOver(front);
        if (sheetOverApps && over != AppsOver.dash) {
          uiTap('island-all-apps', {'from': 'pull', ...?_overLog(over)});
          _openSheet(SheetOrigin.nav, unseen: _unseenFor(over, front), refused: () => _setPanelOpen(true, 'sheet_refused'));
        } else {
          _openAllApps('pull', over: over);
        }
      case ('pull_up', 'panel'):
        _setPanelOpen(false, 'pull');
      case ('pull_up', 'compact' || 'controls'):
        _panelTimer?.cancel();
        _tucked = true;
        _sync('pull_tuck');
      default:
        logEvent('island', 'gesture', {'kind': kind, 'from': from, 'to': 'ignored', 'why': 'no_step', 'bottom': _atBottom});
        return;
    }
    logEvent('island', 'gesture', {'kind': kind, 'from': from, 'to': state?.state ?? 'hidden', 'bottom': _atBottom});
  }

  /// All apps from the panel: the Apps sheet over the app where it can
  /// be ([sheetOverApps]), else the dash comes forward with the sheet on
  /// it. Refused (a page that hides app overlays), the panel stays.
  void _openAllApps(String from, {AppsOver? over}) {
    if (ref.read(ridingLockoutProvider) || ref.read(vehicleProvider).locked || _held) return;
    final front = over == null ? _frontForApps() : _front;
    over ??= _appsOver(front);
    uiTap('island-all-apps', {'from': from, ...?_overLog(over)});
    if (sheetOverApps && over != AppsOver.dash) {
      _openSheet(SheetOrigin.island, unseen: _unseenFor(over, front), refused: () {});
      return;
    }
    final model = state;
    _panelOpen = false;
    _panelTimer?.cancel();
    if (model != null) _returnToDashboard(model);
    ref.read(appLauncherOpenProvider.notifier).open();
  }

  Map<String, Object?>? _guide(bool not, {bool row = false}) {
    final step = ref.read(islandGuideProvider);
    if (not || step == null || !guideCanShow) return null;
    return {
      'step': step.name,
      'index': step.index + 1,
      'of': GuideStep.values.length,
      'text': step.textFor(row: row, bottom: _atBottom),
      'next': step.index == GuideStep.values.length - 1 ? 'Done' : 'Next',
      'skip': 'Skip',
    };
  }

  /// For the tap's log: over what the sheet was asked for, when not the app.
  static Map<String, Object?>? _overLog(AppsOver over) => switch (over) {
    AppsOver.app => null,
    AppsOver.settings => {'over': 'settings'},
    AppsOver.dash => {'over': 'android_page'},
  };

  void _openSheet(SheetOrigin from, {required Duration unseen, required void Function() refused}) {
    if (_held) return;
    _panelTimer?.cancel();
    final panel = _panelOpen;
    // The island's model goes before the window is asked for, so the
    // helper (above every app overlay) has taken the panel down by the
    // time the sheet draws its first frame.
    _panelOpen = false;
    _sheetOpening = true;
    _sync('sheet');
    final sheet = ref.read(overlaySheetProvider.notifier);
    sheet.open(from, unseen: unseen).then((ok) {
      _sheetOpening = false;
      if (ok || !ref.mounted) return;
      // The window could not go up over this app: the rider asked for
      // Apps, and the dash brings it (audit 2026-12-12 I8).
      if (!keepOnRefusal.contains(sheet.refusal)) {
        logEvent('apps', 'sheet_fallback', {'from': from.name, 'reason': 'overlay_refused', 'why': sheet.refusal});
        final model = state;
        _panelOpen = false;
        _panelTimer?.cancel();
        if (model != null) _returnToDashboard(model);
        ref.read(appLauncherOpenProvider.notifier).open();
        return;
      }
      if (panel) {
        _setPanelOpen(true, 'sheet_refused');
      } else {
        _sync('sheet_refused');
      }
      refused();
    });
  }

  /// Refusals after which the island stays as it was: riding or locked,
  /// a sheet already up, no dashboard to lend, and Android's installer or
  /// permission page in OpenDash's own task, which the way to the dash
  /// (CLEAR_TOP) would end unanswered (audit 2026-12-12 I7).
  static const keepOnRefusal = {'riding', 'locked', 'off', 'open', 'no_activity', 'no_engine', 'own_page'};

  bool _touchedHeld = false;

  /// The finger now down came down on "Tucking away": its gesture only
  /// brings the island back.
  bool _waking = false;

  void _resetTuck(bool tucked) {
    _tuckTimer?.cancel();
    _tuckTimer = null;
    _tuckPhase = 0;
    _tucked = tucked;
  }

  // Only interactions extend the idle period. Vehicle samples can arrive
  // many times a second and must never keep a quiet menu on screen.
  bool _quietTab(bool eligible, {bool waiting = false}) {
    if (!eligible || _carried) {
      _resetTuck(false);
    } else if (waiting) {
      _resetTuck(_tucked);
    } else if (!_tucked) {
      // The hint comes on top of the quiet time: taken from it, the row was
      // up only ~2 s, too short to reach Apps (2026-12-07, 2026-12-12).
      _tuckTimer ??= Timer(tuckAfter - tuckWarning, () => _tuckStep(1));
    }
    return _tucked;
  }

  /// "Tucking away" (1), then, for the first few tucks, how to bring it
  /// back (2), then the tuck.
  void _tuckStep(int phase) {
    final hint = _tuckHint;
    _waking = false;
    if (phase == 1) {
      _tuckSpanMs = (hint ? tuckHintFor : tuckWarning).inMilliseconds;
      _tuckEndsMs = nowMs + _tuckSpanMs;
    }
    if (phase > (hint ? 2 : 1)) {
      _tuckTimer = null;
      _tuckPhase = 0;
      _tucked = true;
      if (hint) {
        _tuckHints = _tuckHints! + 1;
        PrefsService.setInt(PrefsKeys.islandTuckHints, _tuckHints!);
      }
      _sync('idle_tuck');
      return;
    }
    _tuckPhase = phase;
    _tuckTimer = Timer(phase == 1 ? tuckWarning : tuckHintFor - tuckWarning, () => _tuckStep(phase + 1));
    _sync(phase == 1 ? 'tuck_warning' : 'tuck_hint');
  }

  void _setPanelOpen(bool on, String cause) {
    _panelOpen = on;
    if (on && !_openedOnce) {
      _opened = true;
      PrefsService.setBool(PrefsKeys.islandOpened, true);
    }
    _panelTimer?.cancel();
    _panelFresh?.cancel();
    _outsideGrace?.cancel();
    _toggleGrace?.cancel();
    if (cause == 'tap' || cause == 'pull') _toggleGrace = Timer(toggleGrace, () {});
    if (on) {
      _armPanelClose();
      _panelFresh = Timer(panelKeptAfterOpen, () {});
      _outsideGrace = Timer(outsideGrace, () {});
    }
    _sync(cause);
    if (on) unawaited(ref.read(recentAppsProvider.notifier).refresh());
  }

  void _armPanelClose() {
    _panelTimer?.cancel();
    if (_carried) return;
    final after = ref.read(ridingLockoutProvider) ? panelAutoCloseMoving : panelAutoClose;
    _panelSpanMs = after.inMilliseconds;
    _panelEndsMs = nowMs + _panelSpanMs;
    _panelTimer = Timer(after, () => _setPanelOpen(false, 'timeout'));
  }
}
