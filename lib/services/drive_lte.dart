import 'dart:convert';

/// What Ola's connectivity service (HSSS) holds for `Drive_Mode_LTE_Disable`
/// in its own saved settings, the value it acts on.
///
/// One low-voltage report from the scooter's DC-DC converter
/// (`DCDC_LOW_THRESH_REACHED`) turns "FALSE" into "TRUE" and saves it; while
/// it is "TRUE" the service switches the modem off (`AT+CFUN=0`) every time
/// the scooter goes into DRIVE, and on again in PARK. Nothing in stock ever
/// clears it: at boot the service reads its saved value and not the file,
/// so a rider who had one dip has no signal on every ride after
/// (`VehicleParserManager.onCommandFromVehicle`, connectivity service 4.6.4,
/// 5.0.1 and 7.1.4 alike). Found by iLagTooMuch
/// (github.com/iLagTooMuch/ola-s1-drive-lte-fix).
enum DriveLteFlag {
  /// "TRUE": latched, the modem goes off on every ride.
  latched,

  /// "FALSE": the stock default, armed: the next dip latches it.
  armed,

  /// "FEATURE_OFF": a dip never latches it.
  featureOff,

  /// Never saved (the service reads the file at its next start).
  unset,

  /// Anything else.
  other;

  static DriveLteFlag of(String? value) => switch (value) {
        'TRUE' => latched,
        'FALSE' => armed,
        'FEATURE_OFF' => featureOff,
        null || 'NOT_SET' => unset,
        _ => other,
      };
}

/// The commands, through the head unit's diagnostics service (split at
/// spaces, no shell), and what their answers say. Nothing here writes a
/// file: the latch is cleared by the service's own "config updated"
/// broadcast, which makes it read `Drive_Mode_LTE_Disable` from the file
/// again and save that over "TRUE" (`OTAConfigDataBroadcast.onReceive`).
/// The file itself is the firmware block's: its one edit sets the flag to
/// "FEATURE_OFF" there, under its lock (`firmware_block.dart`), so after
/// the broadcast a dip never latches it again. Where the block is off or
/// cannot write, the file's stock "FALSE" still clears a latch each time.
/// Which to send, and when, is `lib/state/drive_lte_state.dart`'s.
class DriveLte {
  static const prefsPath = '/data/data/com.olaelectric.connectivityservice/shared_prefs/com.olaelectric.connectivityservice.xml';

  static const clearCommand = 'am broadcast -a com.olaelectric.configUpdated -p com.olaelectric.connectivityservice';

  /// The service's saved settings, then the file it reads on the broadcast
  /// and the factory copy it falls back to (the firmware block's paths,
  /// `StockProfile.somServiceConfigPaths`). Each answers on its own.
  static List<String> readCommands(List<String> configPaths) => ['cat $prefsPath', for (final p in configPaths) 'cat $p'];

  static final _flag = RegExp(r'<string name="com\.olaelectric\.connectivityservice\.LTE_FLAG">([^<]*)</string>');

  /// Only the flag is taken from the settings file: the rest of it (a
  /// phone's Bluetooth address) is never read out or logged.
  static DriveLteFlag flagOf(String? prefs) => DriveLteFlag.of(prefs == null ? null : _flag.firstMatch(prefs)?.group(1));

  /// The service's `connectivity_service` block from the copy it reads:
  /// the data copy, else the factory one (`ConfigDataFileUtils.init`).
  static Map? connectivity(String? data, String? vendor) {
    Map? block(String? text) {
      if (text == null) return null;
      try {
        final doc = jsonDecode(text);
        final c = doc is Map ? doc['connectivity_service'] : null;
        return c is Map ? c : null;
      } catch (_) {
        return null;
      }
    }

    return block(data) ?? block(vendor);
  }

  /// Why the broadcast must not be sent, or null when it may. It re-reads
  /// more than the flag: `Activate_CFUN0_From_Cloud` true switches the modem
  /// off for ten minutes, and a band gain or a band 3 action other than
  /// "no_action" changes the modem's settings. A key that is not there is
  /// not read, and leaves the service as it was. The flag in the file must
  /// be one that unlatches ("FALSE" or "FEATURE_OFF"), or the broadcast
  /// would save it again.
  static String? unsafe(Map? config) {
    if (config == null) return 'no_config';
    final flag = config['Drive_Mode_LTE_Disable'];
    if (flag != 'FALSE' && flag != 'FEATURE_OFF') return 'file_flag';
    final cfun = config['Activate_CFUN0_From_Cloud'];
    if (cfun != null && cfun != false && cfun != 'false') return 'cfun_cloud';
    for (final (key, why) in const [('JioBands_dBGain', 'band_gain'), ('Band3_Action', 'band3')]) {
      final v = config[key];
      if (v != null && v != 'no_action') return why;
    }
    return null;
  }
}
