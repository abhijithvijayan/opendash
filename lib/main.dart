import 'package:flutter/gestures.dart' show DeviceGestureSettings;

import 'dart:math' as math;
import 'dart:async';

import 'widgets/overlays/community_card.dart';
import 'widgets/overlays/theme_rate_card.dart';
import 'widgets/overlays/ask_quota_recorder.dart';
import 'widgets/overlays/flagged_app_card.dart';

import 'dart:convert';

import 'models/app_catalog.dart' show CatalogStore;
import 'widgets/overlays/storage_warning_card.dart';
import 'widgets/overlays/update_card.dart';
import 'widgets/overlays/notice_card.dart';
import 'widgets/overlays/companion_covers.dart';
import 'widgets/overlays/qr_card_dialog.dart';
import 'screens/settings/touch_test_screen.dart';
import 'state/emergency_sos.dart';
import 'state/parental_fence.dart';
import 'state/outside_apps.dart';
import 'state/touch_test.dart';
import 'state/companion_query.dart';
import 'state/phone_sound.dart';
import 'state/projection_link.dart';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'constants.dart';
import 'dev/dev_panel.dart';
import 'screens/bluetooth/bt_devices_screen.dart';
import 'screens/boot/boot_screen.dart';
import 'screens/diagnostics/diagnostics_screen.dart';
import 'screens/charging/charging_screen.dart';
import 'screens/dashboard/dashboard_screen.dart';
import 'screens/apps/apps_sheet.dart';
import 'screens/apps/app_placeholder_screen.dart';
import 'screens/locked/locked_screen.dart';
import 'screens/ota/ota_screen.dart';
import 'screens/safe_mode/safe_mode_screen.dart';
import 'screens/safety/safety_overlay.dart';
import 'screens/service/service_mode_screen.dart';
import 'screens/settings/licenses_screen.dart';
import 'screens/settings/settings_screen.dart';
import 'screens/settings/theme_library_screen.dart';
import 'screens/settings/settings_look.dart';
import 'screens/sleep/sleep_screen.dart';
import 'state/passcode_gate.dart';
import 'state/prompt_surface.dart';
import 'state/ride_overlays.dart';
import 'state/riding_lockout.dart';
import 'services/frame_stats.dart';
import 'services/analytics_health.dart';
import 'services/analytics_heartbeat.dart';
import 'services/analytics_logger.dart';
import 'services/exit_seen.dart';
import 'services/recovery_service.dart';
import 'services/diagnostics_methods.dart';
import 'services/analytics_transitions.dart';
import 'services/platform_provider.dart';
import 'services/prefs_service.dart';
import 'services/ride_tracker.dart';
import 'services/trusted_clock.dart';
import 'providers/battery_diagnostics_provider.dart';
import 'providers/mock_provider.dart';
import 'providers/vehicle_provider.dart';
import 'dev/island_preview.dart';
import 'state/bus_log_state.dart';
import 'state/dash_island.dart';
import 'state/app_surface.dart';
import 'state/dash_snapshot.dart';
import 'state/flow_probe.dart';
import 'state/update_hint.dart';
import 'state/usage_ping.dart';
import 'state/alert_state.dart';
import 'state/access_state.dart';
import 'state/apps_state.dart';
import 'state/catalog_state.dart';
import 'state/gallery_state.dart';
import 'state/crash_recovery.dart';
import 'state/theme_boot_guard.dart';
import 'state/ui_alive.dart';
import 'state/energy_used_state.dart';
import 'state/error_state.dart';
import 'state/fault_history_state.dart';
import 'state/greeting_state.dart';
import 'state/media_state.dart';
import 'state/overlay_state.dart';
import 'state/theme_state.dart';
import 'state/active_theme.dart';
import 'state/theme_handoff.dart';
import 'state/companion_setup.dart';
import 'state/update_offer.dart';
import 'state/theme_offer.dart';
import 'state/pack_inbox.dart';
import 'state/pack_registry.dart';
import 'state/theme_migration.dart';
import 'state/theme_states.dart';
import 'state/whats_new.dart';
import 'state/hints.dart';
import 'state/control_panel.dart';
import 'state/diagnostics_absent.dart';
import 'theme/signal_colors.dart';
import 'themes/engine/theme_api.dart' show AppsEntry, LockStyle, QuickControlsPull;
import 'themes/engine/wallpaper_glass.dart' show GlassScope, StripGlass;
import 'state/strip_edge.dart';
import 'widgets/controls/apps_swipe_zone.dart';
import 'state/safety_watchdog.dart';
import 'state/screen_state.dart';
import 'widgets/controls/control_panel.dart';
import 'widgets/controls/edge_handle.dart';
import 'widgets/controls/edge_swipe.dart';
import 'theme/colors.dart';
import 'theme/typography.dart';
import 'widgets/overlays/terms_prompt.dart';
import 'widgets/overlays/hint_chip.dart';
import 'widgets/overlays/unchecked_scooter_dialog.dart';
import 'widgets/overlays/alert_overlay.dart';
import 'widgets/overlays/auto_park_modal.dart';
import 'widgets/overlays/low_battery_ack_card.dart';
import 'widgets/overlays/bt_pairing_overlay.dart';
import 'widgets/overlays/call_overlay.dart';
import 'widgets/overlays/connection_badge.dart';
import 'widgets/overlays/error_overlay.dart';
import 'state/cell_firewall_state.dart';
import 'state/drive_lte_state.dart';
import 'state/firmware_block_state.dart';
import 'state/low_memory.dart';
import 'state/memory_guard.dart';
import 'widgets/overlays/firmware_overlays.dart';
import 'state/firmware_state.dart';
import 'state/link_state.dart';
import 'state/link_update.dart';
import 'state/ota_state.dart';
import 'services/build_info.dart';
import 'widgets/overlays/access_prompt_overlay.dart';
import 'widgets/overlays/passcode_gate_overlay.dart';
import 'widgets/overlays/restart_confirm_overlay.dart';
import 'widgets/overlays/soh_dialog.dart';
import 'widgets/overlays/toast_overlay.dart';
import 'state/touch_watch.dart';
import 'widgets/overlays/trip_reset_dialog.dart';
import 'widgets/overlays/volume_overlay.dart';
import 'widgets/overlays/theme_trial_bar.dart';
import 'widgets/overlays/style_preview_bar.dart';
import 'widgets/overlays/theme_offer_card.dart';
import 'widgets/overlays/whats_new_card.dart';
import 'widgets/status_bar/overlay_toolbar.dart';
import 'widgets/status_bar/status_bar.dart';
import 'theme/tokens.dart';
import 'state/auto_brightness.dart';
import 'state/bt_settings.dart';
import 'state/last_known.dart';
import 'widgets/overlays/phone_pairing_overlay.dart';

const designSize = Size(1280, 768);

AnalyticsHeartbeat? _heartbeat;
RideTracker? _rides;

/// The container [_start] most recently built (a crash retry builds a new
/// one), for the process-wide lifecycle listener.
ProviderContainer? _currentContainer;

/// True whenever OpenDash is the foreground activity. Flipped by the
/// `AppLifecycleListener` below. Boot-time force-stop checks this so it
/// doesn't kill stock HHMIC the user just intentionally launched.
bool _foreground = true;
bool _systemThemeRecovery = false;

AidlVehicleNotifier? _aidlVehicle() {
  final vehicle = _currentContainer?.read(vehicleProvider.notifier);
  return vehicle is AidlVehicleNotifier ? vehicle : null;
}

bool _fellBack = false;

/// More starts of a newly installed build than `UpdateRecord.MAX_STARTS`
/// with none reaching a stable dashboard.
Future<bool> _updateFellBack() async {
  try {
    final record = defaultPlatformService().updateRecord();
    final to = record['to'], starts = record['starts'];
    return to is int &&
        to != 0 &&
        to == record['installed'] &&
        starts is int &&
        starts > 3;
  } catch (_) {
    return false;
  }
}

Future<List<int>?> _loadSystemClassic() async {
  try {
    final bytes = await rootBundle.load('assets/system/classic.odtheme');
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } catch (_) {
    return null;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  bootMark('main_entered');
  // HHMIS has one callback slot. Once, right after an install,
  // stock HHMIC was still alive, took the slot a second after our bind and
  // got the passcode answer and the unlock, so the lock screen never heard.
  // The Kotlin bind lands ~2.5 s after this, so kill HHMIC first; the 20 s
  // timer in _start stays for an HHMIC that autostarts later at cold boot.
  // Only intervene with stock if OpenDash still
  // holds the HOME role. A rider who switched launchers shouldn't have
  // their choice fought.
  // For a trial of an update that does not start
  // (`OPENDASH_CRASH=dart scripts/deploy.sh`); never in a release.
  if (const String.fromEnvironment('OPENDASH_CRASH') == 'dart') {
    // The process ends, as a build whose Dart side cannot run would.
    exit(1);
  }
  // A debug build may carry a catalogue of its own, to try notices on an
  // emulator (`--dart-define=OPENDASH_DEBUG_CATALOG=<base64 of the JSON>`,
  // with an `issued` above the published one). kDebugMode is a constant
  // false in a release, so a release compiles none of this.
  if (kDebugMode &&
      const String.fromEnvironment('OPENDASH_DEBUG_CATALOG').isNotEmpty) {
    CatalogStore.debugUseBundled(
      utf8.decode(
        base64.decode(const String.fromEnvironment('OPENDASH_DEBUG_CATALOG')),
      ),
    );
  }
  await PrefsService.init();
  // Preserve every profile's selected gallery theme in app storage before
  // replacing a build that still carried the old theme assets. The migration
  // is local, so it also works when an update has taken the scooter offline.
  await ThemeMigration.atBoot();
  // Boot recovery runs before Riverpod and vehicle discovery.
  recoveryService.executeAbsent = DiagnosticsAbsent.atBoot().contains(
    DiagMethod.execute,
  );
  if (useAidlVehicle) {
    unawaited(() async {
      // An update that has started too often without reaching a stable
      // dashboard: MainActivity has opened the stock dashboard as the way
      // out, and it is left alone.
      if (await _updateFellBack()) {
        _fellBack = true;
        logEvent('recovery', 'boot_force_stop', {
          'success': false,
          'skipped': 'update_fallback',
        });
      } else if (defaultPlatformService().isDefaultHome()) {
        await recoveryService.forceStopStockDashboard();
      } else {
        logEvent('recovery', 'boot_force_stop', {
          'success': false,
          'skipped': 'not_home',
        });
      }
    }());
  }
  final firstStart = WhatsNew.firstStart();
  WhatsNew.decideSeen();
  final themesReady = PackRegistry.atBoot(
    systemClassic: await _loadSystemClassic(),
  );
  _systemThemeRecovery = !themesReady;
  if (themesReady) {
    ThemeOffer.decideSeen(firstStart: firstStart);
  } else {
    logEvent('theme', 'system_classic_unavailable');
  }
  bootMark('installed_themes_loaded');
  registerFontLicenses();
  TrustedClock.init();
  await _startAnalytics();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  // A dash that froze and never came back, as the Android watchdog saw it.
  _hungAtBoot = await defaultPlatformService().uiHangTake();
  if (_hungAtBoot != null) {
    logEvent('app', 'ui_hang_last_run', {'theme': _hungAtBoot});
  }
  var themeHandoffPending = false;
  try {
    themeHandoffPending =
        await defaultPlatformService().companionThemePending() != null;
  } catch (_) {}
  AppErrorNotifier.onRestart = _start;
  if (themesReady) {
    _start(themeHandoffPending: themeHandoffPending);
  } else {
    _startSystemThemeRecovery(
      firstStart: firstStart,
      themeHandoffPending: themeHandoffPending,
    );
  }
}

/// The theme the last process froze on, for the first [_start] only.
String? _hungAtBoot;

/// The typefaces used by the theme renderer are not packages, so Flutter's
/// NOTICES do not carry their licences; Settings →
/// Licences lists them from here.
void registerFontLicenses() {
  for (final (family, path) in const [
    ('Archivo (font)', 'assets/fonts/OFL.txt'),
    ('Barlow Condensed (font)', 'assets/fonts/OFL-BarlowCondensed.txt'),
    ('Chakra Petch (font)', 'assets/fonts/OFL-ChakraPetch.txt'),
  ]) {
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks([
        family,
      ], await rootBundle.loadString(path));
    });
  }
}

/// Opens the JSONL log in the app's external files dir and writes the
/// session header.
/// Nothing here may stop the dashboard from starting.
Future<void> _startAnalytics() async {
  final logger = AnalyticsLogger.instance;
  Directory? dir;
  var device = const <String, String>{};
  try {
    final platform = defaultPlatformService();
    final path = platform.externalFilesDir();
    if (path != null) dir = Directory(path);
    device = platform.deviceInfo();
    BuildInfo.number = int.tryParse(device['version_code'] ?? '');
    final firmwareBuild = int.tryParse(device['build_time_ms'] ?? '');
    final uptime = int.tryParse(device['elapsed_realtime_ms'] ?? '');
    if (firmwareBuild != null && firmwareBuild > 0 && uptime != null) {
      TrustedClock.configure(
        firmwareBuildMs: firmwareBuild,
        elapsedRealtimeMs: uptime,
      );
    }
  } catch (e) {
    debugPrint('[analytics] platform lookup failed: $e');
  }
  await logger.init(
    enabled: PrefsService.getBool(PrefsKeys.analyticsEnabled, true),
    directory: dir,
    lookup: !kIsWeb && Platform.isAndroid
        ? () {
            final path = defaultPlatformService().externalFilesDir();
            return path == null ? null : Directory(path);
          }
        : null,
  );
  if (dir == null) {
    debugPrint('[analytics] no external dir; events stay in memory');
  }
  installAnalyticsBridge();
  logger.log('app', 'start', {
    'version': appVersion,
    'git_sha': BuildInfo.gitSha,
    'build': BuildInfo.number,
    'build_mode': kReleaseMode
        ? 'release'
        : (kProfileMode ? 'profile' : 'debug'),
    'device_model': device['model'],
    'android_release': device['release'],
    'log_path': logger.currentFilePath,
    'mock_vehicle': !useAidlVehicle,
  });
  // Which head unit and which stock software: what every other line of a
  // log from someone else's scooter has to be read against.
  logger.log(
    'survey',
    'device',
    {
      for (final key in const [
        'manufacturer',
        'model',
        'board',
        'hardware',
        'abis',
        'release',
        'sdk',
        'security_patch',
        'build_id',
      ])
        key: device[key],
      'firmware_built_ms': int.tryParse(device['build_time_ms'] ?? ''),
      'ram_mb': int.tryParse(device['ram_mb'] ?? ''),
      // The scooter's own density (installs before 0.3.5 forced 160); OpenDash
      // scales its 1280x768 canvas to the screen at any density.
      'screen_px': device['screen_px'],
      'density': int.tryParse(device['density'] ?? ''),
      'density_default': int.tryParse(device['density_default'] ?? ''),
      'stock_packages': (device['stock_packages'] ?? '')
          .split(';')
          .where((p) => p.isNotEmpty)
          .toList(),
      'props': (device['system_props'] ?? '')
          .split('\n')
          .where((p) => p.isNotEmpty)
          .toList(),
      'sensors': (device['sensors'] ?? '')
          .split('\n')
          .where((p) => p.isNotEmpty)
          .toList(),
    },
    const {'stock_packages', 'props', 'sensors'},
  );
  // Kept alive for the whole process; there is no detach-and-rebuild.
  bool overlaid() =>
      !_systemThemeRecovery &&
      _currentContainer?.read(appSurfaceProvider) == AppSurface.overlay;
  final gate = OverlayLifecycleGate(overlaid);
  AppLifecycleListener(
    onStateChange: (state) => logger.log('app', 'lifecycle', {
      'state': state.name,
      if (overlaid()) 'surface': 'overlay',
    }),
    // The HHMIS slot watchdog runs only while we are in front; paused, the
    // stock dashboard may own the slot.
    onResume: () {
      if (!gate.resume()) return;
      _foreground = true;
      _aidlVehicle()?.onLifecycleResume();
      if (_systemThemeRecovery) return;
      if (useAidlVehicle) {
        _currentContainer
            ?.read(batteryDiagnosticsProvider.notifier)
            .onLifecycleResume();
      }
      // The mock has no HHMIS link to say it: without this the island never
      // came up in a mock build on an emulator.
      if (!useAidlVehicle) {
        _currentContainer
            ?.read(promptSurfaceVisibleProvider.notifier)
            .screenShown(true);
      }
      // Back from the system installer or the "Install unknown apps" screen.
      _currentContainer?.read(appManagerProvider.notifier).onResume();
    },
    onInactive: () {
      if (_systemThemeRecovery || !gate.inactive()) return;
      _currentContainer?.read(appManagerProvider.notifier).onInactive();
    },
    onPause: () {
      if (!gate.pause()) return;
      _foreground = false;
      _aidlVehicle()?.onLifecyclePause();
      if (_systemThemeRecovery) return;
      if (useAidlVehicle) {
        _currentContainer
            ?.read(batteryDiagnosticsProvider.notifier)
            .onLifecyclePause();
      }
      if (!useAidlVehicle) {
        _currentContainer
            ?.read(promptSurfaceVisibleProvider.notifier)
            .screenShown(false);
      }
    },
    onDetach: () {
      _heartbeat?.stop();
      _rides?.stop();
      logger.log('app', 'detach');
      logger.dispose();
    },
  );
  AnalyticsHealthSampler().start();
}

/// A fresh container every time, so a retry after a crash starts clean.
void _start({bool themeHandoffPending = false}) {
  _systemThemeRecovery = false;
  ErrorWidget.builder = (_) => ColoredBox(color: DashColors.ink);
  // Before anything reads the theme: one the catalogue took off is left
  // here, and one that keeps OpenDash from starting is set aside.
  ThemeWithdrawal.atBoot();
  ThemeBootGuard.atBoot(
    hung: _hungAtBoot,
    themeHandoffPending: themeHandoffPending,
  );
  _hungAtBoot = null;
  final container = ProviderContainer();
  _currentContainer = container;
  installErrorHandlers(container);
  container.read(themeBootGuardProvider);
  // Kept alive from the start: it moves a rider off a theme taken off.
  container.read(themeWithdrawalProvider);
  container.read(uiAliveProvider);
  installAnalyticsTransitions(container);
  FrameStats(
    moving: () => container.read(vehicleProvider).speed > 0,
    lockout: () => container.read(ridingLockoutProvider),
    surface: () => container.read(appSurfaceProvider) == AppSurface.overlay
        ? 'overlay'
        : container.read(appLauncherOpenProvider)
        ? 'apps_sheet'
        : 'dash',
  ).start();
  // Kept alive from the start: it listens for an app going in front.
  container.read(dashIslandProvider);
  installAppSurface(container);
  container.read(accessProvider);
  // Before a way out to the stock dashboard is drawn: removed or turned
  // off, it is not offered.
  container.read(stockMissingProvider);
  // The bus log is on by default; it keeps running unless turned off.
  if (useAidlVehicle) container.read(busLogProvider);
  if (useAidlVehicle) {
    unawaited(container.read(memoryGuardProvider.notifier).reportLastRestart());
  }
  // Off the start: a filtered read of the system log, once.
  if (!kIsWeb && Platform.isAndroid) Timer(const Duration(seconds: 20), () => unawaited(ExitSeen.logNew()));
  LowMemoryNotifier.watching = true;
  container.read(lowMemoryProvider);
  // Ola's firmware updates kept off at the scooter, on by default.
  if (!kIsWeb && Platform.isAndroid) {
    FirmwareBlockNotifier.watching = true;
    container.read(firmwareBlockProvider);
    // Incoming connections over mobile data blocked, on by default; Kotlin
    // applies it, this reads it and keeps DiagnosticsAbsent in step.
    CellFirewallNotifier.watching = true;
    container.read(cellFirewallProvider);
    // Mobile data kept on while riding after a 12 V dip latched Ola's
    // switch-off, on by default.
    DriveLteNotifier.watching = true;
    container.read(driveLteProvider);
    // No floating window of an app that is not for riding on the move.
    RideOverlays.watching = true;
    container.read(rideOverlaysProvider);
  }
  _heartbeat?.stop();
  _heartbeat = AnalyticsHeartbeat(container)..start();
  _rides?.stop();
  _rides = RideTracker(container)..start();
  runApp(
    UncontrolledProviderScope(container: container, child: const OpenDashApp()),
  );
  bootMark('runApp_called');
  WidgetsBinding.instance.addPostFrameCallback((_) {
    bootMark('first_frame');
    _logCanvas('first_frame');
    // Packs checked on another build are checked again, after the dash is up.
    unawaited(container.read(packInboxProvider.notifier).recheck());
  });
  WidgetsBinding.instance.addObserver(_CanvasMetricsLog());
  // Stock HHMIC may have autostarted alongside us at cold boot. Kill it
  // after a grace window to free its ~635 MB RAM. Verified safe on the
  // scooter: HHMIC is not in HOHS's PROCESS_LIST so this never triggers the
  // SOM watchdog reboot.
  //
  // If the rider intentionally launched stock inside this 20 s grace window
  // (observed: a `launch_stock_dashboard` at +16 s followed
  // by this timer killing it at +20 s), we're backgrounded by then — skip
  // the kill so the user's choice wins.
  Timer(const Duration(seconds: 20), () async {
    if (_fellBack) return;
    if (!_foreground) {
      logEvent('recovery', 'boot_force_stop', {
        'success': false,
        'skipped': 'backgrounded',
      });
      return;
    }
    // Also skip if OpenDash no longer owns HOME.
    if (!defaultPlatformService().isDefaultHome()) {
      logEvent('recovery', 'boot_force_stop', {
        'success': false,
        'skipped': 'not_home',
      });
      return;
    }
    // Logged before as well: a force-stop that takes OpenDash with it
    // never returns to log its outcome.
    logEvent('recovery', 'boot_force_stop', {'started': true});
    final ok = await recoveryService.forceStopStockDashboard();
    logEvent('recovery', 'boot_force_stop', {'success': ok});
  });
}

/// A bad or missing bundled pack cannot use the normal app shell because
/// that shell starts theme providers before drawing Safe Mode. This smaller
/// shell keeps the existing OTA and Companion recovery actions available.
void _startSystemThemeRecovery({
  required bool firstStart,
  required bool themeHandoffPending,
}) {
  _systemThemeRecovery = true;
  final container = ProviderContainer(
    overrides: [
      storedThemeIdProvider.overrideWith(_RecoveryStoredThemeId.new),
    ],
  );
  _currentContainer = container;
  container.read(crashRecoveryProvider.notifier).enterSafeMode(
    why: 'The bundled Classic theme pack is missing or invalid. Update OpenDash to restore it.',
  );
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: _SystemThemeRecoveryApp(
        onRetry: () {
          unawaited(_retrySystemTheme(
            firstStart: firstStart,
            themeHandoffPending: themeHandoffPending,
          ));
        },
      ),
    ),
  );
  bootMark('runApp_called');
  WidgetsBinding.instance.addPostFrameCallback((_) {
    bootMark('first_frame');
    _logCanvas('first_frame');
  });
  WidgetsBinding.instance.addObserver(_CanvasMetricsLog());
}

Future<void> _retrySystemTheme({
  required bool firstStart,
  required bool themeHandoffPending,
}) async {
  final ready = PackRegistry.atBoot(systemClassic: await _loadSystemClassic());
  if (!ready) {
    logEvent('theme', 'system_classic_retry_failed');
    return;
  }
  ThemeOffer.decideSeen(firstStart: firstStart);
  _currentContainer?.dispose();
  _currentContainer = null;
  _start(themeHandoffPending: themeHandoffPending);
}

class _SystemThemeRecoveryApp extends StatelessWidget {
  const _SystemThemeRecoveryApp({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: appName,
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: DashColors.ink,
      fontFamily: DashText.family,
      colorScheme: ColorScheme.dark(
        primary: DashColors.bone,
        surface: DashColors.ink,
      ),
      useMaterial3: true,
    ),
    home: Center(
      child: FittedBox(
        child: SizedBox.fromSize(
          size: designSize,
          child: Stack(
            fit: StackFit.expand,
            children: [
              SafeModeScreen(recoveryOnly: true, onRetry: onRetry),
              const AccessPromptOverlay(recoveryOnly: true),
              const PasscodeGateOverlay(lockStyle: LockStyle()),
              const QrCardDialog(),
              const AutoParkModal(),
              const SafetyOverlay(),
            ],
          ),
        ),
      ),
    ),
  );
}

class _RecoveryStoredThemeId extends StoredThemeId {
  @override
  String build() => 'classic';
}

class OpenDashApp extends ConsumerWidget {
  const OpenDashApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: DashColors.ink,
        fontFamily: DashText.family,
        colorScheme: ColorScheme.dark(
          primary: DashColors.bone,
          surface: DashColors.ink,
        ),
        useMaterial3: true,
      ),
      home: const DesignCanvas(),
      builder: (context, child) => _Surface(child: child!),
    );
  }
}

/// Over another app only the Apps sheet is drawn; the dash is kept, not
/// painted and its tickers held, so the hand-back costs no rebuild. Here,
/// not in [OpenDashApp], so a hand-over does not rebuild the MaterialApp.
class _Surface extends ConsumerWidget {
  const _Surface({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overlay = ref.watch(appSurfaceProvider) == AppSurface.overlay;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: overlay,
          child: TickerMode(enabled: !overlay, child: child),
        ),
        if (overlay) const OverlayAppsSheet(),
      ],
    );
  }
}

/// The head unit is 1280x768 physical pixels at ~1.5 dpr, so Flutter's
/// logical size is not 1280x768. Everything is laid out on the design
/// canvas and scaled to whatever the window gives us.
int _lastBlockedTouchMicros = -1;

/// The canvas as Flutter sees it: at the first frame, and again whenever
/// the display changes. 2026-11-27: a reboot drew the first frame at
/// density 480, the stock software put 236 back a second later, and the
/// keypad took no digit for 76 s.
String? _lastCanvas;

void _logCanvas(String why) {
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  if (view == null) return;
  final dpr = view.devicePixelRatio;
  final data = {
    'physical_w': view.physicalSize.width.round(),
    'physical_h': view.physicalSize.height.round(),
    'dpr': dpr,
    'logical_w': (view.physicalSize.width / dpr).round(),
    'logical_h': (view.physicalSize.height / dpr).round(),
    'design_w': designSize.width.round(),
    'design_h': designSize.height.round(),
  };
  final key = '${data['physical_w']}x${data['physical_h']}@$dpr';
  if (key == _lastCanvas) return;
  _lastCanvas = key;
  logEvent('ui', 'canvas_insets', {...data, 'why': why});
}

class _CanvasMetricsLog with WidgetsBindingObserver {
  @override
  void didChangeMetrics() => WidgetsBinding.instance.addPostFrameCallback(
    (_) => _logCanvas('metrics'),
  );
}

/// Every touch on the lock screen, so a keypad that "did not respond" can
/// be told apart from touches landing elsewhere. One inside the keypad
/// carries no position (it would give the passcode away); one outside
/// carries a 40 px cell of the design canvas.
void _logLockTouch(WidgetRef ref, PointerDownEvent e) {
  if (ref.read(screenStateProvider) != ScreenState.locked) return;
  final p = e.localPosition;
  final inPad = LockedScreen.keypadRectFor(
    ref.read(activeSkinProvider).host.lock,
  ).contains(p);
  logEvent('ui', 'lock_touch', {
    'in_keypad': inPad,
    if (!inPad) 'x': (p.dx / 40).floor() * 40,
    if (!inPad) 'y': (p.dy / 40).floor() * 40,
    'dpr': WidgetsBinding
        .instance
        .platformDispatcher
        .implicitView
        ?.devicePixelRatio,
  });
}

/// Every touch on the move, with where it landed: a `ui.tap` logs only the
/// taps that found a control, so a finger that missed one on a bumpy road
/// left no trace and no way to tell how far off it was. A touch with no
/// `ui.tap` at the same moment is a miss, and its place says of what. Not
/// while locked or with a passcode pad up: a place there is a digit.
final _rideTouches = <int, Stroke>{};

void _rideTouchDown(WidgetRef ref, PointerDownEvent e) {
  if (!ref.read(ridingLockoutProvider) ||
      ref.read(vehicleProvider).locked ||
      ref.read(passcodeGateProvider).open) {
    return;
  }
  _rideTouches[e.pointer] = Stroke(
    e.localPosition,
    AnalyticsLogger.instance.monoMicros,
  );
}

void _rideTouchUp(PointerEvent e, {bool cancelled = false}) {
  final s = _rideTouches.remove(e.pointer);
  if (s == null) return;
  s.move(e.localPosition, AnalyticsLogger.instance.monoMicros);
  logEvent('ui', 'ride_touch', {
    'x': (s.down.dx / 8).round() * 8,
    'y': (s.down.dy / 8).round() * 8,
    'ms': s.ms,
    'travel': s.travel.round(),
    if (cancelled) 'cancelled': true,
  });
}

void _logBlockedTouch() {
  final now = AnalyticsLogger.instance.monoMicros;
  if (_lastBlockedTouchMicros >= 0 && now - _lastBlockedTouchMicros < 1000000) {
    return;
  }
  _lastBlockedTouchMicros = now;
  logEvent('ui', 'touch_blocked', {'reason': 'head_unit_power'});
}

class DesignCanvas extends ConsumerWidget {
  const DesignCanvas({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The VCU cuts the head-unit's 12 V rail some seconds after it flips
    // BOOL_HEAD_UNIT_POWER_FLAG to false. Stock HHMIC gates touches with
    // `IKanziView.setTouchDisabled(true)` in that grace window; we do the
    // same so a trailing tap doesn't fire a stale action.
    final touchDisabled = ref.watch(
      vehicleProvider.select((v) => v.touchDisabled),
    );
    return ColoredBox(
      color: ref.watch(uiThemeProvider).ink,
      child: LayoutBuilder(
        builder: (context, box) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            gestureSettings: DeviceGestureSettings(
              touchSlop: touchSlopFor(box.biggest),
            ),
          ),
          child: _canvas(context, ref, touchDisabled),
        ),
      ),
    );
  }

  /// How far a finger may move and still tap, in design pixels: Flutter's
  /// 18 logical px at the head unit's own density (236, ratio 1.475), where
  /// every touch on OpenDash has been tried. Flutter measures it in logical
  /// pixels, which change with the display density while the canvas does
  /// not; the scooter sets its density at boot and any app may change it
  /// (2026-11-27: one boot came up at 480, where a tap could slide twice as
  /// far). Drags start at twice this.
  static const touchSlopDesign = 26.5;

  /// [touchSlopDesign] in the logical pixels of a canvas fitted to [screen].
  static double touchSlopFor(Size screen) {
    final scale = math.min(
      screen.width / designSize.width,
      screen.height / designSize.height,
    );
    return touchSlopDesign * (scale.isFinite && scale > 0 ? scale : 1);
  }

  Widget _canvas(BuildContext context, WidgetRef ref, bool touchDisabled) {
    final watch = ref.watch(touchWatchProvider.notifier);
    return Center(
      child: FittedBox(
        child: SizedBox.fromSize(
          size: designSize,
          child: Listener(
            // Count downs on empty dashboard space and while the power
            // gate below is blocking controls.
            behavior: HitTestBehavior.translucent,
            onPointerDown: (e) {
              watch.canvasPointer(e);
              if (useAidlVehicle) {
                ref.read(memoryGuardProvider.notifier).touched();
              }
              if (touchDisabled) _logBlockedTouch();
            },
            onPointerMove: watch.canvasPointer,
            onPointerUp: watch.canvasPointer,
            onPointerCancel: watch.canvasPointer,
            child: IgnorePointer(
              ignoring: touchDisabled,
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (e) {
                  ref.read(vehicleProvider.notifier).markTouched();
                  _logLockTouch(ref, e);
                  _rideTouchDown(ref, e);
                },
                // A drag or hold is still a touch a second later (stock
                // counts every motion event).
                onPointerMove: (e) {
                  // A finger held across a restart moves on the old tree.
                  if (!context.mounted) return;
                  ref.read(vehicleProvider.notifier).markTouched();
                  _rideTouches[e.pointer]?.move(
                    e.localPosition,
                    AnalyticsLogger.instance.monoMicros,
                  );
                },
                onPointerUp: (e) => _rideTouchUp(e),
                onPointerCancel: (e) => _rideTouchUp(e, cancelled: true),
                child: const Material(
                  type: MaterialType.transparency,
                  child: ClipRect(child: _Root()),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Full status bar on the dashboard; while an overlay is up it slides
/// away and the slim toolbar slides in. A pull-down peek brings the full
/// bar back over the toolbar for a moment.
class _Chrome extends ConsumerStatefulWidget {
  const _Chrome();

  @override
  ConsumerState<_Chrome> createState() => _ChromeState();
}

class _ChromeState extends ConsumerState<_Chrome> {
  /// Stays mounted through the slide-out so the strip leaves the way it came.
  bool _toolbarMounted = false;

  /// How far under the strip a pull may start.
  static const pullBelowStrip = 48.0;

  @override
  Widget build(BuildContext context) {
    final overlay = ref.watch(overlayToolbarVisibleProvider);
    final collapsed = overlay;
    if (overlay) _toolbarMounted = true;
    final pull = ref.watch(
      activeSkinProvider.select((t) => t.host.quickControls),
    );
    final bottom = ref.watch(stripAtBottomProvider);
    final swipeUp =
        bottom &&
        ref.watch(
          activeSkinProvider.select(
            (t) => t.host.appsEntry.contains(AppsEntry.swipeUp),
          ),
        );
    // A theme that pulls its quick controls from the top: a pull down
    // anywhere on the strip, or on its right half.
    final pulls = !collapsed && !bottom && pull != QuickControlsPull.rightEdge;
    bool fromRight(Offset start) =>
        pull != QuickControlsPull.topRightPull || start.dx >= 640;
    // Where the pull opens something: the screens that have the quick
    // controls, with them put away. Shown on the move too, where the pull
    // still opens the strip.
    final panelHere = ref.watch(
      screenStateProvider.select(
        (s) => const {
          ScreenState.parked,
          ScreenState.ready,
          ScreenState.riding,
          ScreenState.charging,
        }.contains(s),
      ),
    );
    final handle = pulls && panelHere && !ref.watch(controlPanelOpenProvider);
    final message =
        ref.watch(messageSpotProvider) == MessageSpot.strip &&
        ref.watch(shownMessageProvider) != null;
    final light = ref.watch(uiThemeProvider.select((t) => t.isLight));
    void open() {
      uiSwipe('ctl-pull', {
        'from': pull == QuickControlsPull.topPull ? 'top' : 'top-right',
      });
      hintUsed(ref, Hint.quickControls);
      ref.read(controlPanelOpenProvider.notifier).open();
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedPositioned(
          duration: DashMotion.fast,
          curve: Curves.easeOut,
          left: 0,
          right: 0,
          top: overlay ? 0 : -OverlayToolbar.backHit,
          height: OverlayToolbar.backHit,
          onEnd: () {
            if (!ref.read(overlayToolbarVisibleProvider) && mounted) {
              setState(() => _toolbarMounted = false);
            }
          },
          child: _toolbarMounted
              ? const RepaintBoundary(child: OverlayToolbar())
              : const SizedBox.shrink(),
        ),
        AnimatedPositioned(
          // A move between the edges is a jump, never a slide across the dash.
          key: ValueKey(bottom),
          duration: DashMotion.fast,
          curve: Curves.easeOut,
          left: 0,
          right: 0,
          top: bottom
              ? 768 - StatusBar.height
              : collapsed
              ? -StatusBar.height
              : 0,
          height: StatusBar.height,
          child: RepaintBoundary(
            child: _StripGround(
              // At the bottom edge the swipe up into Apps starts on the
              // strip itself; it only listens, so the cells under it
              // still take their taps.
              child: swipeUp
                  ? const Stack(
                      children: [
                        StatusBar(arrows: false),
                        Positioned.fill(child: AppsSwipeZone()),
                      ],
                    )
                  : EdgeSwipe(
                      key: const ValueKey('ctl-pull-zone'),
                      target: 'ctl-pull',
                      down: true,
                      accepts: (start) => pulls && fromRight(start),
                      onSwipe: open,
                      child: Stack(
                        children: [
                          StatusBar(arrows: !bottom),
                          // The band is the strip and the 48 px under it;
                          // the handle only marks it.
                          Positioned(
                            top: EdgeHandle.inset,
                            left:
                                (pull == QuickControlsPull.topRightPull
                                    ? 960
                                    : 640) -
                                EdgeHandle.width / 2,
                            child: IgnorePointer(
                              child: AnimatedOpacity(
                                duration: message
                                    ? DashMotion.fast
                                    : DashMotion.normal,
                                // Out of the way of a message's capsule in
                                // the strip; the pull still works.
                                opacity: handle && !message ? 1 : 0,
                                child: EdgeHandle(
                                  key: const ValueKey('pull-handle'),
                                  light: light,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
        // The pull may also start just under the strip, on the dashboard
        // with the controls closed: a finger aimed at the strip's edge often
        // lands below it. It only listens, so what lies there keeps its taps.
        if (pulls && !overlay && !ref.watch(controlPanelOpenProvider))
          Positioned(
            left: 0,
            right: 0,
            top: StatusBar.height,
            height: pullBelowStrip,
            child: EdgeSwipe(
              key: const ValueKey('ctl-pull-below'),
              target: 'ctl-pull',
              down: true,
              accepts: fromRight,
              onSwipe: open,
            ),
          ),
      ],
    );
  }
}

/// What the status strip lies on: the palette's ink, nothing for a clear
/// strip, and over a picture the glass the readings sit on, as strong as
/// that picture needs, so the strip is no band across the photo.
class _StripGround extends ConsumerWidget {
  const _StripGround({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(stripClearProvider)) {
      return ColoredBox(color: const Color(0x00000000), child: child);
    }
    final palette = ref.watch(uiThemeProvider);
    // With the quick shade pulled down, the strip is its top: one solid
    // panel in the shade's ink, as on every theme without a picture, not
    // frosted glass over the shade (owner, 2026-12-13).
    final shadeDown = ref.watch(controlPanelOpenProvider) && !ref.watch(stripAtBottomProvider);
    if (ref.watch(stripOnGlassProvider) && !shadeDown) {
      final to = ref.watch(shownThemeProvider);
      return StripGlass(
        tint: palette.ink,
        fitTint: to.ink,
        // What the strip writes and draws in. Its words in a lamp's or a
        // warning's colour carry the ink of their own.
        text: [to.bone],
        marks: [
          to.ash,
          to.warning,
          to.critical,
          SignalColors.lowBeamFor(light: to.isLight),
          SignalColors.highBeamFor(light: to.isLight),
        ],
        band: ref.watch(stripAtBottomProvider)
            ? const Rect.fromLTWH(0, 768 - StatusBar.height, 1280, StatusBar.height)
            : const Rect.fromLTWH(0, 0, 1280, StatusBar.height),
        child: child,
      );
    }
    return ColoredBox(color: palette.ink, child: child);
  }
}

/// The dev panel drives the mock's setters; over live HHMIS data it would
/// fake a speed or clear the lock screen.
/// `OPENDASH_NO_DEV_PANEL` leaves it out of a build made to be filmed.
bool devPanelAllowed(VehicleNotifier vehicle) =>
    kDebugMode &&
    !const bool.fromEnvironment('OPENDASH_NO_DEV_PANEL') &&
    vehicle is! AidlVehicleNotifier;

class _Root extends ConsumerWidget {
  const _Root();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(safetyWatchdogProvider);
    ref.watch(btWatcherProvider);
    // Alive from the root: a pairing request and the vehicle's calls setting
    // arrive whether or not the Bluetooth screen has ever been opened.
    ref.listen(btSettingsProvider, (_, _) {});
    ref.watch(autoThemeProvider);
    ref.watch(keyboardThemeProvider);
    ref.watch(autoBrightnessProvider);
    ref.watch(greetingProvider);
    ref.listen(faultHistoryProvider, (_, _) {});
    ref.listen(emergencySosProvider, (_, _) {});
    ref.listen(parentalFenceProvider, (_, _) {});
    // Firmware control runs from start-up: the mode is logged, the stock
    // auto-download setting is switched off, the block is read.
    ref.listen(firmwareProvider, (_, _) {});
    ref.listen(usagePingProvider, (_, _) {});
    // The companion phone app asks, over adb, whether it may restart the scooter.
    ref.listen(companionQueryProvider, (_, _) {});
    // OpenDash Auto and OpenDash Play link to the dashboard while their
    // session runs: the vehicle out, the phone's guidance in.
    ref.listen(projectionLinkProvider, (_, _) {});
    ref.listen(phoneSoundProvider, (_, _) {});
    // Its own update check, and what the companion phone app sends, run from
    // start-up, not from the first screen that shows the bell.
    ref.listen(otaProvider, (_, _) {});
    // The over-the-air update link, and the look for its engine app: from
    // start-up too. Left to the first screen that reads them, a locked
    // scooter had no link until the rider unlocked it (seen on an emulator,
    // 2026-12-18), which is when it is least needed.
    ref.listen(linkStateProvider, (_, _) {});
    ref.listen(partsWatchProvider, (_, _) {});
    // What gets through on the scooter's own mobile data, measured once a
    // day when it is there alone (flow_probe.dart).
    ref.listen(flowProbeProvider, (_, _) {});
    // Whether a newer OpenDash exists, asked in a few bytes on mobile data
    // (update_hint.dart), for the card that asks for Wi-Fi.
    ref.listen(updateHintProvider, (_, _) {});
    // The list of apps: the kept copy at start, then the published one.
    ref.listen(catalogProvider, (_, _) {});
    // The gallery's index: kept at start, then the published one; new
    // themes in it are announced.
    ref.listen(galleryProvider, (_, _) {});
    // Apps the list warns about are noted (by id) from start, and Apps
    // opens on them the first time.
    ref.listen(outsideAppsProvider, (_, _) {});
    // The theme picked in the companion app at install, kept once.
    ref.listen(themeHandoffProvider, (_, _) {});
    // What the phone said it hands over just after starting OpenDash.
    ref.listen(companionSetupProvider, (_, _) {});
    ref.listen(updateOfferProvider, (_, _) {});
    // The tips count calm stops and unlocks from start.
    ref.listen(hintsProvider, (_, _) {});
    // A widget subscription keeps the alert list recomputing as the vehicle
    // changes. Without it the provider rebuilds lazily inside the next
    // build, and the cycle notifier's listener would then set state
    // mid-build, which Riverpod rejects.
    ref.listen(visibleAlertsProvider, (_, _) {});
    // gRPC used to start only when a battery widget first mounted, about
    // 13 s into a session; the CAN-only signals belong on the
    // dash from boot. Listen, not watch: it publishes every 500 ms.
    if (useAidlVehicle) ref.listen(batteryDiagnosticsProvider, (_, _) {});
    // Kept alive so a method the diagnostics server lacks is remembered.
    ref.listen(diagnosticsAbsentProvider, (_, _) {});
    // "kWh used" is integrated while riding, whether or not its page is up.
    if (useAidlVehicle) ref.listen(energyUsedProvider, (_, _) {});
    // The last SoC, range and odometer are kept whichever screen is up.
    if (useAidlVehicle) ref.listen(lastKnownProvider, (_, _) {});
    // A dialog route (the Diagnostics info cards) sits above this whole
    // stack, the lock screen and the safety overlays included.
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      if (locked) Navigator.of(context).popUntil((route) => route.isFirst);
    });
    final devPanel = devPanelAllowed(ref.read(vehicleProvider.notifier));
    if (ref.watch(crashRecoveryProvider.select((c) => c.safeMode))) {
      // Same order as the main stack below; safe mode has no alert banner.
      return Stack(
        fit: StackFit.expand,
        children: [
          const SafeModeScreen(),
          const ErrorOverlay(),
          // Installing an update from safe mode asks for these, as on the
          // Updates screen.
          const AccessPromptOverlay(),
          const PasscodeGateOverlay(),
          // Opened from the error and start-up screens, so above them; under
          // the firmware-install notice and every safety overlay.
          const QrCardDialog(),
          const FirmwareInstallOverlay(),
          const AutoParkModal(),
          const SafetyOverlay(),
          const ToastOverlay(),
          if (devPanel) const DevPanel(),
        ],
      );
    }
    final screen = ref.watch(screenStateProvider);
    // Remount once per theme switch so widgets that cache DashColors
    // tokens repaint with the new palette.
    final themeName = ref.watch(shownThemeProvider.select((t) => t.name));
    final showChrome = switch (screen) {
      ScreenState.booting || ScreenState.sleep => false,
      _ => true,
    };
    // Boot has no data, lock draws its own clock and battery, sleep is
    // black: none of them get the status bar or the toolbar.
    final showStatusBar = switch (screen) {
      ScreenState.parked ||
      ScreenState.ready ||
      ScreenState.riding ||
      ScreenState.charging => true,
      _ => false,
    };
    // The lock screen is the top of everything the rider can open or be
    // asked. Each of those closes itself at a lock (`onLock`) and refuses to
    // open there; not mounting them is what holds if one forgets. Over it go
    // only what the rider did not ask for: a call, the error screen, the
    // warnings and emergency screens of 3 to 7 below, and two that are
    // answered at the lock screen: the unchecked-scooter question (asked
    // before the first unlock) and a phone's failed pairing, which only
    // wants its OK.
    final optional = showChrome && screen != ScreenState.locked;

    return KeyedSubtree(
      key: ValueKey('theme-$themeName'),
      child: GlassScope.relay(
        child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            key: dashBoundaryKey,
            child: AnimatedSwitcher(
              duration: DashMotion.normal,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: ScaleTransition(
                  scale: Tween(begin: 0.97, end: 1.0).animate(anim),
                  child: child,
                ),
              ),
              child: switch (screen) {
                ScreenState.booting => const BootScreen(key: ValueKey('boot')),
                ScreenState.sleep => const SleepScreen(key: ValueKey('sleep')),
                ScreenState.locked => const LockedScreen(
                  key: ValueKey('locked'),
                ),
                ScreenState.charging => const ChargingScreen(
                  key: ValueKey('charging'),
                ),
                ScreenState.parked || ScreenState.ready || ScreenState.riding =>
                  const DashboardScreen(key: ValueKey('dashboard')),
              },
            ),
          ),
          if (screen == ScreenState.charging)
            const RepaintBoundary(child: ControlPanel(charging: true)),
          if (screen == ScreenState.parked ||
              screen == ScreenState.ready ||
              screen == ScreenState.riding)
            const RepaintBoundary(child: ControlPanel(charging: false)),
          // Over the quick controls: an open shade never covers a tell-tale.
          if (screen == ScreenState.parked ||
              screen == ScreenState.ready ||
              screen == ScreenState.riding)
            const HostTelltales(),
          if (optional) ...[
            // Core's pages, in the active theme's SettingsStyle.
            const SettingsLookScope(child: SettingsScreen()),
            const SettingsLookScope(child: ThemeLibraryScreen()),
            const SettingsLookScope(child: LicensesScreen()),
            const SettingsLookScope(child: TouchTestScreen()),
            const SettingsLookScope(child: OtaScreen()),
            const SettingsLookScope(child: DashAppsSheet()),
            const SettingsLookScope(child: DiagnosticsScreen()),
            const SettingsLookScope(child: BtDevicesScreen()),
            if (showStatusBar) const _Chrome(),
            const AppPlaceholderScreen(),
          ],
          // Over the theme it is about, under every call, alert and safety
          // layer below.
          if (optional) ...[
            const ThemeTrialBar(),
            const StylePreviewBar(),
            const ThemeOfferCard(),
            const GalleryOfferCard(),
            const CommunityCard(),
            const ThemeRateCard(),
            const AskQuotaRecorder(),
            const ThemeWithdrawnCard(),
            const ThemeGuideCard(),
            const WhatsNewOverlay(),
            const FlaggedAppCard(),
            const StorageWarningCard(),
            const UpdateCard(),
            const UpdateNudgeCard(),
            const NoticeCard(),
            const HintChip(),
          ],
          if (showChrome) ...[const ActiveCallBar(), const ConnectionBadge()],
          if (optional) ...[
            const VolumeOverlay(),
            const TripResetDialog(),
            const SohDialog(),
            const FirmwareChangeDialog(),
          ],
          if (showChrome) const UncheckedScooterDialog(),
          // Unlocked only: the lock screen asks for the passcode first.
          if (optional) const TermsPrompt(),
          if (optional) const BtPairingOverlay(),
          // Over the terms and every screen, under every warning below.
          const CompanionSetupCover(),
          const CompanionUpdatingCover(),
          // Stack order from here up, lowest first. test/overlay_order_test.dart
          // pins it.
          //   1. Service mode: an opaque technician screen; it covers the
          //      screens and dialogs above, never a prompt or a warning.
          //   2. Passcode gate, then the restart confirm it leads to, then a
          //      phone's pairing request: above every screen the rider can
          //      open (it shows whether or not the Bluetooth screen is up),
          //      optional like the rest, so the error screen covers it.
          //      Never drawn while riding, never mounted over the lock screen.
          //      The idle-lock countdown is the strip's or the toolbar's
          //      message (`shownMessageProvider`).
          //   3. Error screen: opaque, covers every optional modal. Then the
          //      firmware-install notice ("Scooter firmware is installing. Do
          //      not ride."): opaque, over everything below it, the error
          //      screen included, and under every safety overlay.
          //   4. Safety: the auto-park countdown and the alert banner (side
          //      stand, faults, low battery). Nothing opaque may cover these,
          //      the error screen included. The banner is the higher of the
          //      two so the auto-park scrim does not dim it; the two never
          //      overlap (banner at the top, card in the centre).
          //   5. Incoming call: a 200 px strip over the banner's slot for as
          //      long as the phone rings. It was above every alert before
          //      this order was written down and its buttons sit where the
          //      banner would be, so it keeps that place.
          //   6. Emergency screens: accident ("Are you safe?"), fall, and
          //      the tamper alarm. Opaque and full-screen, above everything
          //      a rider can open or be shown, the passcode gate, the restart
          //      confirm, the error screen and a ringing call included: each
          //      is the one thing to deal with while it is up. Mounted on the
          //      sleep screen too (raising one wakes it). One at a time:
          //      accident, then fall, then alarm (safetyScreenProvider).
          //   7. Toast as a pill where no strip carries it (the lock screen,
          //      the error screen and the other full-screen covers), so a
          //      recovery tap on the error screen (open trunk) still answers
          //      and "Alert deactivated" is seen. Elsewhere the status strip
          //      or the menu toolbar shows it (`messageSpotProvider`).
          //   8. Dev panel, mock provider only.
          if (screen != ScreenState.locked) const ServiceModeScreen(),
          if (optional) ...[
            const AccessPromptOverlay(),
            const PasscodeGateOverlay(),
            const RestartConfirmOverlay(),
          ],
          if (showChrome) const PhonePairingOverlay(),
          const ErrorOverlay(),
          // Opened from the error and start-up screens, so above them; under
          // the firmware-install notice and every safety overlay.
          const QrCardDialog(),
          const FirmwareInstallOverlay(),
          if (showChrome) ...[
            const AutoParkModal(),
            // The low-battery Got it the scooter waits on: a card, above
            // every screen a rider can open, under the banner and safety.
            const LowBatteryAckCard(),
            const AlertOverlay(),
            const IncomingCallOverlay(),
          ],
          const SafetyOverlay(),
          const ToastOverlay(),
          if (devPanel) const IslandPreview(),
          if (devPanel) const DevPanel(),
        ],
        ),
      ),
    );
  }
}
