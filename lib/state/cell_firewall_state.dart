import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../services/diagnostics_methods.dart';
import 'diagnostics_absent.dart';

enum CellFirewallStatus {
  /// Not read yet.
  unknown,

  /// The rules are in, checked within the last minutes.
  applied,

  /// Turned off by the rider; OpenDash's rules removed.
  off,

  /// Being applied or removed.
  applying,

  /// This scooter's diagnostics service runs no commands (UNIMPLEMENTED).
  unavailable,

  /// No diagnostics service answered; tried again every minute.
  unreachable,

  /// The rules did not take; tried again every minute.
  failed,
}

@immutable
class CellFirewallView {
  const CellFirewallView({required this.on, required this.status});
  final bool on;
  final CellFirewallStatus status;
}

/// The Android side of the cellular firewall (`CellFirewall.kt`); a test
/// replaces it.
class CellFirewallBridge {
  const CellFirewallBridge();
  static const _channel = MethodChannel('in.abhijithvijayan.opendash.platform');

  Future<Map<Object?, Object?>?> status() => _channel.invokeMapMethod<Object?, Object?>('cellFirewallStatus');
  Future<Map<Object?, Object?>?> setOn(bool on) => _channel.invokeMapMethod<Object?, Object?>('cellFirewallSetEnabled', on);
  Future<Map<Object?, Object?>?> absent() => _channel.invokeMapMethod<Object?, Object?>('cellFirewallAbsent');
}

final cellFirewallBridgeProvider = Provider<CellFirewallBridge>((_) => const CellFirewallBridge());

final cellFirewallProvider = NotifierProvider<CellFirewallNotifier, CellFirewallView>(CellFirewallNotifier.new);

/// Incoming connections over mobile data blocked at the head unit, on by
/// default (the owner, 2026-12-15: adb and the diagnostics service answer
/// on the eSIM's address), changed only behind the passcode. Kotlin owns the
/// setting and the rules, so they come back at boot without Flutter; this
/// reads them and passes the rider's switch on. What one side learns about a
/// diagnostics service that runs no commands, the other is told.
class CellFirewallNotifier extends Notifier<CellFirewallView> {
  /// Set on the head unit (`main.dart`); a test sets it.
  static bool watching = false;

  Timer? _poll;

  @override
  CellFirewallView build() {
    ref.onDispose(() => _poll?.cancel());
    ref.listen(diagnosticsAbsentProvider.select((a) => a.contains(DiagMethod.execute)), (_, absent) {
      if (absent && state.status != CellFirewallStatus.unavailable) unawaited(_absent());
    });
    if (watching) Future.microtask(refresh);
    return const CellFirewallView(on: true, status: CellFirewallStatus.unknown);
  }

  /// Read every few seconds while the setting is on screen.
  void watch(bool visible) {
    _poll?.cancel();
    _poll = null;
    if (!visible || !watching) return;
    unawaited(refresh());
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => unawaited(refresh()));
  }

  Future<void> refresh() async {
    try {
      _apply(await ref.read(cellFirewallBridgeProvider).status());
    } on PlatformException catch (e) {
      logEvent('cell_firewall', 'status_error', {'error': e.code});
    } on MissingPluginException {
      // Not on a head unit: nothing to read.
    }
  }

  /// The rider's switch, after the passcode (the screen asks it).
  Future<void> setOn(bool on, {required String from}) async {
    if (ref.mounted) state = CellFirewallView(on: on, status: state.status == CellFirewallStatus.unavailable ? state.status : CellFirewallStatus.applying);
    logEvent('cell_firewall', 'switch', {'on': on, 'from': from});
    try {
      _apply(await ref.read(cellFirewallBridgeProvider).setOn(on));
    } on PlatformException catch (e) {
      logEvent('cell_firewall', 'switch_error', {'error': e.code});
      if (ref.mounted) state = CellFirewallView(on: state.on, status: CellFirewallStatus.failed);
      unawaited(refresh());
    } on MissingPluginException {
      // Not on a head unit.
    }
  }

  Future<void> _absent() async {
    try {
      _apply(await ref.read(cellFirewallBridgeProvider).absent());
    } on PlatformException catch (_) {
    } on MissingPluginException {
      // Not on a head unit.
    }
  }

  void _apply(Map<Object?, Object?>? m) {
    if (m == null || !ref.mounted) return;
    final status = switch (m['state']) {
      'applied' => CellFirewallStatus.applied,
      'off' => CellFirewallStatus.off,
      'applying' => CellFirewallStatus.applying,
      'unavailable' => CellFirewallStatus.unavailable,
      'unreachable' => CellFirewallStatus.unreachable,
      'failed' => CellFirewallStatus.failed,
      _ => CellFirewallStatus.unknown,
    };
    if (m['absent'] == true) ref.read(diagnosticsAbsentProvider.notifier).markAbsent(DiagMethod.execute);
    state = CellFirewallView(on: m['on'] != false, status: status);
  }
}
