import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/drive_lte.dart';

String prefs(String flag) => '<?xml version=\'1.0\' encoding=\'utf-8\' standalone=\'yes\' ?>\n<map>\n'
    '    <string name="com.olaelectric.connectivityservice.BLE_ADDRESS">AA:BB:CC:DD:EE:FF</string>\n'
    '    <string name="com.olaelectric.connectivityservice.LTE_FLAG">$flag</string>\n</map>\n';

void main() {
  test('the saved flag, and nothing else, is read from the settings', () {
    expect(DriveLte.flagOf(prefs('TRUE')), DriveLteFlag.latched);
    expect(DriveLte.flagOf(prefs('FALSE')), DriveLteFlag.armed);
    expect(DriveLte.flagOf(prefs('FEATURE_OFF')), DriveLteFlag.featureOff);
    expect(DriveLte.flagOf(prefs('NOT_SET')), DriveLteFlag.unset);
    expect(DriveLte.flagOf('<map></map>'), DriveLteFlag.unset);
    expect(DriveLte.flagOf(null), DriveLteFlag.unset);
    expect(DriveLte.flagOf(prefs('maybe')), DriveLteFlag.other);
  });

  test('the block the service reads: the data copy, else the factory copy', () {
    const data = '{"connectivity_service": {"Drive_Mode_LTE_Disable": "FEATURE_OFF"}}';
    const vendor = '{"connectivity_service": {"Drive_Mode_LTE_Disable": "FALSE"}}';
    expect(DriveLte.connectivity(data, vendor)!['Drive_Mode_LTE_Disable'], 'FEATURE_OFF');
    expect(DriveLte.connectivity(null, vendor)!['Drive_Mode_LTE_Disable'], 'FALSE');
    expect(DriveLte.connectivity('not json', vendor)!['Drive_Mode_LTE_Disable'], 'FALSE');
    expect(DriveLte.connectivity('{"otam": {}}', vendor)!['Drive_Mode_LTE_Disable'], 'FALSE');
    expect(DriveLte.connectivity(null, null), isNull);
  });

  group('the broadcast is held back when re-reading the file would do more', () {
    Map c(Map<String, Object?> more) => {'Drive_Mode_LTE_Disable': 'FALSE', ...more};
    test('stock values: sent', () {
      expect(DriveLte.unsafe(c({'Activate_CFUN0_From_Cloud': false, 'JioBands_dBGain': 'no_action', 'Band3_Action': 'no_action'})), isNull);
      expect(DriveLte.unsafe(c({})), isNull, reason: 'a key not there is not read');
      expect(DriveLte.unsafe({'Drive_Mode_LTE_Disable': 'FEATURE_OFF'}), isNull);
    });
    test('a file flag that would latch it again', () {
      expect(DriveLte.unsafe({'Drive_Mode_LTE_Disable': 'TRUE'}), 'file_flag');
      expect(DriveLte.unsafe({}), 'file_flag');
      expect(DriveLte.unsafe(null), 'no_config');
    });
    test('the modem off for ten minutes, or its bands changed', () {
      expect(DriveLte.unsafe(c({'Activate_CFUN0_From_Cloud': true})), 'cfun_cloud');
      expect(DriveLte.unsafe(c({'JioBands_dBGain': '3'})), 'band_gain');
      expect(DriveLte.unsafe(c({'Band3_Action': 'disable'})), 'band3');
    });
  });

  test('the broadcast goes only to the connectivity service, and no command writes a file', () {
    expect(DriveLte.clearCommand, 'am broadcast -a com.olaelectric.configUpdated -p com.olaelectric.connectivityservice');
    for (final c in DriveLte.readCommands(const ['/data/ola/config/som_service_config.json', '/vendor/etc/config/som_service_config.json'])) {
      expect(c, startsWith('cat '));
    }
  });
}
