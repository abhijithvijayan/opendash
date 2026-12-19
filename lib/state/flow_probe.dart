import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../models/catalog_format.dart' show kCatalogUrl;
import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';

/// What gets through on the scooter's own mobile data. On some SIMs a
/// connection opens and a small answer arrives while an update never does,
/// and all the update check can say is "timed out". Once a day at most, with
/// the scooter parked and on mobile data alone, OpenDash asks its own update
/// sources for the first part of a file each and logs how far each got
/// (`net flow`: where it stopped and after how many bytes) and one line for
/// the lot (`net flow_probe`).
///
/// Only the places OpenDash already asks for its updates (GitHub, the
/// project's mirror, the signed list's page), with the same plain request,
/// and at most [cap] bytes from each: about 0.6 MB a day at the very most.
/// Nothing is sent anywhere: the result is in the log a rider may share.
class FlowProbe extends Notifier<void> {
  /// On mobile data alone this long before measuring: a scooter leaving its
  /// Wi-Fi has a moment of neither.
  static const settle = Duration(seconds: 90);

  /// Not again within this long.
  static const every = Duration(hours: 24);

  /// The most taken from one source.
  static const cap = 256 * 1024;

  /// The sources, by the short names the log uses: this build's own release
  /// file from GitHub and from the mirror (large, so only its first part),
  /// and the signed list of apps (small, whole).
  static List<(String, String)> targets() {
    const tag = 'v$appVersion';
    const apk = 'opendash-$appVersion.apk';
    return [
      ('gh', 'https://github.com/$releasesRepo/releases/download/$tag/$apk'),
      ('mirror', '$kMirrorBase/asset/$releasesRepo/$tag/$apk'),
      ('pages', kCatalogUrl),
    ];
  }

  Timer? _timer;
  bool _busy = false;

  @override
  void build() {
    ref.onDispose(() => _timer?.cancel());
    ref.listen(vehicleProvider.select((v) => v.wifiConnected), (_, wifi) {
      _timer?.cancel();
      if (!wifi) _timer = Timer(settle, () => unawaited(runIfDue()));
    }, fireImmediately: true);
  }

  /// Whether a measurement is due now: a real scooter that is not being
  /// ridden, off Wi-Fi, a clock that can be trusted, and none in the last day.
  bool get due {
    final v = ref.read(vehicleProvider);
    if (!v.hhmisBacked || v.wifiConnected || v.vehicleState == VehicleState.riding) return false;
    if (!TrustedClock.trusted) return false;
    final last = PrefsService.getInt(PrefsKeys.flowProbeAt, 0);
    final now = TrustedClock.now().millisecondsSinceEpoch;
    // A clock set back leaves no wait longer than the whole of it.
    return last == 0 || now - last >= every.inMilliseconds || now < last;
  }

  Future<void> runIfDue() async {
    if (_busy || !ref.mounted || !due) return;
    _busy = true;
    try {
      final t = targets();
      final results = await ref.read(platformServiceProvider).flowProbe([for (final x in t) x.$1], [for (final x in t) x.$2], cap);
      if (!ref.mounted) return;
      // Null: not on mobile data alone after all (Wi-Fi back, the link up,
      // no SIM). Nothing was measured, so the day is not used up.
      if (results == null) return;
      PrefsService.setInt(PrefsKeys.flowProbeAt, TrustedClock.now().millisecondsSinceEpoch);
      logEvent('net', 'flow_probe', {
        'sources': results.length,
        'signal': ref.read(vehicleProvider).signalBars,
        for (final r in results) '${r['src']}': '${r['end']}:${r['bytes']}',
      });
    } finally {
      _busy = false;
    }
  }
}

final flowProbeProvider = NotifierProvider<FlowProbe, void>(FlowProbe.new);
