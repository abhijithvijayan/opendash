import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import 'companion_setup.dart';

/// Raised whenever [termsText] changes, so every rider accepts the new text.
/// The companion app carries the same number and text (its
/// `lib/state/terms.dart`): an acceptance it hands over counts here only for
/// this version or a later one.
const kTermsVersion = 1;

const termsTitle = 'Terms of use';

/// The terms in one plain line, above them. Not part of [termsText]: the
/// legal text, and its version, are unchanged.
const termsSummary = 'Unofficial dashboard. Use at your own risk. Keep the stock dashboard handy.';

const termsText = [
  'OpenDash and OpenDash Companion are independent, free and open-source community projects. They are not made, endorsed, sponsored or supported by Ola Electric Mobility Ltd. or any of its affiliates.',
  'They are provided as is, without warranty of any kind, express or implied, including any warranty that they are fit for a particular purpose. You use them entirely at your own risk.',
  'OpenDash replaces your scooter\'s dashboard. What it shows can be wrong, late or missing. Keep your eyes on the road, ride within the law, and never rely on it for anything your safety depends on. If anything looks wrong, stop and use the stock dashboard.',
  'Installing OpenDash needs access to the head unit that the manufacturer does not offer. That, or running a third-party dashboard, may void your warranty, and the manufacturer or its service centres may refuse support while it is installed.',
  'Use them only on a scooter you own, or with its owner\'s permission.',
  'To the fullest extent the law allows, their authors and contributors are not liable for any damage to your scooter or other property, injury, loss, fine, or any other consequence of installing or using them.',
  'They are free software under the GNU General Public License, version 3 or later, which applies in full.',
  'These terms can change with an update. You will be asked to accept them again when they do.',
];

/// Whether the terms still need an answer: false once accepted (here or in
/// the companion app), and false with no settings store, since a prompt
/// that cannot keep its answer would come back on every start (tests run
/// without one). While true, nothing of OpenDash's own is usable parked
/// (`TermsPrompt` covers it) and the dash island stays off.
final termsPendingProvider = NotifierProvider<Terms, bool>(Terms.new);

class Terms extends Notifier<bool> {
  static const lookEvery = Duration(seconds: 5);
  static const lookFor = Duration(minutes: 3);

  Timer? _timer;
  bool _busy = false;

  static bool get accepted => PrefsService.getInt(PrefsKeys.termsAccepted, 0) >= kTermsVersion;

  @override
  bool build() {
    if (!PrefsService.ready || accepted) return false;
    ref.onDispose(() => _timer?.cancel());
    // The phone writes its file just before it starts OpenDash or, on a
    // first install, just after: looked for a while, like the theme.
    _timer = Timer.periodic(lookEvery, (t) {
      if (t.tick * lookEvery.inSeconds > lookFor.inSeconds || accepted) return t.cancel();
      unawaited(look());
    });
    Future.microtask(look);
    return true;
  }

  Future<void> look() async {
    if (!ref.mounted) return;
    if (_busy) return;
    _busy = true;
    try {
      final platform = ref.read(platformServiceProvider);
      final raw = await platform.companionTermsPending();
      if (raw == null || !ref.mounted) return;
      await platform.companionTermsPendingClear();
      if (!ref.mounted) return;
      final version = companionTermsVersion(raw);
      logEvent('terms', 'handoff', {'terms': version, 'taken': version != null && version >= kTermsVersion});
      if (version != null && version >= kTermsVersion && !accepted) _record('companion');
      ref.read(companionSetupProvider.notifier).took('terms');
    } catch (_) {
      // Left for the next look, or the next start.
    } finally {
      _busy = false;
    }
  }

  void accept() => _record('dash');

  /// Nothing is unlocked by it: the stock dashboard opening takes OpenDash
  /// off the screen, and the prompt is there again when it comes back.
  void decline() {
    logEvent('terms', 'declined', {'terms': kTermsVersion});
    PrefsService.setBool(PrefsKeys.termsDeclined, true);
    ref.read(stockChosenProvider.notifier).refresh();
  }

  /// What is kept is the version, where it was accepted and, when the clock
  /// can be trusted, when; the event in the log says the same.
  void _record(String via) {
    PrefsService.setInt(PrefsKeys.termsAccepted, kTermsVersion);
    PrefsService.setString(PrefsKeys.termsAcceptedVia, via);
    if (TrustedClock.trusted) {
      PrefsService.setInt(PrefsKeys.termsAcceptedAt, TrustedClock.now().millisecondsSinceEpoch);
    }
    PrefsService.remove(PrefsKeys.termsDeclined);
    ref.read(stockChosenProvider.notifier).refresh();
    logEvent('terms', 'accepted', {'terms': kTermsVersion, 'via': via});
    _timer?.cancel();
    state = false;
  }
}

/// The terms version in the companion's `terms-pending.json`
/// (`{"v":1,"terms":<int>,"from":"companion"}`), or null for anything else.
/// The inbox is writable from an adb shell; nothing but the number is read.
int? companionTermsVersion(String raw) {
  Object? json;
  try {
    json = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (json is! Map || json['v'] != 1) return null;
  final terms = json['terms'];
  return terms is int && terms > 0 ? terms : null;
}

/// The rider declined the terms, so the stock dashboard is their choice
/// until they accept: OpenDash Helper then draws no "Dashboard" over it and
/// does not take "not the home screen" for a fault (`Rules.kt`).
final stockChosenProvider = NotifierProvider<StockChosen, bool>(StockChosen.new);

class StockChosen extends Notifier<bool> {
  @override
  bool build() => _read();

  bool _read() => PrefsService.getBool(PrefsKeys.termsDeclined, false) && !Terms.accepted;

  void refresh() => state = _read();
}
