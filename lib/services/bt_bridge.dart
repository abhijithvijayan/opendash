import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Dart end of `BluetoothBridge.kt`. Events are one-key maps: `hsss`
/// (bool), `state`, `pairing`, `bond`, `callName`. Methods: `hsss`
/// (`{method, data}` → reply bytes, the method by its stock name),
/// `hsssRegisterCallbacks`, `hsssRegisterReceivers`, `profileUpdateInt`
/// (`{cmd, value}`, the value by its `ProfileManagerCmd` name),
/// `profileUpdateString` (the same, for the custom mode's name),
/// `hpmsSubscribeFences` (HPMS's fence pushes, as `fence` events
/// `{kind, on, fresh}`),
/// `riderIdentity` (the unlocked rider: `{key, type, name}`, a digest,
/// the HPMS profile type and the profile name for the greeting; never
/// logged, the name never stored), `profileType`,
/// `removeBond` (address), `refresh`, and for Android 12 and later
/// `requestAccess` (Android's Bluetooth permission dialog → granted) and
/// `dismissAccess`. A `state` with `permission: false` is one Android
/// would not let the bridge read.
class BtBridge {
  const BtBridge();

  static const _events = EventChannel('in.abhijithvijayan.opendash.bt/events');
  static const _commands = MethodChannel('in.abhijithvijayan.opendash.bt/commands');

  /// One platform stream for every listener: a second
  /// `receiveBroadcastStream` would take the Kotlin sink from the first.
  static final _stream = _events.receiveBroadcastStream();

  Stream<dynamic> events() => _stream;

  Future<Object?> invoke(String method, [Object? args]) => _commands.invokeMethod<Object?>(method, args);
}

final btBridgeProvider = Provider<BtBridge>((_) => const BtBridge());
