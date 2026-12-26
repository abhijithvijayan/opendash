import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import 'bt_settings.dart';
import 'projection_link.dart';
import 'projection_nav.dart';

/// True while a projection session runs whose music the rider keeps on the
/// phone (OpenAuto's "Sound on the scooter" off). The app then takes no music,
/// but the phone is also connected to the scooter as a Bluetooth speaker, and
/// played it there all the same (rider report, 2026-12-26). So that link is
/// taken down for the session, and put back after it.
final phoneSoundProvider = NotifierProvider<PhoneSound, bool>(PhoneSound.new);

class PhoneSound extends Notifier<bool> {
  /// A phone may bring its music link up some seconds into the session, and
  /// not every firmware tells of it.
  static const looks = [Duration.zero, Duration(seconds: 5), Duration(seconds: 15), Duration(seconds: 30)];

  /// A session that comes straight back (a Wi-Fi dip, a setting saved) does
  /// not get its music back in between.
  static const restoreAfter = Duration(seconds: 10);

  /// A phone that keeps bringing the link back is left alone after this many.
  static const maxDrops = 5;

  final _timers = <Timer>[];
  Timer? _restore;
  bool _busy = false;
  bool _again = false;
  int _drops = 0;
  String? _said;

  @override
  bool build() {
    final bt = ref.read(btSettingsProvider.notifier);
    bt.musicLinkUps.addListener(_look);
    ref.onDispose(() {
      bt.musicLinkUps.removeListener(_look);
      _cancelLooks();
      _restore?.cancel();
    });
    ref.listen(
      projectionLinkProvider.select((apps) => apps.values.any((a) => a.session == ProjectionSession.projecting && a.soundOnPhone)),
      (_, on) => on ? _begin() : _end(),
    );
    return false;
  }

  void _begin() {
    state = true;
    // Still held from the session before: the count goes on.
    if (_restore == null) _drops = 0;
    _restore?.cancel();
    _restore = null;
    _said = null;
    _cancelLooks();
    for (final after in looks) {
      _timers.add(Timer(after, _look));
    }
  }

  void _end() {
    if (!state) return;
    state = false;
    _cancelLooks();
    _restore = Timer(restoreAfter, () async {
      _restore = null;
      final outcome = await ref.read(btSettingsProvider.notifier).restoreMusicLink();
      logEvent('bt', 'music_link', {'want': 'up', 'outcome': outcome});
      // A session began while it was coming back.
      if (ref.mounted && state) _look();
    });
  }

  void _cancelLooks() {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
  }

  Future<void> _look() async {
    if (!state || _drops >= maxDrops) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    final outcome = await ref.read(btSettingsProvider.notifier).dropMusicLink();
    _busy = false;
    if (outcome == 'dropped' || outcome == 'kept') _drops++;
    if (outcome != _said || outcome == 'dropped') logEvent('bt', 'music_link', {'want': 'down', 'outcome': outcome, 'drops': _drops});
    _said = outcome;
    if (!ref.mounted || !_again) return;
    _again = false;
    unawaited(_look());
  }
}
