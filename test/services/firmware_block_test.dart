import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/stock_profile.dart';
import 'package:opendash/services/firmware_block.dart';

/// Ola's updater (HOTA) downloads and installs by itself only at a charge
/// between two thresholds in som_service_config.json; at 101 no charge
/// reaches them. Read the same way on every generation (`config-name`
/// "ola-service", the `otam` block, SomConfigData/Otam in ota 4.6.5 to
/// 7.1.9); Gen 3 keeps the file under /data/vendor/ola/config.
void main() {
  const stock = '''{
  "config-name": "ola-service",
  "version": "1.0",
  "otam": {
    "ota_download_threshold_soc": 30,
    "ota_install_threshold_soc": 50,
    "ota_max_possible_soc": 100,
    "ota_charger_download_threshold_soc": 10
  },
  "ohs": {"timer": 10}
}''';

  test('the paths follow the software: Gen 3 under /data/vendor', () {
    expect(const StockProfile().somServiceConfigPaths, ['/data/ola/config/som_service_config.json', '/vendor/etc/config/som_service_config.json']);
    expect(const MoveOs5Profile().somServiceConfigPaths, const StockProfile().somServiceConfigPaths);
    expect(const Service7Profile().somServiceConfigPaths,
        ['/data/vendor/ola/config/som_service_config.json', '/vendor/etc/ola/config/som_service_config.json']);
  });

  group('reading', () {
    test('stock: open, thresholds read', () {
      final c = ServicesConfig.parse(stock)!;
      expect((c.download, c.install, c.blocked), (30, 50, false));
    });

    test('anything not ola-service with both thresholds is not touched', () {
      expect(ServicesConfig.parse(stock.replaceFirst('ola-service', 'other')), isNull);
      expect(ServicesConfig.parse(stock.replaceFirst('"ota_install_threshold_soc": 50,', '')), isNull);
      expect(ServicesConfig.parse('not json'), isNull);
      expect(ServicesConfig.parse(''), isNull);
    });
  });

  group('the blocked copy', () {
    test('only the two numbers change, everything else byte for byte', () {
      final b = ServicesConfig.blockedText(stock)!;
      expect(b, stock.replaceFirst('"ota_download_threshold_soc": 30', '"ota_download_threshold_soc": 101').replaceFirst('"ota_install_threshold_soc": 50', '"ota_install_threshold_soc": 101'));
      final c = ServicesConfig.parse(b)!;
      expect((c.download, c.install, c.blocked), (101, 101, true));
      expect((jsonDecode(b) as Map)['otam']['ota_charger_download_threshold_soc'], 10, reason: 'the charger thresholds are left');
    });

    test('a file that cannot be read is never written', () {
      expect(ServicesConfig.blockedText('{}'), isNull);
    });
  });

  group('commands', () {
    const paths = ['/data/vendor/ola/config/som_service_config.json', '/vendor/etc/ola/config/som_service_config.json'];

    test('block: a missing /data copy is made from /vendor, marked, then edited and locked', () {
      final cmds = FirmwareBlock.blockCommands(paths, dataExists: false, saved: false, blocked: ServicesConfig.blockedText(stock)!);
      expect(cmds.first, 'mkdir -p /data/vendor/ola/config');
      expect(cmds, contains('touch /data/vendor/ola/config/som_service_config.json.opendash-absent'));
      expect(cmds.where((c) => c.startsWith('cp ')), isEmpty, reason: 'nothing to keep: the marker says there was no copy');
      expect(cmds, containsAllInOrder([
        startsWith('sh -c echo\${IFS}'),
        'mv /data/vendor/ola/config/som_service_config.json.opendash-new /data/vendor/ola/config/som_service_config.json',
      ]));
      expect(FirmwareBlock.lockCommand(paths), 'toybox chattr +i /data/vendor/ola/config/som_service_config.json',
          reason: 'toybox by name: Android 10 has no chattr link');
      expect(FirmwareBlock.unlockCommand(paths), 'toybox chattr -i /data/vendor/ola/config/som_service_config.json');
      expect(cmds.where((c) => c.contains('chattr')), isEmpty, reason: 'the lock is sent apart, its failure tolerated');
    });

    test('block: an existing /data copy is kept beside it first, once', () {
      final cmds = FirmwareBlock.blockCommands(paths, dataExists: true, saved: false, blocked: '{}');
      expect(cmds, contains('cp -np /data/vendor/ola/config/som_service_config.json /data/vendor/ola/config/som_service_config.json.opendash-stock'),
          reason: '-n: a kept original is never overwritten, even if told it was not kept');
      final again = FirmwareBlock.blockCommands(paths, dataExists: true, saved: true, blocked: '{}');
      expect(again.where((c) => c.contains('opendash-stock')), isEmpty, reason: 'the original is never overwritten by a blocked copy');
    });

    test('the content goes as base64 only: no quote, no space, no shell word in it', () {
      final cmds = FirmwareBlock.blockCommands(paths, dataExists: true, saved: true, blocked: "a'b; rm -rf / \$(x)");
      final write = cmds.firstWhere((c) => c.startsWith('sh -c'));
      expect(write.contains(' ', 'sh -c '.length), isFalse);
      expect(RegExp(r"^sh -c echo\$\{IFS\}[A-Za-z0-9+/=]+\|base64\$\{IFS\}-d>/data/vendor/ola/config/som_service_config\.json\.opendash-new$").hasMatch(write), isTrue, reason: write);
    });

    test('release: unlocked, then the original back, or the copy OpenDash made removed', () {
      expect(FirmwareBlock.releaseCommands(paths, saved: true, absent: false), [
        'mv /data/vendor/ola/config/som_service_config.json.opendash-stock /data/vendor/ola/config/som_service_config.json',
      ]);
      expect(FirmwareBlock.releaseCommands(paths, saved: false, absent: true), [
        'rm /data/vendor/ola/config/som_service_config.json',
        'rm /data/vendor/ola/config/som_service_config.json.opendash-absent',
      ]);
    });

    // The Companion's review: a lock with nothing of OpenDash's beside it
    // (someone else's) once meant `rm`, which on a Gen 1 is Ola's own copy.
    test('a lock with nothing of OpenDash\'s beside it is only taken off, the file kept', () {
      expect(FirmwareBlock.releaseCommands(paths, saved: false, absent: false), isEmpty, reason: 'only the unlock, sent apart');
    });

    test('only the profiles\' own paths are ever used', () {
      expect(() => FirmwareBlock.blockCommands(const ['/data/x.json', '/vendor/x.json'], dataExists: true, saved: true, blocked: '{}'), throwsArgumentError);
      expect(() => FirmwareBlock.releaseCommands(const ['/sdcard/x', '/v'], saved: true, absent: false), throwsArgumentError);
    });
  });
}
