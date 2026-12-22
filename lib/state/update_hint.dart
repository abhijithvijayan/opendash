import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../models/catalog_format.dart' show UpdateSource;
import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/build_info.dart';
import '../services/platform_provider.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import 'catalog_state.dart' show updateSourcesProvider;
import 'ota_state.dart';

/// That a newer OpenDash exists, learnt on the scooter's own mobile data.
///
/// An update cannot arrive there: the first part of an answer comes and the
/// rest never does (measured on scooters: about 1.3 KB, then nothing), which
/// is why every update check on mobile data ends in "timed out". But a
/// version number fits in that first part. So off Wi-Fi, OpenDash asks the
/// project's mirror for the newest release in a few bytes
/// (`server/mirror`, `/gh/newest/`), and when it is newer than this build a
/// card asks the rider for Wi-Fi or a hotspot ([updateHintCardProvider] in
/// `update_offer.dart`). The update itself still comes the usual way.
///
/// The state is the newer version, or null. The request carries nothing of
/// the scooter: the same plain GET as an update check, to the same mirror.
class UpdateHint extends Notifier<String?> {
  /// Off Wi-Fi this long before asking.
  static const settle = Duration(seconds: 60);

  /// Not again within this long.
  static const every = Duration(hours: 6);

  /// The most an answer may be: it is some forty bytes.
  static const cap = 512;

  static String url({required bool beta, String base = kMirrorBase}) => '$base/newest/$releasesRepo${beta ? '?beta=1' : ''}';

  /// Every mirror among the update sources in use (a base ending in `/gh`,
  /// asked by name), so the catalogue can move this as it moves the checks;
  /// the build's own mirror when the list has none.
  static List<String> urls(List<UpdateSource> sources, {required bool beta}) {
    final bases = [
      for (final s in sources)
        if (s.url.endsWith('/gh') && s.certSha256 == null) s.url,
    ];
    return [for (final b in bases.isEmpty ? const [kMirrorBase] : bases) url(beta: beta, base: b)];
  }

  /// The newer version an answer names, or null: `{"version": "...",
  /// "build": N}` with a build above [own]. Anything else says nothing.
  static String? newer(String? body, int own) {
    if (body == null) return null;
    try {
      final m = jsonDecode(body);
      if (m is! Map) return null;
      final build = m['build'], version = m['version'];
      if (build is! int || version is! String) return null;
      if (!RegExp(r'^[0-9A-Za-z.+-]{1,40}$').hasMatch(version)) return null;
      return build > own ? version : null;
    } on FormatException {
      return null;
    }
  }

  Timer? _timer;
  bool _busy = false;

  @override
  String? build() {
    ref.onDispose(() => _timer?.cancel());
    ref.listen(vehicleProvider.select((v) => v.wifiConnected), (_, wifi) {
      _timer?.cancel();
      if (wifi) {
        // On Wi-Fi the real check runs and its own card offers the update.
        state = null;
      } else {
        _timer = Timer(settle, () => unawaited(askIfDue()));
      }
    }, fireImmediately: true);
    return null;
  }

  bool get _due {
    final v = ref.read(vehicleProvider);
    if (!v.hhmisBacked || v.wifiConnected || v.vehicleState == VehicleState.riding) return false;
    if (!ref.read(otaProvider).auto || !TrustedClock.trusted) return false;
    final last = PrefsService.getInt(PrefsKeys.updateHintAt, 0);
    final now = TrustedClock.now().millisecondsSinceEpoch;
    return last == 0 || now - last >= every.inMilliseconds || now < last;
  }

  Future<void> askIfDue() async {
    if (_busy || !ref.mounted || !_due) return;
    _busy = true;
    try {
      final own = BuildInfo.number ?? 0;
      String? body;
      for (final at in urls(ref.read(updateSourcesProvider).list, beta: ref.read(otaProvider).beta)) {
        body = await ref.read(platformServiceProvider).smallGet(at, cap);
        if (!ref.mounted) return;
        if (body != null) break;
      }
      final version = newer(body, own);
      logEvent('selfupdate', 'hint', {'ok': body != null, 'newer': version != null});
      // No answer: asked again at the next stop off Wi-Fi, not in six hours.
      if (body == null) return;
      PrefsService.setInt(PrefsKeys.updateHintAt, TrustedClock.now().millisecondsSinceEpoch);
      if (!ref.read(vehicleProvider).wifiConnected) state = version;
    } finally {
      _busy = false;
    }
  }
}

final updateHintProvider = NotifierProvider<UpdateHint, String?>(UpdateHint.new);
