import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import 'bluetooth_page_request.dart';
import 'bt_settings.dart';
import 'companion_setup.dart';
import 'ota_state.dart';
import 'scooter_restart.dart';
import 'theme_handoff.dart';

/// OpenDash's answer when the companion phone app asks, before restarting the
/// scooter, whether it may: the same rule as the dashboard's own Restart
/// Scooter ([canRestartScooter]), so a phone that connects mid-ride can't
/// restart a moving scooter. [live] false: the dashboard can't see the
/// scooter, and the companion asks the rider to confirm park instead, as
/// [restartAvailable] does here.
Map<String, Object?> companionRestartCheck(VehicleData v) {
  final live = hasLiveVehicleData(v);
  final ok = live && canRestartScooter(v);
  return {
    'v': 1,
    'live': live,
    'ok': ok,
    if (live && !ok) 'why': restartBlockedReason(v),
  };
}

/// Answers the companion's questions, which reach OpenDash as an adb
/// broadcast (`CompanionQuery.kt`): may the scooter restart, look in the
/// inbox now (a send just finished), the phone is about to install over
/// OpenDash; and the start intent's handoff list. OpenAuto and OpenPlay ask
/// for the Bluetooth page, or for their phone to be connected again, the
/// same way. Read once at start-up so
/// the handler is in place; nothing is stored.
final companionQueryProvider = Provider<void>((ref) {
  const channel = MethodChannel('in.abhijithvijayan.opendash.companion_query');
  try {
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'restartCheck':
          final answer = companionRestartCheck(ref.read(vehicleProvider));
          logEvent('recovery', 'companion_restart_check', {'live': answer['live'], 'ok': answer['ok']});
          return jsonEncode(answer);
        case 'lookInbox':
          logEvent('selfupdate', 'look_asked', {});
          unawaited(ref.read(otaProvider.notifier).checkIncoming());
          // A companion send asks OpenDash to check the inbox now. The boot
          // timer only polls briefly, so later picture and pack sends must
          // explicitly start the theme inbox lookup too.
          unawaited(ref.read(themeHandoffProvider.notifier).look());
          return jsonEncode({'v': 1, 'ok': true});
        case 'updating':
          return jsonEncode({'v': 1, 'shown': ref.read(companionUpdatingProvider.notifier).show()});
        case 'bluetoothPage':
          return ref.read(bluetoothPageRequestProvider.notifier).ask(call.arguments as String? ?? '');
        case 'reconnectPhone':
          return ref.read(btSettingsProvider.notifier).reconnectForProjection(call.arguments as String? ?? '');
        case 'handoff':
          await ref.read(companionSetupProvider.notifier).take();
          return null;
      }
      throw MissingPluginException();
    });
  } catch (_) {}
  ref.onDispose(() {
    try {
      channel.setMethodCallHandler(null);
    } catch (_) {}
  });
});
