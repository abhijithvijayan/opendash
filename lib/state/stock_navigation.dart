import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';
import 'apps_state.dart';
import 'riding_lockout.dart';
import 'theme_state.dart';

/// A screen of the scooter's navigation app OpenDash can open it on, with
/// the name the stock dashboard's `DestinationFragment` gives it (a name,
/// never a number: the number is read off the installed dashboard in
/// Kotlin, `StockNavContract.kt`). Only the screens this scooter's
/// software has are offered ([NavSupport.screens]).
enum NavScreen {
  search('Search', 'SEARCH'),
  saved('Saved', 'SAVED'),
  recents('Recents', 'RECENTS'),
  received('Received', 'RECEIVED'),
  chargers('Charging stations', 'HYPERCHARGER'),
  freeRide('Free ride', 'FREE_ROAM');

  const NavScreen(this.label, this.stockName);
  final String label;
  final String stockName;
}

/// What Kotlin found: whether the navigation app is installed, Android's
/// own name for it, and whether its screens can be opened through its
/// service (the stock dashboard's interface could be read). [why] is the
/// reason they cannot.
class NavSupport {
  const NavSupport({
    required this.installed,
    this.label = '',
    this.package = '',
    this.launchable = false,
    this.ok = false,
    this.why,
    this.screens = const [],
    this.buttons = const [],
  });

  const NavSupport.absent(String this.why)
      : installed = false,
        label = '',
        package = '',
        launchable = false,
        ok = false,
        screens = const [],
        buttons = const [];

  final bool installed;
  final String label;
  final String package;
  final bool launchable;
  final bool ok;
  final String? why;
  final List<NavScreen> screens;

  /// The app's buttons OpenDash hears: `exit`, and `home` where the
  /// software has it.
  final List<String> buttons;

  /// Android's name for the app; "Navigation" when it gave none.
  String get name => label.trim().isEmpty ? 'Navigation' : label.trim();

  /// It has a tile: it can be opened one way or the other.
  bool get openable => installed && package.isNotEmpty && (ok || launchable);

  /// The picker is offered: its screens can be asked for.
  bool get picks => installed && ok && screens.isNotEmpty;

  static NavSupport fromMap(Map<Object?, Object?> m) {
    final names = (m['screens'] as List?)?.whereType<String>().toSet() ?? const {};
    return NavSupport(
      installed: m['installed'] == true,
      label: m['label'] as String? ?? '',
      package: m['package'] as String? ?? '',
      launchable: m['launchable'] == true,
      ok: m['ok'] == true,
      why: m['why'] as String?,
      screens: [for (final s in NavScreen.values) if (names.contains(s.stockName)) s],
      buttons: (m['buttons'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }
}

/// Android's side (`StockNavigation.kt`): a relay with no rules of its own.
abstract class StockNavigationBridge {
  set onEvent(void Function(String what)? handler);
  Future<NavSupport> probe();

  /// True once the service is bound and the buttons are registered.
  Future<bool> bind();
  Future<bool> setTheme({required bool dark});

  /// True once the app says the screen opened, false when it says it did
  /// not or the call could not be made.
  Future<bool> open(String stockName);
  Future<void> unbind();
}

class ChannelStockNavigationBridge implements StockNavigationBridge {
  static const _channel = MethodChannel('in.abhijithvijayan.opendash.stock_navigation');

  @override
  set onEvent(void Function(String what)? handler) {
    try {
      _channel.setMethodCallHandler(handler == null
          ? null
          : (call) async {
              if (call.method == 'event') handler(((call.arguments as Map?)?['what'] as String?) ?? '');
            });
    } catch (_) {}
  }

  @override
  Future<NavSupport> probe() async {
    try {
      final m = await _channel.invokeMethod<Map<Object?, Object?>>('probe');
      return m == null ? const NavSupport.absent('no_answer') : NavSupport.fromMap(m);
    } on MissingPluginException {
      return const NavSupport.absent('no_channel');
    } catch (e) {
      return NavSupport.absent('error_${e.runtimeType}');
    }
  }

  Future<bool> _bool(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> bind() => _bool('bind');

  @override
  Future<bool> setTheme({required bool dark}) => _bool('setTheme', dark);

  @override
  Future<bool> open(String stockName) => _bool('open', stockName);

  @override
  Future<void> unbind() async {
    try {
      await _channel.invokeMethod<void>('unbind');
    } catch (_) {}
  }
}

final stockNavigationBridgeProvider = Provider<StockNavigationBridge>((ref) => ChannelStockNavigationBridge());

final stockNavigationProvider = NotifierProvider<StockNavigation, NavSupport?>(StockNavigation.new);

/// Id of the navigation app's tile and of its entry while it is in front.
const stockNavigationId = 'stock-navigation';

/// The scooter's own navigation app, opened the way the stock dashboard
/// opens it: its service bound first (without that the app never fetches
/// its maps token, and its search hangs), its look set to the dashboard's
/// light or dark, then the screen the rider picked. The service stays bound
/// while the rider uses it and is let go when the app's Exit or Home is
/// pressed, the binding dies or the scooter locks. Where the stock
/// dashboard's interface cannot be read, the app is launched as any app.
///
/// State: what the last probe found; null until then.
class StockNavigation extends Notifier<NavSupport?> {
  /// How long a bind, and an open, may take before it counts as failed.
  static const bindWithin = Duration(seconds: 6);
  static const openWithin = Duration(seconds: 8);

  /// After a cold bind the first open can fail (the app is still starting);
  /// it is asked again once, after this.
  @visibleForTesting
  static Duration retryAfter = const Duration(milliseconds: 1200);

  /// A Home the app sends right after its Exit is the same press.
  static const homeAfterExit = Duration(seconds: 2);

  StockNavigationBridge get _bridge => ref.read(stockNavigationBridgeProvider);

  bool _bound = false;
  bool get bound => _bound;
  Stopwatch? _sinceExit;
  Future<NavSupport>? _probing;
  final _absentLogged = <String>{};

  @override
  NavSupport? build() {
    final bridge = ref.read(stockNavigationBridgeProvider);
    bridge.onEvent = _onEvent;
    ref.onDispose(() => bridge.onEvent = null);
    ref.listen(appLauncherOpenProvider, (_, open) {
      if (open) unawaited(probe());
    });
    ref.listen(activePaletteProvider.select((p) => !p.isLight), (_, dark) {
      if (_bound) unawaited(_bridge.setTheme(dark: dark));
    });
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      if (locked && _bound) _stop('locked');
    });
    try {
      final changes = ref.read(platformServiceProvider).packageChanges.listen((_) => unawaited(probe()));
      ref.onDispose(changes.cancel);
    } catch (_) {}
    Future.microtask(probe);
    return null;
  }

  /// Asks Kotlin again: at start, when Apps opens and when an app changes.
  Future<NavSupport> probe() => _probing ??= () async {
        try {
          final s = await _bridge.probe();
          if (!ref.mounted) return s;
          state = s;
          if (s.installed && !s.ok) _absent(s.why ?? 'unknown');
          return s;
        } finally {
          _probing = null;
        }
      }();

  void _absent(String why) {
    if (_absentLogged.add(why)) logEvent('navigation', 'absent', {'why': why});
  }

  bool get _dark => !ref.read(activePaletteProvider).isLight;

  /// The tile's tap, once the rider picked [screen] (null: no picker, the
  /// app as it opens). Not opened anew on the move.
  Future<void> open(NavScreen? screen) async {
    final s = state ?? await probe();
    if (!ref.mounted || !s.openable) return;
    if (ref.read(ridingLockoutProvider) &&
        refuseUnlessStopped(ref, ref.read(vehicleProvider), 'navigation_open', 'Stop to open ${s.name}')) {
      return;
    }
    final entry = CatalogApp(
      id: stockNavigationId,
      name: s.name,
      package: s.package,
      description: '',
      releaseUrl: '',
      license: '',
      systemApp: true,
      usableWhileRiding: true,
    );
    await ref.read(appManagerProvider.notifier).openWithWayBack(
          entry,
          () => s.picks && screen != null && s.screens.contains(screen) ? _openScreen(s, screen) : _launch(s),
        );
  }

  Future<bool> _launch(NavSupport s) {
    if (!s.launchable) return Future.value(false);
    return tracedPlatformCall('launchApp', () => ref.read(platformServiceProvider).launchApp(s.package), args: stockNavigationId);
  }

  Future<bool> _openScreen(NavSupport s, NavScreen screen) async {
    final cold = !_bound;
    if (cold) {
      final took = Stopwatch()..start();
      final ok = await _bridge.bind().timeout(bindWithin, onTimeout: () => false);
      if (!ref.mounted) return false;
      logEvent('navigation', 'bind', {'ok': ok, 'ms': took.elapsedMilliseconds});
      if (!ok) {
        await _bridge.unbind();
        _absent('bind_failed');
        return _launch(s);
      }
      _bound = true;
    }
    await _bridge.setTheme(dark: _dark);
    var ok = await _openOnce(screen);
    var retried = false;
    if (!ok && cold && _bound && ref.mounted) {
      retried = true;
      await Future<void>.delayed(retryAfter);
      if (_bound && ref.mounted) ok = await _openOnce(screen);
    }
    if (!ref.mounted) return ok;
    logEvent('navigation', 'open', {'screen': screen.name, 'ok': ok, 'cold': cold, 'retried': retried});
    // The service stays bound: launched as an app, its search still works.
    return ok || await _launch(s);
  }

  Future<bool> _openOnce(NavScreen screen) =>
      _bridge.open(screen.stockName).timeout(openWithin, onTimeout: () => false);

  void _onEvent(String what) {
    if (!ref.mounted) return;
    switch (what) {
      case 'exit':
        _sinceExit = Stopwatch()..start();
        logEvent('navigation', 'exit', {'button': 'exit'});
        _toDash();
        _stop('exit');
      case 'home':
        final same = _sinceExit != null && _sinceExit!.elapsed < homeAfterExit;
        logEvent('navigation', 'exit', {'button': 'home', 'after_exit': same});
        if (!same) _toDash();
        _stop('home');
      case 'buttons_refused':
        logEvent('navigation', 'buttons_refused');
      default:
        // The binding died or was dropped: Kotlin has let it go.
        if (_bound) logEvent('navigation', 'unbound', {'why': what.isEmpty ? 'unknown' : what});
        _bound = false;
    }
  }

  void _toDash() {
    tracedPlatformCall('bringToFront', ref.read(platformServiceProvider).bringToFront).catchError((Object _) => false);
  }

  /// Lets the service go. A second call does nothing.
  void stop() => _stop('asked');

  void _stop(String why) {
    if (!_bound) return;
    _bound = false;
    logEvent('navigation', 'unbound', {'why': why});
    unawaited(_bridge.unbind());
  }
}
