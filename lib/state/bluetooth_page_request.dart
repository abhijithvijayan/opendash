import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import 'apps_state.dart';
import 'bt_settings.dart';
import 'media_state.dart';
import 'riding_lockout.dart';

final bluetoothPageRequestProvider = NotifierProvider<BluetoothPageRequest, CatalogApp?>(BluetoothPageRequest.new);

/// OpenAuto or OpenPlay sent the rider here to pair a phone
/// (`PageRequestReceiver`, `CompanionQuery.kt`): the app to go back to, null
/// once the page closes. Pairing through Android's own page does not work
/// well on the head unit, because the stock service answers the phone.
class BluetoothPageRequest extends Notifier<CatalogApp?> {
  /// Long enough to read "Phone paired" before the app is back in front.
  static const backAfter = Duration(seconds: 2);
  Timer? _back;

  @override
  CatalogApp? build() {
    ref.onDispose(() => _back?.cancel());
    ref.listen(btScreenOpenProvider, (_, open) {
      if (open) return;
      _back?.cancel();
      state = null;
    });
    return null;
  }

  /// The answer goes back to the app as is: anything but `opened`, `locked`
  /// and `moving` has it open Android's page instead.
  String ask(String package) {
    final answer = _open(package);
    logEvent('bt', 'page_asked', {'app': package.split('.').last, 'answer': answer});
    return answer;
  }

  String _open(String package) {
    if (ref.read(vehicleProvider).locked) return 'locked';
    if (ref.read(ridingLockoutProvider)) return 'moving';
    if (ref.read(btSettingsProvider).readOnly != null) return 'unavailable';
    ref.read(btScreenOpenProvider.notifier).open();
    if (!ref.read(btScreenOpenProvider)) return 'unavailable';
    _back?.cancel();
    state = appCatalog.where((a) => a.package == package).firstOrNull;
    ref.read(appManagerProvider.notifier).returnForPage(state);
    return 'opened';
  }

  /// A phone paired while the app waits: back to it by itself.
  void bonded() {
    if (state == null) return;
    _back?.cancel();
    _back = Timer(backAfter, () => goBack(from: 'bonded'));
  }

  void goBack({required String from}) {
    final app = state;
    if (app == null) return;
    logEvent('bt', 'page_back', {'from': from});
    ref.read(btScreenOpenProvider.notifier).close();
    ref.read(projectionResumeProvider.notifier).clear();
    unawaited(ref.read(appManagerProvider.notifier).launch(app));
  }
}
