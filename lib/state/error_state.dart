import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'active_theme.dart';

import 'crash_recovery.dart';
import 'riding_lockout.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';

/// The unhandled error currently on screen, if any. Set by the global
/// handlers installed in main() and by the dev panel.
final appErrorProvider = NotifierProvider<AppErrorNotifier, String?>(AppErrorNotifier.new);

class AppErrorNotifier extends Notifier<String?> {
  /// Installed by main(): rebuilds the whole widget tree with a fresh
  /// container. Tests leave it null.
  static void Function()? onRestart;

  @override
  String? build() => null;

  void report(Object error, [StackTrace? stack]) {
    debugPrint('[OpenDash] unhandled: $error\n${stack ?? ''}');
    // One crash per card: an error that repeats while the card is already
    // up (a throw on every keystroke, one overflow reported five times in a
    // frame) would otherwise reach Safe Mode with no restart in between.
    if (state == null) ref.read(crashRecoveryProvider.notifier).recordCrash();
    state = summarize(error);
    logEvent('error', 'shown', {'error': state, 'crashes': ref.read(crashRecoveryProvider).consecutiveCrashes});
  }

  /// Runs [body] and routes anything it throws through [report], the same
  /// path the global handlers use.
  void capture(void Function() body) {
    try {
      body();
    } catch (e, st) {
      report(e, st);
    }
  }

  void retry() {
    state = null;
    onRestart?.call();
  }

  void dismiss() => state = null;

  /// The error card's two ways out that change what is on the screen. The
  /// card is a chip while riding, but a tap that lands as the scooter moves
  /// off must not swap the dashboard for another one.
  void safeMode() {
    if (_refusedMoving(ref, 'error_safe_mode', 'Stop to use Safe Mode')) return;
    dismiss();
    ref.read(crashRecoveryProvider.notifier).enterSafeMode();
  }

  Future<void> launchStock() async {
    if (_refusedMoving(ref, 'error_stock', 'Stop to open the stock dashboard')) return;
    await ref.read(crashRecoveryProvider.notifier).launchStockApp();
  }

  /// First line of the exception text, without the "Exception:" prefix.
  static String summarize(Object error) {
    final text = error.toString().split('\n').first.trim();
    return text.replaceFirst(RegExp(r'^(Exception|Bad state|Invalid argument\(s\)):\s*'), '');
  }
}

/// Wires Flutter's and the platform's error hooks to [appErrorProvider].
void installErrorHandlers(ProviderContainer container) {
  final previous = FlutterError.onError;
  // Framework errors surface mid-build or mid-paint, when providers may not
  // be modified, so the report waits for the frame to finish.
  FlutterError.onError = (details) {
    previous?.call(details);
    logEvent('error', 'flutter', {
      'error': details.exceptionAsString(),
      'stack': stackHead(details.stack),
      'context': details.context?.toDescription(),
      'library': details.library,
    });
    if (claimThemeFailure(container, details.exception, details.stack)) return;
    Future.microtask(() => container.read(appErrorProvider.notifier).report(details.exception, details.stack));
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    logEvent('error', 'platform', {'error': error.toString(), 'stack': stackHead(stack)});
    // A theme's timer or future, as much the theme's as a throw in its build.
    if (claimThemeFailure(container, error, stack)) return true;
    Future.microtask(() => container.read(appErrorProvider.notifier).report(error, stack));
    return true;
  };
}

/// The first ten frames, which is where the blame usually sits.
String? stackHead(StackTrace? stack, {int lines = 10}) {
  if (stack == null) return null;
  return stack.toString().split('\n').where((l) => l.trim().isNotEmpty).take(lines).join('\n');
}

/// The error card is the way out when the vehicle link itself is what
/// broke: it and its actions are refused on a speed above zero, not on data
/// that cannot prove a standstill (as the restart is). Refusing those too
/// left a parked rider with a dead link a chip that would not open.
bool _refusedMoving(Ref ref, String flow, String movingMessage) {
  final v = ref.read(vehicleProvider);
  if (v.speed == 0 && v.speedUntrustedReason != null) return false;
  return refuseUnlessStopped(ref, v, flow, movingMessage);
}

final errorMinimizedProvider = NotifierProvider<ErrorMinimized, bool>(ErrorMinimized.new);

/// While riding (or with no trustworthy speed), the full-screen error card collapses to a status-bar chip
/// so the rider keeps the speedometer; a tap on the chip brings it back once stopped.
class ErrorMinimized extends Notifier<bool> {
  @override
  bool build() {
    onRidingLockout(ref, () {
      if (ref.read(appErrorProvider) != null) state = true;
    });
    ref.listen(appErrorProvider, (_, error) {
      if (error == null) {
        state = false;
      } else if (ref.read(ridingLockoutProvider)) {
        state = true;
      }
    });
    return false;
  }

  void expand() {
    if (_refusedMoving(ref, 'error_expand', 'Stop to see the error')) return;
    state = false;
  }
}
