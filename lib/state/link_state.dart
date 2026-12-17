import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../services/mock_platform_service.dart';
import '../services/platform_provider.dart';
import '../services/prefs_service.dart';
import '../services/recovery_service.dart';
import 'companion_setup.dart';
import 'link_offer.dart';

/// Whether the separate engine app (OpenDash Link, from Apps) is on the
/// scooter. Without it a start is asked of nobody: the toggle can be on and
/// set up with nothing carrying the link, so the card says so. Asked each time
/// the card is opened, since the rider may have just added or removed it.
final linkEngineInstalledProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.read(platformServiceProvider).linkEngineInstalled(),
);

/// Whether the engine holds Android's VPN consent, as it last told OpenDash;
/// null while it has not (it says so once the link is started).
final linkConsentProvider = FutureProvider.autoDispose<bool?>(
  (ref) => ref.read(platformServiceProvider).linkConsent(),
);

/// What the dashboard has decided about the over-the-air update link.
class LinkState {
  const LinkState({
    required this.enabled,
    required this.up,
    required this.hasConfig,
  });

  /// The rider's on/off (Settings → Updates). On by default.
  final bool enabled;

  /// The last thing asked of the engine: true after a `linkStart`, false after
  /// a `linkStop`. Not the live tunnel state — that lives in the engine's
  /// `LinkController` and is not read back here.
  final bool up;

  /// A usable config is in hand, so the link can be brought up.
  final bool hasConfig;

  LinkState copyWith({bool? enabled, bool? up, bool? hasConfig}) => LinkState(
        enabled: enabled ?? this.enabled,
        up: up ?? this.up,
        hasConfig: hasConfig ?? this.hasConfig,
      );
}

/// Owns every rule about the over-the-air update link; the separate engine app
/// only moves packets (`linkStart` / `linkStop` over the platform channel).
///
/// The link carries only OpenDash's own update and catalogue traffic to an
/// endpoint the project runs, so a scooter on its own data can still fetch an
/// update when the normal path cannot reach it. It is the rider's: on by
/// default, turned off (and on again) in Settings → Updates behind the
/// passcode, and the companion relays the rider's phone-side choice on a first
/// install. The scooter's own toggle wins once the rider has used it, so a
/// later handoff never silently turns it back on.
///
/// Fail-safe: the engine is asked to start only with a usable config and the
/// toggle on; an empty endpoint list from the control plane (the kill switch)
/// clears the cached config and takes the link down for good until a new one
/// arrives.
final linkStateProvider =
    NotifierProvider<LinkNotifier, LinkState>(LinkNotifier.new);

class LinkNotifier extends Notifier<LinkState> {
  static const lookEvery = Duration(seconds: 5);
  static const lookFor = Duration(minutes: 3);

  Timer? _timer;
  bool _busy = false;

  /// The last usable config in hand (cached across reboots), or null.
  LinkConfig? _config;

  /// Whether the rider has set the toggle on the scooter; once true, a
  /// companion handoff no longer changes [LinkState.enabled].
  bool _riderSet = false;

  @override
  LinkState build() {
    final enabled = PrefsService.getBool(PrefsKeys.linkEnabled, true);
    _riderSet = PrefsService.getBool(PrefsKeys.linkRiderSet, false);
    _config = _loadConfig();

    if (PrefsService.ready) {
      ref.onDispose(() => _timer?.cancel());
      // The phone writes its file just before or just after it starts
      // OpenDash, like the terms and the theme: looked for a while.
      _timer = Timer.periodic(lookEvery, (t) {
        if (t.tick * lookEvery.inSeconds > lookFor.inSeconds) return t.cancel();
        unawaited(look());
      });
      // Bring a cached link up on boot without waiting for a fresh handoff.
      Future.microtask(_apply);
    }

    return LinkState(
      enabled: enabled,
      up: false,
      hasConfig: _config?.usable ?? false,
    );
  }

  LinkConfig? _loadConfig() {
    final raw = PrefsService.getString(PrefsKeys.linkConfig, '');
    if (raw.isEmpty) return null;
    try {
      return LinkConfig.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  /// Read the companion's `link-pending.json` from the inbox, if any.
  Future<void> look() async {
    if (!ref.mounted || _busy) return;
    _busy = true;
    try {
      final platform = ref.read(platformServiceProvider);
      final raw = await platform.companionLinkPending();
      if (raw == null || !ref.mounted) return;
      await platform.companionLinkPendingClear();
      if (!ref.mounted) return;
      _take(raw);
      ref.read(companionSetupProvider.notifier).took('link');
    } catch (_) {
      // Left for the next look, or the next start.
    } finally {
      _busy = false;
    }
  }

  void _take(String raw) {
    final offer = companionLinkOffer(raw);
    if (offer == null) {
      logEvent('link', 'handoff', {'taken': false, 'reason': 'unreadable'});
      return;
    }
    // The handoff sets the initial on/off; the scooter's own toggle wins once
    // the rider has used it.
    if (!_riderSet && offer.enabled != state.enabled) {
      PrefsService.setBool(PrefsKeys.linkEnabled, offer.enabled);
      state = state.copyWith(enabled: offer.enabled);
    }
    final config = offer.config;
    if (offer.enabled && config != null && config.usable) {
      _storeConfig(config);
      logEvent('link', 'handoff', {
        'taken': true,
        'enabled': offer.enabled,
        'rotation': config.rotationId,
        'endpoints': config.endpoints.length,
      });
    } else if (config != null && !config.usable) {
      // The control plane's kill switch: no endpoints. Drop the cached config
      // so the link stays down across reboots until a new one arrives.
      _clearConfig();
      logEvent('link', 'handoff',
          {'taken': true, 'enabled': offer.enabled, 'reason': 'kill_switch'});
    } else {
      logEvent('link', 'handoff', {'taken': true, 'enabled': offer.enabled});
    }
    _apply();
  }

  void _storeConfig(LinkConfig config) {
    final encoded = jsonEncode(config.toJson());
    if (encoded == PrefsService.getString(PrefsKeys.linkConfig, '')) return;
    PrefsService.setString(PrefsKeys.linkConfig, encoded);
    _config = config;
    state = state.copyWith(hasConfig: config.usable);
  }

  void _clearConfig() {
    if (_config == null &&
        PrefsService.getString(PrefsKeys.linkConfig, '').isEmpty) {
      return;
    }
    PrefsService.remove(PrefsKeys.linkConfig);
    _config = null;
    state = state.copyWith(hasConfig: false);
  }

  /// The rider's Settings → Updates toggle. [on] false takes the link down.
  void setEnabled(bool on) {
    _riderSet = true;
    PrefsService.setBool(PrefsKeys.linkRiderSet, true);
    PrefsService.setBool(PrefsKeys.linkEnabled, on);
    state = state.copyWith(enabled: on);
    logEvent('link', 'toggle', {'enabled': on});
    _apply();
  }

  /// Ask the engine for the state the rules now call for, but only when it
  /// differs from what was last asked, so a repeated handoff does not churn
  /// the engine.
  void _apply() {
    final want = state.enabled && (_config?.usable ?? false);
    if (want == state.up) return;
    final platform = ref.read(platformServiceProvider);
    if (want) {
      final config = _config!;
      logEvent('link', 'start', {'rotation': config.rotationId});
      unawaited(_start(config));
    } else {
      platform.linkStop();
      logEvent('link', 'stop', {});
    }
    state = state.copyWith(up: want);
  }

  /// The engine cannot open its tunnel without Android's VPN consent. The
  /// rider gave theirs by having the link on (the Updates card says a VPN is
  /// set up), so it is switched on for the engine the way OpenDash's other
  /// accesses are, through the scooter's own service, before the start is
  /// sent. Where that cannot be done (no engine, a service that does not
  /// run commands) the engine raises Android's own dialog instead.
  Future<void> _start(LinkConfig config) async {
    final platform = ref.read(platformServiceProvider);
    var installed = false;
    try {
      installed = await platform.linkEngineInstalled();
    } catch (_) {}
    if (installed) {
      final sent = platform is MockPlatformService
          ? platform.grant('vpn')
          : recoveryService.executeAbsent
          ? false
          : await recoveryService.grantAccess('vpn');
      logEvent('link', 'consent_grant', {'sent': sent});
    } else {
      // Nobody to start: the update card and the bell ask for the engine.
      logEvent('link', 'no_engine', {});
    }
    // Turned off, or another config, while that ran.
    if (!ref.mounted || !state.up || _config?.rotationId != config.rotationId) return;
    await platform.linkStart(jsonEncode(config.toJson()));
  }

  /// OpenDash Link was just installed or updated: Android stopped the old
  /// one, so the start is sent again to the one that is there now.
  void engineChanged() {
    logEvent('link', 'engine_changed', {});
    state = state.copyWith(up: false);
    _apply();
  }

  /// The rider's "Allow" on the Updates card, for a scooter where the
  /// consent could not be switched on for them: Android's own dialog.
  Future<void> askConsent() async {
    final asked = await ref.read(platformServiceProvider).linkAskConsent();
    logEvent('link', 'consent_dialog', {'asked': asked});
  }
}
