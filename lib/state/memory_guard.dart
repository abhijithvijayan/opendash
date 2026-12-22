import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/memory_stats.dart';
import '../services/platform_provider.dart';
import 'crash_recovery.dart';
import 'prompt_surface.dart';
import 'toast_state.dart';

/// The countdown on screen before OpenDash restarts itself.
@immutable
class MemoryRestartNotice {
  const MemoryRestartNotice({required this.rssMb, required this.secondsLeft});
  final int rssMb;
  final int secondsLeft;

  String get message => 'Restarting OpenDash in $secondsLeft s to free memory ($rssMb MB in use). Touch to wait';
}

final memoryGuardProvider = NotifierProvider<MemoryGuard, MemoryRestartNotice?>(MemoryGuard.new);

/// OpenDash restarts itself when its memory has stayed too high, at a
/// moment nobody is riding or using the screen.
///
/// 2026-11-30, owner's Gen 1, 0.4.0: OpenDash's memory went from 180 MB
/// to 1 GB overnight and left the head unit ~130 MB. HHMIS died three
/// times (once at 25 km/h), the unlock stopped answering, then OpenDash
/// died and Android dropped it as the home app: the rider was stranded in
/// Android Settings. The leak is not found yet (`app.memory_map` will say
/// whose it is); until it is, a restart costs a few seconds of a locked
/// dashboard where the leak cost the scooter.
///
/// Only while the scooter is locked and proven stopped. With the scooter asleep
/// (screen dark) it restarts at once; with the screen on it waits for two
/// minutes without a touch, then counts down [countdown] seconds on
/// screen, and any touch puts it off. After the restart a toast says why.
class MemoryGuard extends Notifier<MemoryRestartNotice?> {
  static const checkEvery = Duration(seconds: 30);

  /// Our own memory past this is a restart, whatever the head unit has
  /// left. The most any earlier log showed in normal use was 359 MB.
  static const ceilingMb = 550;

  /// Or past this while the head unit has under [pressureAvailableMb] left.
  static const pressureRssMb = 400;
  static const pressureAvailableMb = 250;

  /// The memory has to stay over for this long: a burst file or a theme
  /// load can pass a ceiling for a moment.
  static const sustained = Duration(minutes: 3);

  /// With the screen on, no touch for this long before the countdown.
  static const idleFor = Duration(minutes: 2);
  static const countdown = 15;

  @visibleForTesting
  static int Function() readRss = () => ProcessInfo.currentRss;

  Timer? _check;
  Timer? _tick;
  int? _overSinceMicros;
  int _lastTouchMicros = 0;
  int _countdownFromMicros = 0;
  bool _restarting = false;

  int get _now => AnalyticsLogger.instance.monoMicros;

  @override
  MemoryRestartNotice? build() {
    _lastTouchMicros = _now;
    _check = Timer.periodic(checkEvery, (_) => check());
    // Asleep, the scooter's data comes about once a minute and is proof of
    // a stop only for a few seconds after: the check goes then too.
    ref.listen(vehicleProvider.select((v) => v.provenStopped), (_, stopped) {
      if (stopped) check();
    });
    ref.onDispose(() {
      _check?.cancel();
      _tick?.cancel();
    });
    return null;
  }

  /// Any touch on the dashboard.
  void touched() => _lastTouchMicros = _now;

  /// Memory restarts this close together are a loop, not a fix: the
  /// next start opens Safe Mode, which says why and offers Report Issue,
  /// Retry, the stock dashboard and an update.
  static const loopRestarts = 3;
  static const loopWindow = Duration(hours: 6);

  /// The last process restarted itself: say so, once, or open Safe Mode
  /// when it has happened [loopRestarts] times in [loopWindow].
  Future<void> reportLastRestart() async {
    final last = await ref.read(platformServiceProvider).memoryRestartTake();
    if (last == null) return;
    final mb = last.rssMb;
    MemoryStats.instance.lastRestartMb = mb;
    final recent = last.agoS.where((s) => s <= loopWindow.inSeconds).length;
    logEvent('app', 'memory_restart_done', {'was_mb': mb, 'recent': recent});
    if (recent >= loopRestarts) {
      logEvent('app', 'memory_restart_loop', {'restarts': recent, 'window_h': loopWindow.inHours, 'was_mb': mb});
      ref.read(crashRecoveryProvider.notifier).enterSafeMode(
            why: 'OpenDash ran out of memory and restarted itself $recent times in ${loopWindow.inHours} hours '
                '(last at $mb MB). Please report it.',
          );
      return;
    }
    ref.read(toastProvider.notifier).show('Restarted to free memory (was using $mb MB)',
        type: ToastType.info, duration: const Duration(seconds: 8));
  }

  @visibleForTesting
  void check() {
    if (_restarting) return;
    final rss = readRss() >> 20;
    final available = AnalyticsLogger.instance.context['free_ram_mb'];
    final over = rss >= ceilingMb || (rss >= pressureRssMb && available is int && available <= pressureAvailableMb);
    if (!over) {
      if (_overSinceMicros != null) logEvent('app', 'memory_high', {'on': false, 'rss_mb': rss});
      _overSinceMicros = null;
      return;
    }
    final since = _overSinceMicros ??= _now;
    if (since == _now) logEvent('app', 'memory_high', {'on': true, 'rss_mb': rss, 'available_mb': available});
    if (_now - since < sustained.inMicroseconds || _tick != null) return;
    final v = ref.read(vehicleProvider);
    if (!v.locked || !v.provenStopped) return;
    if (v.scooterAsleep) {
      unawaited(_restart(rss, available, 'asleep'));
      return;
    }
    if (!ref.read(ownScreenVisibleProvider) || _now - _lastTouchMicros < idleFor.inMicroseconds) return;
    _countdownFromMicros = _now;
    state = MemoryRestartNotice(rssMb: rss, secondsLeft: countdown);
    logEvent('app', 'memory_restart_notice', {'rss_mb': rss, 'available_mb': available, 'in_s': countdown});
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _countDown(available));
  }

  void _countDown(Object? available) {
    final notice = state;
    if (notice == null) return _stopCountdown();
    final v = ref.read(vehicleProvider);
    final why = _lastTouchMicros >= _countdownFromMicros
        ? 'touch'
        : !v.locked || !v.provenStopped
            ? 'unlocked'
            : !ref.read(ownScreenVisibleProvider) && !v.scooterAsleep
                ? 'screen'
                : null;
    if (why != null) {
      logEvent('app', 'memory_restart_put_off', {'why': why, 'rss_mb': notice.rssMb});
      _stopCountdown();
      return;
    }
    final left = notice.secondsLeft - 1;
    if (left > 0) {
      state = MemoryRestartNotice(rssMb: notice.rssMb, secondsLeft: left);
      return;
    }
    _stopCountdown();
    unawaited(_restart(notice.rssMb, available, 'countdown'));
  }

  void _stopCountdown() {
    _tick?.cancel();
    _tick = null;
    state = null;
  }

  Future<void> _restart(int rss, Object? available, String how) async {
    if (_restarting) return;
    _restarting = true;
    logEvent('app', 'memory_restart', {
      'rss_mb': rss,
      'available_mb': available,
      'how': how,
      'over_s': _overSinceMicros == null ? null : (_now - _overSinceMicros!) ~/ 1000000,
    });
    await AnalyticsLogger.instance.flush();
    final ok = await ref.read(platformServiceProvider).restartSelf(rss);
    if (!ok) _restarting = false;
  }
}
