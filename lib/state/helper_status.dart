import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where OpenDash Helper stands, as Kotlin reports it (`HelperBridge.kt`,
/// through the island's channel): the separate app that keeps Dashboard and
/// Back over every app and offers recovery when OpenDash is gone.
class HelperStatus {
  const HelperStatus({this.connected = false, this.a11y = false, this.running = false, this.installed = -1, this.bundled = -1});

  /// Linked to OpenDash.
  final bool connected;

  /// Its accessibility service is on: only then does it draw.
  final bool a11y;

  /// Android itself lists its accessibility service as running, whatever
  /// the link says. A Gen 3 had it on and working while OpenDash's link to
  /// it never came up, and was told it went off (2026-12-15).
  final bool running;

  /// Version codes; -1 for none.
  final int installed;
  final int bundled;

  /// This build carries a helper to install.
  bool get carried => bundled > 0;

  /// Missing, or older than the one this build carries.
  bool get needsInstall => carried && installed < bundled;

  /// Installed, current and drawing. A build that carries none has nothing
  /// to ask for, and counts as ready.
  bool get ready => !carried || (!needsInstall && ((connected && a11y) || running));
}

final helperStatusProvider = NotifierProvider<HelperStatusNotifier, HelperStatus>(HelperStatusNotifier.new);

class HelperStatusNotifier extends Notifier<HelperStatus> {
  /// Asks Kotlin to read again and report (`HelperBridge.ensure`): after a
  /// switch-on, Android's word that it runs is wanted now, not at the next
  /// retry of the link. Set by the island, which carries the channel.
  static void Function()? ask;

  @override
  HelperStatus build() => const HelperStatus();

  void report(Map<Object?, Object?> args) {
    int code(Object? v) => v is int ? v : -1;
    state = HelperStatus(
      connected: args['connected'] == true,
      a11y: args['a11y'] == true,
      running: args['running'] == true,
      installed: code(args['installed']),
      bundled: code(args['bundled']),
    );
  }
}
