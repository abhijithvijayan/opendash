import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import 'link_state.dart';
import 'prompt_surface.dart';
import 'riding_lockout.dart';
import 'screen_state.dart';
import 'terms.dart';
import 'theme_handoff.dart';

/// Waiting on the files the phone writes just after it starts OpenDash.
class SetupCover {
  const SetupCover({required this.waiting, this.canSkip = false});
  final Set<String> waiting;

  /// "Continue without phone" is offered.
  final bool canSkip;
}

/// On a first install the phone can only write its handoffs (the terms
/// accepted there, the update channel, the theme) once OpenDash has made its
/// inbox, so it starts OpenDash first and says on the start intent which
/// files follow (`opendash.handoff`, `CompanionQuery.kt`). Until they are
/// taken this covers the dashboard, so the rider is not shown the terms and
/// Classic for the seconds before they arrive. The inbox is looked at every
/// [lookEvery] meanwhile.
///
/// The intent only delays: it accepts nothing, and the files are judged as
/// ever. Once per run, never while riding; after [giveUpAfter], or the
/// rider's "Continue without phone" from [skipAfter], it lifts and the
/// slower looks take whatever comes later.
final companionSetupProvider = NotifierProvider<CompanionSetup, SetupCover?>(CompanionSetup.new);

class CompanionSetup extends Notifier<SetupCover?> {
  static const files = {'terms', 'channel', 'theme', 'link'};
  static const lookEvery = Duration(milliseconds: 250);
  static const skipAfter = Duration(seconds: 8);
  static const giveUpAfter = Duration(seconds: 15);

  Timer? _look;
  Timer? _skip;
  Timer? _giveUp;
  bool _raised = false;
  bool _looking = false;
  int _since = 0;

  @override
  SetupCover? build() {
    ref.onDispose(_stop);
    ref.listen(ridingLockoutProvider, (_, riding) {
      if (riding) lift('riding');
    });
    Future.microtask(take);
    return null;
  }

  void _stop() {
    _look?.cancel();
    _skip?.cancel();
    _giveUp?.cancel();
  }

  /// What the start intent said: read at start, and again when a start
  /// reaches the dashboard already running.
  Future<void> take() async {
    if (!ref.mounted) return;
    String? raw;
    try {
      raw = await ref.read(platformServiceProvider).companionHandoffTake();
    } catch (_) {
      return;
    }
    if (raw == null || !ref.mounted) return;
    _expect(raw);
  }

  void _expect(String raw) {
    final want = {
      for (final f in raw.split(','))
        if (files.contains(f.trim())) f.trim(),
    };
    final riding = ref.read(ridingLockoutProvider);
    final cover = want.isNotEmpty && !_raised && !riding;
    logEvent('setup', 'handoff_expected', {
      'files': want.toList()..sort(),
      'cover': cover,
      if (_raised) 'again': true,
      if (riding) 'riding': true,
    });
    if (!cover) return;
    _raised = true;
    _since = AnalyticsLogger.instance.monoMicros;
    state = SetupCover(waiting: want);
    _look = Timer.periodic(lookEvery, (_) => _lookNow());
    _skip = Timer(skipAfter, () {
      final s = state;
      if (s != null) state = SetupCover(waiting: s.waiting, canSkip: true);
    });
    _giveUp = Timer(giveUpAfter, () => lift('timeout'));
    unawaited(_lookNow());
  }

  Future<void> _lookNow() async {
    if (_looking || state == null) return;
    _looking = true;
    try {
      await Future.wait([
        ref.read(termsPendingProvider.notifier).look(),
        ref.read(themeHandoffProvider.notifier).look(),
        ref.read(linkStateProvider.notifier).look(),
      ]);
    } catch (_) {
    } finally {
      _looking = false;
    }
  }

  /// [file] was read from the inbox, whatever came of it.
  void took(String file) {
    final s = state;
    if (s == null || !s.waiting.contains(file)) return;
    final left = {...s.waiting}..remove(file);
    state = SetupCover(waiting: left, canSkip: s.canSkip);
    if (left.isEmpty) lift('taken');
  }

  /// "Continue without phone".
  void skip() {
    if (state?.canSkip ?? false) lift('rider');
  }

  void lift(String why) {
    final s = state;
    if (s == null) return;
    _stop();
    logEvent('setup', 'cover_lifted', {
      'why': why,
      'missing': s.waiting.toList()..sort(),
      'ms': (AnalyticsLogger.instance.monoMicros - _since) ~/ 1000,
    });
    state = null;
  }
}

/// The phone is about to stop OpenDash and install over it (`UPDATING`,
/// `CompanionQuery.kt`): said on our own screen for the seconds before the
/// stop, which otherwise only OpenDash Helper says. Not on the move or at
/// the lock screen; gone by itself after [hideAfter] if the stop never came.
final companionUpdatingProvider = NotifierProvider<CompanionUpdating, bool>(CompanionUpdating.new);

class CompanionUpdating extends Notifier<bool> {
  static const hideAfter = Duration(seconds: 60);
  Timer? _hide;

  @override
  bool build() {
    ref.onDispose(() => _hide?.cancel());
    ref.listen(ridingLockoutProvider, (_, riding) {
      if (riding) _end();
    });
    return false;
  }

  /// Whether it went up.
  bool show() {
    final screen = ref.read(screenStateProvider);
    final allowed = !ref.read(ridingLockoutProvider) &&
        ref.read(ownScreenVisibleProvider) &&
        screen != ScreenState.locked &&
        screen != ScreenState.sleep;
    logEvent('setup', 'phone_updating', {'shown': allowed});
    if (!allowed) return false;
    _hide?.cancel();
    _hide = Timer(hideAfter, _end);
    state = true;
    return true;
  }

  void _end() {
    _hide?.cancel();
    if (state) state = false;
  }
}
