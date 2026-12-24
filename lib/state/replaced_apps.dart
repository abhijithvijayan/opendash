import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import 'apps_sheet_state.dart';
import 'apps_state.dart';
import 'hints.dart' show dayOf;

/// The card a replaced app's tile opens ([CatalogApp.replacedBy]): [old] is
/// on the scooter, [replacement] is what took its place.
@immutable
class ReplacedCard {
  const ReplacedCard(this.old, this.replacement);
  final CatalogApp old;
  final CatalogApp replacement;

  /// What each is called on the card: the app's own name.
  String get oldName => old.appName.isEmpty ? old.name : old.appName;
  /// The replacement as its tile reads, with its own name beside it:
  /// "CarPlay (OpenPlay)". The own name alone was also the label of an
  /// untrusted copy on one scooter, so the card named the wrong tile.
  String get newName => replacement.appName.isEmpty || replacement.appName == replacement.name
      ? replacement.name
      : '${replacement.name} (${replacement.appName})';
}

final replacedCardProvider = NotifierProvider<ReplacedCardNotifier, ReplacedCard?>(ReplacedCardNotifier.new);

/// A tap on a replaced app's tile: the card first, saying what replaced it
/// and why, with Get, Open and Remove. Nothing is removed unless the rider
/// asks. "Open" is remembered per app: that app opens straight from its
/// tile for [askEvery] days, then the card comes once more. After "Get",
/// once the replacement is installed and the old app is still there, the
/// card comes back with Remove first.
class ReplacedCardNotifier extends Notifier<ReplacedCard?> {
  static const askEvery = 7;

  /// The most ids [PrefsKeys.appsReplacedOpened] keeps.
  static const cap = 16;

  /// Old apps whose replacement the rider asked to get, by id.
  final _awaiting = <String, ReplacedCard>{};

  /// "Open" chosen while the clock was not trusted: not asked again in this run.
  final _run = <String>{};
  Map<String, int> _opened = const {};

  @override
  ReplacedCard? build() {
    _opened = _read();
    ref.listen(appManagerProvider, (_, statuses) => _statuses(statuses));
    // The card is the sheet's: it goes with it, and an offer that came
    // while no sheet was up waits for the next one.
    ref.listen(appLauncherOpenProvider, (_, _) => _sheet());
    ref.listen(overlaySheetProvider, (_, _) => _sheet());
    return null;
  }

  static Map<String, int> _read() {
    try {
      final m = jsonDecode(PrefsService.getString(PrefsKeys.appsReplacedOpened, '{}'));
      if (m is Map) {
        return {
          for (final e in m.entries)
            if (e.key is String && e.value is int) e.key as String: e.value as int,
        };
      }
    } on FormatException {
      // A store that does not read has nothing remembered.
    }
    return {};
  }

  void _save() {
    final kept = (_opened.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(cap);
    _opened = {for (final e in kept) e.key: e.value};
    unawaited(PrefsService.setString(PrefsKeys.appsReplacedOpened, jsonEncode(_opened)));
  }

  static int? get _today => TrustedClock.trusted ? dayOf(TrustedClock.wall()) : null;

  /// The rider chose to open [id] anyway less than [askEvery] days ago (in
  /// this run, while the clock cannot say).
  bool openedRecently(String id) {
    if (_run.contains(id)) return true;
    final day = _opened[id];
    final today = _today;
    if (day == null || day < 0 || today == null) return false;
    return today - day < askEvery && today >= day;
  }

  void _log(String id, String action) => logEvent('apps', 'replaced_card', {'id': id, 'action': action});

  /// A tap on [old]'s tile. True when the card is up; false when the rider
  /// opened it anyway recently and the tile is to open it.
  bool ask(CatalogApp old, CatalogApp replacement) {
    if (openedRecently(old.id)) {
      _log(old.id, 'skipped');
      return false;
    }
    state = ReplacedCard(old, replacement);
    _log(old.id, 'shown');
    return true;
  }

  ReplacedCard? _take(String action) {
    final card = state;
    if (card == null) return null;
    _log(card.old.id, action);
    state = null;
    return card;
  }

  /// "Get": the replacement's install goes as from its Store row; the card
  /// returns, Remove first, once it is installed.
  ReplacedCard? get() {
    final card = _take('get');
    if (card != null) _awaiting[card.old.id] = card;
    return card;
  }

  /// "Open": this time, and straight from the tile for [askEvery] days.
  ReplacedCard? open() {
    final card = _take('open');
    if (card == null) return null;
    final today = _today;
    _run.add(card.old.id);
    _opened = {..._opened, card.old.id: today ?? -1};
    _save();
    return card;
  }

  /// "Remove": Android's uninstall, as a long press's Remove.
  ReplacedCard? remove() {
    final card = _take('remove');
    if (card != null) _awaiting.remove(card.old.id);
    return card;
  }

  /// A tap beside the card.
  void dismiss() => _take('dismiss');

  bool get _sheetOpen => ref.read(appLauncherOpenProvider) || ref.read(overlaySheetProvider) != null;

  void _sheet() {
    if (!_sheetOpen) {
      if (state != null) _take('closed');
      return;
    }
    _statuses(ref.read(appManagerProvider));
  }

  void _statuses(Map<String, AppStatus> statuses) {
    final card = state;
    // The old app went (removed from Android's settings, or by the card):
    // nothing left to ask about.
    if (card != null && !(statuses[card.old.id]?.present ?? false)) {
      _log(card.old.id, 'gone');
      state = null;
    }
    for (final MapEntry(key: id, value: c) in _awaiting.entries.toList()) {
      if (!(statuses[id]?.present ?? false)) {
        _awaiting.remove(id);
        continue;
      }
      if (!(statuses[c.replacement.id]?.present ?? false) || state != null || !_sheetOpen) continue;
      _awaiting.remove(id);
      state = c;
      _log(id, 'offer_remove');
    }
  }
}
