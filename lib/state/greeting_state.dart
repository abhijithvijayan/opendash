import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import 'profile_state.dart';
import '../services/trusted_clock.dart';

/// "Good morning, Owner" by the hour: morning 5-11, afternoon 12-16,
/// evening otherwise. An empty name drops the comma.
String greetingFor(DateTime now, String name) {
  final h = now.hour;
  final part = h >= 5 && h < 12
      ? 'Good morning'
      : h >= 12 && h < 17
          ? 'Good afternoon'
          : 'Good evening';
  final n = name.trim();
  return n.isEmpty ? part : '$part, $n';
}

final greetingProvider = NotifierProvider<GreetingNotifier, String?>(GreetingNotifier.new);

/// Welcome line at an unlock, when it is news: the scooter had been locked
/// for [lockedLongEnough], or it is this rider's first unlock of the day
/// (by [TrustedClock], never while it is untrusted). Until 2026-12-06 it
/// came once per process per rider, so it rarely showed. On the head unit
/// `RiderNotifier` says who unlocked once HPMS answers ([greet]); elsewhere
/// there is one rider. When each rider was last greeted is kept in one
/// pref of at most [ridersKept] entries.
class GreetingNotifier extends Notifier<String?> {
  static const showFor = Duration(seconds: 3);
  static const nameMax = 24;
  static const lockedLongEnough = Duration(minutes: 30);
  static const ridersKept = 8;
  Timer? _timer;
  int? _lockedAtMicros;

  /// How long the scooter had been locked at the last unlock; null when the
  /// lock began before this process did.
  Duration? _lockedFor;

  @override
  String? build() {
    ref.onDispose(() => _timer?.cancel());
    ref.listen(vehicleProvider.select((v) => v.locked), (prev, locked) {
      final now = AnalyticsLogger.instance.monoMicros;
      if (locked && prev == false) {
        _lockedAtMicros = now;
      } else if (!locked && prev == true) {
        final at = _lockedAtMicros;
        _lockedFor = at == null ? null : Duration(microseconds: now - at);
        _lockedAtMicros = null;
        if (!useAidlVehicle) greet(rider: null);
      }
    });
    return null;
  }

  /// [rider] just unlocked (null: not known): greeted by [name], or by the
  /// profile's name when none is given, when the unlock is news.
  /// Greeted this run, and when by a trusted clock (null: untrusted): the
  /// pref can be missing or unreadable, and must not make every unlock new.
  final _greetedThisRun = <String, int?>{};

  void greet({required String? rider, String? name}) {
    final lockedFor = _lockedFor;
    _lockedFor = null;
    final trusted = TrustedClock.trusted;
    final wall = TrustedClock.wall();
    final kept = _read();
    final key = _keyFor(rider);
    final last = kept[key];
    final String why;
    if (lockedFor != null && lockedFor >= lockedLongEnough) {
      why = 'locked_long';
    } else if (trusted && [last, _greetedThisRun[key]].whereType<int>().every((t) => !_sameDay(DateTime.fromMillisecondsSinceEpoch(t), wall))) {
      why = 'first_today';
    } else if (!trusted && !_greetedThisRun.containsKey(key)) {
      // No day to judge by yet: the first unlock of this run, as before.
      why = 'first_run';
    } else {
      return;
    }
    _greetedThisRun[key] = trusted ? wall.millisecondsSinceEpoch : null;
    if (trusted) _write(kept..remove(key)..[key] = wall.millisecondsSinceEpoch);
    logEvent('greeting', 'shown', {'why': why, if (lockedFor != null) 'locked_min': lockedFor.inMinutes});
    show(name: name);
  }

  void show({DateTime? now, String? name}) {
    final n = (name ?? ref.read(profileProvider).name).trim();
    final shown = n.runes.length > nameMax ? String.fromCharCodes(n.runes.take(nameMax)).trimRight() : n;
    // No "Good evening" off a clock that cannot be right.
    state = now == null && !TrustedClock.trusted
        ? (shown.isEmpty ? 'Hello' : 'Hello, $shown')
        : greetingFor(now ?? TrustedClock.wall(), shown);
    _timer?.cancel();
    _timer = Timer(showFor, () {
      _timer = null;
      state = null;
    });
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  /// A short, stable stand-in for the rider (FNV-1a): the pref holds no id.
  static String _keyFor(String? rider) {
    if (rider == null) return '-';
    var h = 0x811c9dc5;
    for (final u in rider.codeUnits) {
      h = ((h ^ u) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16);
  }

  /// Oldest first, as written.
  static Map<String, int> _read() {
    final kept = <String, int>{};
    for (final e in PrefsService.getString(PrefsKeys.greetedAt, '').split(',')) {
      final i = e.indexOf(':');
      final ms = i < 0 ? null : int.tryParse(e.substring(i + 1));
      if (ms != null) kept[e.substring(0, i)] = ms;
    }
    return kept;
  }

  static void _write(Map<String, int> kept) {
    final entries = kept.entries.toList();
    final from = entries.length > ridersKept ? entries.length - ridersKept : 0;
    PrefsService.setString(PrefsKeys.greetedAt, [for (final e in entries.skip(from)) '${e.key}:${e.value}'].join(','));
  }
}
