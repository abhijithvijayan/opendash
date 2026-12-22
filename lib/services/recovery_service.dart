import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:grpc/grpc.dart';

import 'analytics_logger.dart';
import 'protected_packages.dart';
import 'diagnostics_methods.dart';
import 'head_unit_memory.dart';
import 'storage_wear.dart';
import 'uds_dtc.dart';
import 'wifican_codec.dart';

/// Whitelisted `am` / shell actions invoked over the localhost
/// `diagnostics_server` gRPC (`wifican.WifiCanRpc/ExecuteADBCommand`,
/// 127.0.0.1:50005). Added after verifying with the decompiled HOHS
/// watchdog that HHMIC is NOT in its PROCESS_LIST — force-stopping it does
/// not trigger HOHS's SOM reboot.
///
/// Strictly hard-coded commands; no public `exec(String)` because the
/// writes policy forbids free-form shell.
abstract class RecoveryClient {
  Future<WifiCanResponse> execute(String command, Duration timeout);
  Future<void> shutdown();
}

class _GrpcRecoveryClient extends Client implements RecoveryClient {
  _GrpcRecoveryClient(this._channel) : super(_channel);
  final ClientChannel _channel;

  static final _executeAdbCommand = ClientMethod<List<int>, WifiCanResponse>(
    '/wifican.WifiCanRpc/ExecuteADBCommand',
    (cmd) => cmd,
    (bytes) => decodeResponse(bytes),
  );

  @override
  Future<WifiCanResponse> execute(String command, Duration timeout) {
    final call = $createUnaryCall(
      _executeAdbCommand,
      encodeCommand(command),
      options: CallOptions(timeout: timeout),
    );
    return call;
  }

  @override
  Future<void> shutdown() => _channel.shutdown();
}

class RecoveryService {
  RecoveryService({
    this.host = '127.0.0.1',
    this.port = 50005,
    this.timeout = const Duration(seconds: 5),
    RecoveryClient Function(String host, int port)? clientFactory,
  }) : _clientFactory = clientFactory ??
            ((h, p) => _GrpcRecoveryClient(ClientChannel(
                  h,
                  port: p,
                  options: const ChannelOptions(
                    credentials: ChannelCredentials.insecure(),
                    idleTimeout: Duration(seconds: 1),
                  ),
                )));

  final String host;
  final int port;
  final Duration timeout;
  final RecoveryClient Function(String host, int port) _clientFactory;

  /// Times this process has started the stock dashboard. Its `onStop`
  /// unregisters HSSS's Bluetooth receivers, so the Bluetooth settings
  /// notifier registers them again after a launch.
  static int stockLaunches = 0;

  static const _forceStopStock = 'am force-stop com.olaelectric.hmiclient';
  static const _startStock = 'am start -n com.olaelectric.hmiclient/.MainActivity';

  static const _package = 'in.abhijithvijayan.opendash';

  /// The commands that switch on OpenDash's own Android accesses, by
  /// `Access` name (and `vpn`, for the link engine). Like everything this
  /// service sends, a fixed list: each one changes a setting for OpenDash's
  /// own packages only (OpenDash, its helper, its link engine). The one
  /// switch of another app's this service changes is [setOverlayShown].
  static final accessGrants = {
    'overlay': 'appops set $_package SYSTEM_ALERT_WINDOW allow',
    'install': 'appops set $_package REQUEST_INSTALL_PACKAGES allow',
    'music': 'cmd notification allow_listener $_package/$_package.ProjectionMediaListener',
    'front': 'appops set $_package GET_USAGE_STATS allow',
    // "Modify system settings", for the hotspot switch (Hotspot.kt).
    'hotspot': 'appops set $_package WRITE_SETTINGS allow',
    'home': 'cmd package set-home-activity $_package/.MainActivity',
    // OpenDash's own accessibility service and OpenDash Helper's: see
    // [a11yOn].
    'back': a11yOn('$_package/$_package.IslandBackService', 'IslandBackService'),
    'helper': a11yOn('$_package.helper/$_package.helper.HelperService', 'HelperService'),
    // Android's VPN consent for OpenDash Link, the engine of the
    // over-the-air update link: what its consent dialog would switch on,
    // for the rider who has the link on (lib/state/link_state.dart).
    'vpn': 'appops set $_package.link ACTIVATE_VPN allow',
  };

  /// Puts an accessibility service on Android's list, beside what is there
  /// (another app's service may be on it), never replacing it. One already
  /// on the list is taken off first and put back a second later: Android
  /// keeps a service that crashed on the list and shows it "Not working"
  /// until it is switched off and on, as Settings does (a Gen 3 after a
  /// memory crash, 2026-12-14: adding it again changed nothing).
  ///
  /// The diagnostics service splits a command at spaces and runs it without
  /// a shell, so the script reaches `sh -c` whole with \${IFS} for spaces.
  static String a11yOn(String component, String name) {
    const key = 'secure enabled_accessibility_services';
    // No keyword (if, then, {), no space before an assignment and no
    // quoted empty argument: with \${IFS} glued on, the first two are not
    // recognised and the last is dropped. Entries hold no spaces.
    final script = [
      'c=$component',
      's=\$(settings get $key)',
      '[ x\$s = xnull ]&&s=',
      "t=\$(echo \$s|tr : '\\n'|grep -v $name|tr '\\n' :)",
      't=\${t%:}',
      'w=',
      'echo \$s|grep -q $name&&w=1',
      '[ x\$w = x1 ]&&[ x\$t = x ]&&settings delete $key',
      '[ x\$w = x1 ]&&[ x\$t != x ]&&settings put $key \$t',
      '[ x\$w = x1 ]&&sleep 1',
      'n=\$c',
      '[ x\$t != x ]&&n=\$t:\$c',
      'settings put $key \$n',
      'settings put secure accessibility_enabled 1',
    ].join(';');
    return 'sh -c ${script.replaceAll(' ', r'${IFS}')}';
  }

  /// Force-stops an app the rider asked to close (Close, Close all, the
  /// low-memory warning's Close): Android's polite close leaves an app with
  /// a service running, and the memory with it. Only a plain package name,
  /// never one of [alwaysProtected]; which apps may be closed at all is
  /// decided by the caller. The name is not logged (what a rider installed
  /// is theirs).
  Future<bool> forceStopApp(String pkg) async {
    if (!isPackageName(pkg) || alwaysProtected(pkg) || executeAbsent) return false;
    return _run(['am force-stop $pkg'], name: 'force_stop_app');
  }

  /// Read-only: the packages whose "Display over other apps" is switched
  /// on, one a line. Null when the service did not answer.
  static const overlayAllowedCommand = 'appops query-op SYSTEM_ALERT_WINDOW allow';

  Future<List<String>?> readOverlayAllowed() async {
    if (executeAbsent) return null;
    RecoveryClient? client;
    try {
      client = _clientFactory(host, port);
      final r = await _execute(client, overlayAllowedCommand, timeout);
      if (!r.ok) return null;
      return [
        for (final l in r.message.split('\n'))
          if (isPackageName(l.trim())) l.trim(),
      ];
    } catch (e) {
      logEvent('recovery', 'action', {'name': 'overlay_read', 'success': false, 'error': e.runtimeType.toString()});
      return null;
    } finally {
      await client?.shutdown();
    }
  }

  /// Hides (`ignore`) or gives back (`allow`) the windows an app floats
  /// over other apps, for the ride (`ride_overlays.dart`, which decides
  /// whose). Android's window manager follows the switch at once: the
  /// windows are hidden, the app is not stopped and is told nothing. Only
  /// a plain package name, never one of [alwaysProtected]; the name is not
  /// logged.
  Future<bool> setOverlayShown(String pkg, {required bool shown}) async {
    if (!isPackageName(pkg) || alwaysProtected(pkg) || executeAbsent) return false;
    return _run(['appops set $pkg SYSTEM_ALERT_WINDOW ${shown ? 'allow' : 'ignore'}'], name: shown ? 'overlay_restore' : 'overlay_hide');
  }

  /// Switches on one of OpenDash's Android accesses, so the rider need not
  /// find Android's page for it. True when the service ran the command;
  /// whether the access is on is read back from Android, not taken from
  /// this. Confirmed on the scooter for all five.
  Future<bool> grantAccess(String access) {
    final command = accessGrants[access];
    if (command == null) return Future.value(false);
    return _run([command], name: 'grant_$access');
  }

  /// Kills stock HHMIC. No-op if it was not running.
  Future<bool> forceStopStockDashboard() => _run(
        const [_forceStopStock],
        name: 'force_stop_stock_dashboard',
      );

  /// Brings up the stock dashboard's main activity. User returns to
  /// OpenDash by using stock Settings → Restart (or waiting for the daily
  /// silent reboot in HVSM).
  Future<bool> launchStockDashboard() {
    stockLaunches++;
    return _run(const [_startStock], name: 'launch_stock_dashboard');
  }

  /// A stock dashboard that came up white or frozen (seen after a
  /// Doze → wake cycle): kill it and start it again. It ends up in front.
  Future<bool> restartStockDashboard() {
    stockLaunches++;
    return _run(const [_forceStopStock, _startStock], name: 'restart_stock_dashboard');
  }

  /// Wakes a display stuck off or on the screensaver and keeps the
  /// screensaver from coming back.
  Future<bool> wakeAndDisableScreensaver() => _run(
        const ['input keyevent KEYCODE_WAKEUP', 'settings put secure screensaver_enabled 0'],
        name: 'wake_and_disable_screensaver',
      );

  /// Reboots the head unit only (HVSM's `rebootSOM` path), for the
  /// Recovery panel; Restart scooter uses the HHMIS command. The
  /// intent is logged and flushed first: the reboot can cut the log write.
  Future<bool> rebootHeadUnit({required String from}) async {
    logEvent('recovery', 'reboot_scooter', {'via': 'shell', 'from': from});
    await AnalyticsLogger.instance.flush();
    return _run(const ['reboot'], name: 'reboot_scooter');
  }

  /// Read-only: `tech_pack_config.json` or `som_application_config.json`
  /// when this app may not read it itself. Only the paths the stock
  /// dashboards read; null when the
  /// diagnostics service did not answer.
  static const techPackPaths = {
    '/data/ola/config/tech_pack_config.json',
    '/vendor/etc/config/tech_pack_config.json',
    '/data/ola/config/som_application_config.json',
    '/vendor/etc/config/som_application_config.json',
    '/data/vendor/ola/config/som_application_config.json',
    '/vendor/etc/ola/config/som_application_config.json',
  };

  Future<String?> readTechPackConfig(String path) async {
    if (!techPackPaths.contains(path) || executeAbsent) return null;
    RecoveryClient? client;
    try {
      client = _clientFactory(host, port);
      final r = await _execute(client, 'cat $path', const Duration(seconds: 10));
      return r.ok && r.message.trim().startsWith('{') ? r.message : null;
    } catch (e) {
      logEvent('tech_pack', 'diagnostics_error', {'error': e.runtimeType.toString()});
      return null;
    } finally {
      await client?.shutdown();
    }
  }

  /// Read-only: the system log's lines that name OpenDash (and so its
  /// helper), for the kills of the last processes (`exit_seen.dart`). A
  /// filtered dump of what is in the buffer, nothing cleared.
  static const killLogCommand = r'logcat -d -b main,system,events -v epoch -e in\.abhijithvijayan\.opendash';

  Future<String?> readKillLog() async {
    if (executeAbsent) return null;
    RecoveryClient? client;
    try {
      client = _clientFactory(host, port);
      final r = await _execute(client, killLogCommand, const Duration(seconds: 15));
      return r.ok ? r.message : null;
    } catch (e) {
      logEvent('app', 'killed_read', {'ok': false, 'error': e.runtimeType.toString()});
      return null;
    } finally {
      await client?.shutdown();
    }
  }

  /// Read-only: every process's memory, for Diagnostics → Memory. It
  /// walks every process, so a few seconds; only on the rider's tap.
  static const meminfoCommand = 'dumpsys meminfo';

  /// The head unit's memory by process, or null when the diagnostics
  /// service did not answer (Gen 2 has no shell command on it).
  Future<HeadUnitMemory?> readHeadUnitMemory() async {
    final start = AnalyticsLogger.instance.monoMicros;
    RecoveryClient? client;
    try {
      client = _clientFactory(host, port);
      final result = await _execute(client, meminfoCommand, const Duration(seconds: 20));
      if (!result.ok) throw StateError('refused');
      final m = HeadUnitMemory.parse(result.message);
      final ours = m.processes.where((p) => p.name == _package).firstOrNull;
      logEvent('diag', 'head_unit_memory', {
        'ok': m.processes.isNotEmpty,
        'processes': m.processes.length,
        'total_mb': m.totalKb == null ? null : m.totalKb! ~/ 1024,
        'free_mb': m.freeKb == null ? null : m.freeKb! ~/ 1024,
        'lost_mb': m.lostKb == null ? null : m.lostKb! ~/ 1024,
        'opendash_mb': ours?.mb,
        'top': [for (final p in m.processes.take(8)) '${HeadUnitMemory.loggable(p.name)}:${p.mb}'],
        'took_ms': (AnalyticsLogger.instance.monoMicros - start) ~/ 1000,
      });
      return m.processes.isEmpty ? null : m;
    } catch (e) {
      debugPrint('[recovery] head_unit_memory failed: $e');
      logEvent('diag', 'head_unit_memory', {'ok': false, 'error': e.toString()});
      return null;
    } finally {
      await client?.shutdown();
    }
  }

  /// Read-only: every process's written bytes, twice [window] apart, as
  /// hourly rates for Diagnostics → Storage; null when the service did
  /// not answer. Only on the rider's tap.
  Future<List<ProcessWrites>?> readHeadUnitWrites({Duration window = const Duration(seconds: 30)}) async {
    RecoveryClient? client;
    try {
      client = _clientFactory(host, port);
      Future<Map<int, (String, int)>> once() async {
        final r = await _execute(client!, HeadUnitWrites.command, const Duration(seconds: 20));
        if (!r.ok) throw StateError('refused');
        return HeadUnitWrites.parse(r.message);
      }

      final a = await once();
      final start = AnalyticsLogger.instance.monoMicros;
      await Future<void>.delayed(window);
      final b = await once();
      final seconds = (AnalyticsLogger.instance.monoMicros - start) / 1e6;
      final rates = HeadUnitWrites.rates(a, b, seconds);
      logEvent('diag', 'head_unit_writes', {
        'ok': b.isNotEmpty,
        'processes': b.length,
        'window_s': seconds.round(),
        'total_mb_h': rates.fold<int>(0, (s, p) => s + p.bytesPerHour) ~/ 1000000,
        'top': [for (final p in rates.take(8)) '${HeadUnitWrites.loggable(p.name)}:${p.mbPerHour}'],
      });
      return b.isEmpty ? null : rates;
    } catch (e) {
      debugPrint('[recovery] head_unit_writes failed: $e');
      logEvent('diag', 'head_unit_writes', {'ok': false, 'error': e.toString()});
      return null;
    } finally {
      await client?.shutdown();
    }
  }

  /// The one CAN-transmitting command this service sends: a UDS
  /// ReadDTCInformation (19 02 09) to [ecu] over ISO-TP. `isotprecv` receives
  /// and auto-sends flow control; `cansend` transmits the single read frame.
  /// Fixed per ECU (only the read request is ever sent — never arbitrary
  /// frames). ${IFS} stands in for spaces so the daemon keeps it as one arg.
  static String dtcReadCommand(DtcEcu ecu) {
    final (tx, rx) = ecuCanIds(ecu);
    final t = tx.toRadixString(16).toUpperCase().padLeft(3, '0');
    final r = rx.toRadixString(16).toUpperCase().padLeft(3, '0');
    return 'sh -c timeout\${IFS}3\${IFS}isotprecv\${IFS}-s\${IFS}0x$t\${IFS}-d\${IFS}0x$r'
        '\${IFS}vcan0\${IFS}&\${IFS}sleep\${IFS}0.4;\${IFS}cansend\${IFS}vcan0\${IFS}$t#0319020900000000;\${IFS}wait';
  }

  /// What a read that decoded to nothing said instead: `silent` (the tools
  /// ran and no module answered) or `said` with the shell's own words, cut
  /// short (a tool or a bus that is not there). Never a frame.
  static Map<String, Object?> silentRead(bool ok, String message) {
    final text = message.trim().replaceAll(RegExp(r'\s+'), ' ');
    return {
      'ok': ok,
      'reply': text.isEmpty ? 'silent' : 'said',
      if (text.isNotEmpty) 'said': text.length > 80 ? text.substring(0, 80) : text,
    };
  }

  /// Reads the stored/active trouble codes from [ecu] and resolves them to
  /// named faults via [catalog]. Read-only diagnostic: the only thing sent is
  /// the ReadDTCInformation request. Retries once if the first attempt gets no
  /// bytes (the isotprecv/cansend timing can miss a frame). A still-empty reply
  /// means the ECU did not answer — e.g. the MCU asleep while parked.
  Future<EcuFaultResult> readFaults(DtcEcu ecu, DtcCatalog catalog) async {
    final start = AnalyticsLogger.instance.monoMicros;
    RecoveryClient? client;
    try {
      client = _clientFactory(host, port);
      var reply = await _execute(client, dtcReadCommand(ecu), timeout);
      var payload = parseIsotpHex(reply.message);
      if (payload.isEmpty) {
        reply = await _execute(client, dtcReadCommand(ecu), timeout);
        payload = parseIsotpHex(reply.message);
      }
      final result = ecuFaultResult(ecu, payload, catalog);
      logEvent('recovery', 'read_faults', {
        'ecu': ecu.name,
        'responded': result.responded,
        'count': result.dtcs.length,
        'active': result.dtcs.where((d) => d.active).length,
        'took_ms': (AnalyticsLogger.instance.monoMicros - start) ~/ 1000,
        // Why nothing came, where nothing did: a Gen 3 answered none of 21
        // reads, powered on, and the log could not say whether the bus
        // name, the tools or the module's address was at fault (issue #17).
        if (!result.responded) ...silentRead(reply.ok, reply.message),
      });
      return result;
    } catch (e) {
      debugPrint('[recovery] read_faults ${ecu.name} failed: $e');
      logEvent('recovery', 'read_faults', {'ecu': ecu.name, 'responded': false, 'error': e.toString()});
      return const EcuFaultResult(false, []);
    } finally {
      await client?.shutdown();
    }
  }

  /// Sends [commands] in order over one channel and stops at the first that
  /// fails; one `recovery.action` for the whole action.
  /// `ExecuteADBCommand` lacking on this scooter's server ([DiagMethod]):
  /// set from what is remembered for its software, and on the first
  /// UNIMPLEMENTED. While absent nothing is sent.
  bool executeAbsent = false;
  final Set<String> unnotifiedAbsent = {};
  void Function(String method)? onAbsent;

  Future<WifiCanResponse> _execute(RecoveryClient client, String command, Duration timeout) async {
    if (executeAbsent) throw const DiagMethodAbsent(DiagMethod.execute);
    try {
      return await client.execute(command, timeout);
    } catch (e) {
      if (isUnimplemented(e)) {
        executeAbsent = true;
        logEvent('recovery', 'method_absent', {'method': DiagMethod.execute});
        final cb = onAbsent;
        if (cb != null) {
          cb(DiagMethod.execute);
        } else {
          unnotifiedAbsent.add(DiagMethod.execute);
        }
        throw const DiagMethodAbsent(DiagMethod.execute);
      }
      rethrow;
    }
  }

  /// The firmware block's commands (`FirmwareBlock`, built only from the
  /// profiles' own paths), each with its answer: null for one that failed
  /// or was not reached. [stopOnFail] for a change, where a step that
  /// failed must not be followed; reads each stand alone.
  Future<List<String?>?> runFirmwareBlock(List<String> commands, {required String name, bool stopOnFail = true}) async {
    if (executeAbsent) return null;
    final start = AnalyticsLogger.instance.monoMicros;
    RecoveryClient? client;
    final out = <String?>[];
    try {
      client = _clientFactory(host, port);
      var failed = false;
      String? why;
      for (final c in commands) {
        if (failed && stopOnFail) {
          out.add(null);
          continue;
        }
        final r = await _execute(client, c, timeout);
        out.add(r.ok ? r.message : null);
        if (!r.ok) {
          failed = true;
          why ??= r.message;
        }
      }
      logEvent('recovery', 'action', {
        'name': name,
        'success': !failed,
        'took_ms': (AnalyticsLogger.instance.monoMicros - start) ~/ 1000,
        if (failed) 'failed_step': out.indexOf(null),
        // A read's missing files are its answer, not a fault to explain.
        if (failed && stopOnFail) 'status_msg': why!.length > 200 ? why.substring(0, 200) : why,
      });
      return out;
    } catch (e) {
      logEvent('recovery', 'action', {'name': name, 'success': false, 'error': e.runtimeType.toString()});
      return null;
    } finally {
      await client?.shutdown();
    }
  }

  Future<bool> _run(List<String> commands, {required String name}) async {
    final start = AnalyticsLogger.instance.monoMicros;
    RecoveryClient? client;
    var step = 0;
    try {
      client = _clientFactory(host, port);
      var ok = true;
      var message = '';
      for (; step < commands.length && ok; step++) {
        final result = await _execute(client, commands[step], timeout);
        ok = result.ok;
        message = result.message;
      }
      logEvent('recovery', 'action', {
        'name': name,
        'success': ok,
        'took_ms': (AnalyticsLogger.instance.monoMicros - start) ~/ 1000,
        if (!ok) 'status_msg': message,
        if (!ok && commands.length > 1) 'failed_step': step - 1,
      });
      return ok;
    } catch (e) {
      debugPrint('[recovery] $name failed: $e');
      logEvent('recovery', 'action', {
        'name': name,
        'success': false,
        'took_ms': (AnalyticsLogger.instance.monoMicros - start) ~/ 1000,
        'error': e.toString(),
        if (commands.length > 1) 'failed_step': step,
      });
      return false;
    } finally {
      await client?.shutdown();
    }
  }
}

/// Default singleton the dashboard reaches for. Tests override via
/// construction + inject their own `clientFactory`.
RecoveryService recoveryService = RecoveryService();
