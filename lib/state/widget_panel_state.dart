import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import 'riding_lockout.dart';
import 'screen_state.dart';

/// Which page the right-hand widget panel shows. Page 0 is the battery ring.
/// Three things put it back there: the scooter locking, so the battery is
/// what the rider sees first on the next unlock; a change of session (the
/// display going to sleep or waking); and setting off after PARK, so no
/// ride runs on the stats page with the battery only in the bottom strip
/// (2026-12-06). Nothing else does: the page stays through unlocking,
/// parking and charging, through a stop at a traffic light, and a page
/// turned on the move stays.
final widgetPageProvider = NotifierProvider<WidgetPage, int>(WidgetPage.new);

class WidgetPage extends Notifier<int> {
  static const count = 3;

  /// In PARK since the last time the scooter set off: the next ride is a
  /// new one, not the end of a stop at a light.
  bool _parked = true;

  @override
  int build() {
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      if (locked) _reset('lock');
    });
    ref.listen(sessionProvider, (_, _) => _reset('session'));
    ref.listen(vehicleProvider.select((v) => v.vehicleState == VehicleState.parked), (_, parked) {
      if (parked) _parked = true;
    });
    ref.listen(ridingLockoutProvider, (was, riding) {
      if (!riding || was == true || !_parked) return;
      _parked = false;
      _reset('ride');
    });
    return 0;
  }

  void _reset(String cause) {
    if (state == 0) return;
    logEvent('ui', 'panel_reset', {'from': state, 'cause': cause});
    state = 0;
  }

  /// Pages wrap in either direction; the pager can be positioned on any
  /// repeated page while this provider only stores the visible page number.
  void set(int page) => state = page % count;
}

/// A page of a theme's own pages (`ClusterKit.pages`) to turn to, by the
/// pages' id: a Show me in What's new. Taken once by the pages it names.
final clusterPageRequestProvider = NotifierProvider<ClusterPageRequest, (String, int)?>(ClusterPageRequest.new);

class ClusterPageRequest extends Notifier<(String, int)?> {
  @override
  (String, int)? build() => null;

  void show(String id, int page) => state = (id, page);
  void taken() => state = null;
}

/// The page each of a theme's own pages (`ClusterKit.pages`) shows, by id,
/// with the pages that show it: absent while none are on screen. Classic's widget pages are [widgetPageProvider].
final clusterPageShownProvider = NotifierProvider<ClusterPageShown, Map<String, (Object, int)>>(ClusterPageShown.new);

class ClusterPageShown extends Notifier<Map<String, (Object, int)>> {
  @override
  Map<String, (Object, int)> build() => const {};

  void show(String id, Object owner, int page) {
    if (!ref.mounted || state[id] == (owner, page)) return;
    state = {...state, id: (owner, page)};
  }

  /// Only by the pages that last said: new pages under the same id may have
  /// come in the same frame.
  void gone(String id, Object owner) {
    if (!ref.mounted || state[id]?.$1 != owner) return;
    state = {...state}..remove(id);
  }
}

/// Each rider's last choice, using stable widget ids for pages that opt in.
final clusterPagePreferencesProvider =
    NotifierProvider<ClusterPagePreferences, Map<String, String>>(
      ClusterPagePreferences.new,
    );

class ClusterPagePreferences extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() {
    try {
      final saved = jsonDecode(PrefsService.getString(PrefsKeys.clusterPages, '{}'));
      if (saved is Map<String, dynamic>) {
        return {for (final MapEntry(:key, :value) in saved.entries)
          if (value is String) key: value,
        };
      }
    } on FormatException {
      // An unreadable preference falls back to the first page.
    }
    return const {};
  }

  void select(String panel, String page) {
    if (state[panel] == page) return;
    state = {...state, panel: page};
    PrefsService.setString(PrefsKeys.clusterPages, jsonEncode(state));
  }
}
