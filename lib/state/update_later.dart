import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';

/// "Not now" on a card for something downloaded and ready keeps that card
/// away this long. Until 2026-12-22 it came back at every stop in Park,
/// which riders read as being pushed to update. The bell and Settings,
/// Updates go on saying it waits; a newer build is asked about afresh.
const updateLaterQuiet = Duration(days: 3);

/// When "Not now" was last answered, by what was offered ("opendash@59992",
/// "link@10").
final updateLaterProvider = NotifierProvider<UpdateLater, Map<String, int>>(UpdateLater.new);

class UpdateLater extends Notifier<Map<String, int>> {
  @override
  Map<String, int> build() {
    final out = <String, int>{};
    for (final s in PrefsService.getString(PrefsKeys.updateLater, '').split(',')) {
      final i = s.lastIndexOf(':');
      final at = i > 0 ? int.tryParse(s.substring(i + 1)) : null;
      if (at != null) out[s.substring(0, i)] = at;
    }
    return out;
  }

  void put(String what) {
    final now = TrustedClock.now().millisecondsSinceEpoch;
    // Only what is still quiet is kept, so the list cannot grow.
    state = {
      for (final e in state.entries)
        if (quiet(e.value, now)) e.key: e.value,
      what: now,
    };
    PrefsService.setString(PrefsKeys.updateLater, [for (final e in state.entries) '${e.key}:${e.value}'].join(','));
  }

  static bool quiet(int? at, int nowMs) => at != null && nowMs >= at && nowMs - at < updateLaterQuiet.inMilliseconds;
}

/// Whether [what] was put off within [updateLaterQuiet].
bool updatePutOff(Map<String, int> later, String what) => UpdateLater.quiet(later[what], TrustedClock.now().millisecondsSinceEpoch);
