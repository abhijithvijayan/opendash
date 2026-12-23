import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/prefs_service.dart';
import '../theme_pack/core_data.dart';
import 'gallery_state.dart' show galleryPackSpace;

/// The server's proof of work for a vote (`server/usage`): 18 bits, a few
/// seconds on the head unit (22 took 40-90 s there).
const ratingProofBits = 18;
final _raterPattern = RegExp(r'^[0-9a-f]{64}$');

/// The ids asked about when the server does not say which may be rated
/// (one deployed before it did): every theme this build knows.
List<String> get _knownThemeIds => ['classic', ...PackCore.galleryThemeIds];

String _newId() {
  final random = Random.secure();
  return List<String>.generate(
    32,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Who this scooter votes as. Its own id is its own for good, never handed
/// over or replaced. A phone that pairs gives it the id of that scooter and
/// phone pair (the phone derives it from its own secret and [pairKey]), and
/// votes go out as the pair's from then on. An id this scooter stops voting
/// as is kept in [unmerged] until the server has moved its votes over; it
/// is never dropped before.
class RaterIds {
  /// This install's own id: made once, never replaced.
  static Future<String> own() async {
    final saved = PrefsService.getString(PrefsKeys.themeRaterId, '');
    if (_raterPattern.hasMatch(saved)) return saved;
    final id = _newId();
    await PrefsService.setString(PrefsKeys.themeRaterId, id);
    return id;
  }

  /// The pair id a phone gave; null while none has.
  static String? pair() {
    final saved = PrefsService.getString(PrefsKeys.themeRaterPairId, '');
    return _raterPattern.hasMatch(saved) ? saved : null;
  }

  /// The id votes go out as now.
  static Future<String> active() async => pair() ?? await own();

  /// Not secret: published to the companion (`accepts.json`), which derives
  /// the pair's id from it and its own secret. Made once.
  static String pairKey() {
    final saved = PrefsService.getString(PrefsKeys.themeRatingKey, '');
    if (_raterPattern.hasMatch(saved)) return saved;
    final key = _newId();
    unawaited(PrefsService.setString(PrefsKeys.themeRatingKey, key));
    return key;
  }

  /// Ids whose votes still have to move to the active one; the single
  /// "previous" slot of 0.6 betas is read in too.
  static List<String> unmerged() {
    final out = <String>[];
    try {
      final list = jsonDecode(
        PrefsService.getString(PrefsKeys.themeRaterUnmerged, '[]'),
      );
      if (list is List) {
        for (final id in list) {
          if (id is String && _raterPattern.hasMatch(id) && !out.contains(id)) {
            out.add(id);
          }
        }
      }
    } on FormatException {
      // Read as none; the legacy slot below is still kept.
    }
    final legacy = PrefsService.getString(PrefsKeys.themeRaterPreviousId, '');
    if (_raterPattern.hasMatch(legacy) && !out.contains(legacy)) out.add(legacy);
    return out;
  }

  static Future<void> _saveUnmerged(List<String> ids) async {
    await PrefsService.setString(PrefsKeys.themeRaterUnmerged, jsonEncode(ids));
    await PrefsService.remove(PrefsKeys.themeRaterPreviousId);
  }

  /// A phone paired as [voter]: votes go out as it from now on, and the id
  /// voted as before waits to be merged. What waits, for the phone to merge.
  static Future<List<String>> takePair(String voter) async {
    final before = await active();
    final waiting = unmerged();
    if (before != voter && !waiting.contains(before)) waiting.add(before);
    waiting.remove(voter);
    await _saveUnmerged(waiting);
    await PrefsService.setString(PrefsKeys.themeRaterPairId, voter);
    return waiting;
  }

  /// The server moved [ids]' votes to [voter]: they wait no more, but only
  /// if [voter] is still the one voted as.
  static Future<void> merged(String voter, Iterable<String> ids) async {
    if (await active() != voter) return;
    final gone = ids.toSet();
    await _saveUnmerged([
      for (final id in unmerged())
        if (!gone.contains(id)) id,
    ]);
  }
}

/// The id the ratings server knows [themeId] by. A gallery theme kept on
/// the scooter is a pack (`pack:<gallery space>/paper`) and is rated as
/// `paper`, the id the gallery and the server use; until 0.6.3 its card and
/// Customise looked up the pack id and offered no stars (owner, 2026-12-23).
/// A pack from anywhere else keeps its own id, which the server never lists.
String ratingIdOf(String themeId) {
  final prefix = 'pack:$galleryPackSpace/';
  return themeId.startsWith(prefix) ? themeId.substring(prefix.length) : themeId;
}

bool get themeRatingsEnabled => _ratingsEndpoint('ratings') != null;

Uri? _ratingsEndpoint(String endpoint) {
  if (!const {
    'ratings',
    'rating',
    'my-ratings',
    'rating/pair',
  }.contains(endpoint)) {
    return null;
  }
  final ping = Uri.tryParse(usagePingUrl);
  const suffix = '/v1/ping';
  if (ping == null ||
      ping.scheme != 'https' ||
      ping.host.isEmpty ||
      !ping.path.endsWith(suffix)) {
    return null;
  }
  final prefix = ping.path.substring(0, ping.path.length - suffix.length);
  return ping.replace(path: '$prefix/v1/$endpoint', query: '', fragment: '');
}

class ThemeRatingSummary {
  const ThemeRatingSummary(this.average, this.count);
  final double average;
  final int count;

  static ThemeRatingSummary? parse(Object? value) {
    if (value is! Map || value['average'] is! num || value['count'] is! int) {
      return null;
    }
    final average = (value['average'] as num).toDouble();
    final count = value['count'] as int;
    if (!average.isFinite || average < 1 || average > 5 || count < 1) {
      return null;
    }
    return ThemeRatingSummary(average, count);
  }
}

class ThemeRatingsState {
  const ThemeRatingsState({
    this.summaries = const {},
    this.rated = const {},
    this.votes = const {},
    this.loading = false,
    this.submitting = false,
    this.error,
  });

  final Map<String, ThemeRatingSummary> summaries;

  /// The ids the server takes a vote for: a theme is offered a rating only
  /// when it is one.
  final Set<String> rated;
  final Map<String, int> votes;
  final bool loading, submitting;
  final String? error;

  ThemeRatingsState copyWith({
    Map<String, ThemeRatingSummary>? summaries,
    Set<String>? rated,
    Map<String, int>? votes,
    bool? loading,
    bool? submitting,
    String? error,
    bool clearError = false,
  }) => ThemeRatingsState(
    summaries: summaries ?? this.summaries,
    rated: rated ?? this.rated,
    votes: votes ?? this.votes,
    loading: loading ?? this.loading,
    submitting: submitting ?? this.submitting,
    error: clearError ? null : error ?? this.error,
  );
}

final themeRatingsProvider =
    NotifierProvider<ThemeRatingsNotifier, ThemeRatingsState>(
      ThemeRatingsNotifier.new,
    );

class ThemeRatingsNotifier extends Notifier<ThemeRatingsState> {
  @override
  ThemeRatingsState build() {
    final enabled = themeRatingsEnabled;
    // A build without the usage address (a local one) cannot rate.
    if (!enabled) logEvent('ratings', 'off', {'why': 'no_endpoint'});
    if (enabled) unawaited(Future<void>.microtask(refresh));
    return ThemeRatingsState(votes: _savedVotes(), loading: enabled);
  }

  Future<void> refresh() async {
    final endpoint = _ratingsEndpoint('ratings');
    if (endpoint == null) return;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final url = endpoint.replace(
        queryParameters: {'themes': _knownThemeIds.join(',')},
      );
      final response = await ref
          .read(platformServiceProvider)
          .fetchText(url.toString())
          .timeout(const Duration(seconds: 12));
      if (response.status != 200 || response.body == null) {
        throw const FormatException('ratings request failed');
      }
      final body = jsonDecode(response.body!);
      if (body is! Map || body['ratings'] is! Map) {
        throw const FormatException('invalid ratings response');
      }
      final (:rated, :summaries) = readRatingsAnswer(body);
      logEvent('ratings', 'loaded', {'rated': rated.length, 'summaries': summaries.length});
      if (!ref.mounted) return;
      state = state.copyWith(
        summaries: summaries,
        rated: rated,
        loading: false,
        clearError: true,
      );
      await _refreshPrivateVotes();
    } catch (e) {
      logEvent('ratings', 'load_failed', {'why': e is FormatException ? e.message : e.runtimeType.toString()});
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        error: 'Theme ratings could not be loaded.',
      );
    }
  }

  Future<String?> rate(String themeId, int stars) async {
    final theme = ratingIdOf(themeId);
    final endpoint = _ratingsEndpoint('rating');
    if (endpoint == null || !state.rated.contains(theme)) {
      logEvent('ratings', 'vote_refused', {'theme': theme, 'why': endpoint == null ? 'no_endpoint' : 'not_rated'});
      return 'Theme ratings are unavailable.';
    }
    if (stars < 1 || stars > 5) {
      return 'Choose between one and five stars.';
    }
    if (state.submitting) {
      return 'A rating is already being sent.';
    }
    state = state.copyWith(submitting: true, clearError: true);
    String? voter;
    try {
      voter = await RaterIds.active();
      final vote = jsonEncode({'theme': theme, 'stars': stars, 'voter': voter});
      final nonce = await Isolate.run(() => proofOfWork(vote));
      final body = jsonEncode({'vote': vote, 'n': nonce});
      final status = await ref
          .read(platformServiceProvider)
          .usagePingStaged(_ratingsEndpoint('rating')!.toString(), body)
          .timeout(const Duration(seconds: 25));
      logEvent('ratings', 'vote', {'theme': theme, 'stars': stars, 'status': status});
      if (status != 204) {
        return status == 429
            ? 'Too many rating requests. Try again in a minute.'
            : 'The server did not accept this rating.';
      }
      final votes = {...state.votes, theme: stars};
      await PrefsService.setString(
        PrefsKeys.themeRatingVotes,
        jsonEncode(votes),
      );
      if (!ref.mounted) return null;
      state = state.copyWith(votes: votes);
      unawaited(refresh());
      return null;
    } catch (e) {
      logEvent('ratings', 'vote_failed', {'theme': theme, 'why': e.runtimeType.toString()});
      if (voter != null) {
        await _refreshPrivateVotes(voter: voter);
        if (ref.mounted && state.votes[theme] == stars) return null;
      }
      return 'Could not send the rating. Check your connection and try again.';
    } finally {
      if (ref.mounted) state = state.copyWith(submitting: false);
    }
  }

  Future<void> _refreshPrivateVotes({String? voter}) async {
    final endpoint = _ratingsEndpoint('my-ratings');
    if (endpoint == null) return;
    try {
      final id = voter ?? await RaterIds.active();
      await _mergeWaiting(id);
      final response = await ref
          .read(platformServiceProvider)
          .fetchText(
            endpoint.toString(),
            headers: {'Authorization': 'Bearer $id'},
          )
          .timeout(const Duration(seconds: 12));
      if (response.status != 200 || response.body == null) return;
      final body = jsonDecode(response.body!);
      if (body is! Map || body['votes'] is! Map) return;
      final votes = <String, int>{};
      for (final entry in (body['votes'] as Map).entries) {
        if (entry.key is String &&
            entry.value is int &&
            entry.value >= 1 &&
            entry.value <= 5) {
          votes[entry.key as String] = entry.value as int;
        }
      }
      if (!ref.mounted) return;
      await PrefsService.setString(
        PrefsKeys.themeRatingVotes,
        jsonEncode(votes),
      );
      if (ref.mounted) state = state.copyWith(votes: votes);
    } catch (_) {
      // Keep the local copy when the private endpoint is unavailable.
    }
  }

  /// Moves the votes of ids this scooter no longer votes as to [current],
  /// when the scooter is online. The paired phone usually has already.
  Future<void> _mergeWaiting(String current) async {
    final endpoint = _ratingsEndpoint('rating/pair');
    if (endpoint == null) return;
    for (final previous in RaterIds.unmerged()) {
      if (previous == current) continue;
      try {
        final pair = jsonEncode({'voter': current, 'previous': previous});
        final nonce = await Isolate.run(() => proofOfWork(pair));
        final status = await ref
            .read(platformServiceProvider)
            .usagePingStaged(
              endpoint.toString(),
              jsonEncode({'pair': pair, 'n': nonce}),
            )
            .timeout(const Duration(seconds: 25));
        if (status == 204) await RaterIds.merged(current, [previous]);
      } catch (_) {
        // Tried again on the next refresh; the id stays waiting.
      }
    }
  }

  Map<String, int> _savedVotes() {
    try {
      final json = jsonDecode(
        PrefsService.getString(PrefsKeys.themeRatingVotes, '{}'),
      );
      if (json is! Map) {
        return const {};
      }
      return {
        for (final entry in json.entries)
          if (entry.key is String &&
              entry.value is int &&
              entry.value >= 1 &&
              entry.value <= 5)
            entry.key as String: entry.value as int,
      };
    } catch (_) {
      return const {};
    }
  }
}

/// What `/v1/ratings` answered: the themes that may be rated (the server's
/// `themes`; from a server that does not say, those it has summaries of)
/// and each one's summary.
({Set<String> rated, Map<String, ThemeRatingSummary> summaries})
readRatingsAnswer(Map body) {
  final summaries = <String, ThemeRatingSummary>{};
  for (final entry in (body['ratings'] as Map).entries) {
    if (entry.key is! String) continue;
    final summary = ThemeRatingSummary.parse(entry.value);
    if (summary != null) summaries[entry.key as String] = summary;
  }
  final listed = body['themes'];
  final rated = listed is List
      ? {
          for (final id in listed)
            if (id is String && RegExp(r'^[a-z][a-z0-9-]{0,23}$').hasMatch(id))
              id,
        }
      : summaries.keys.toSet();
  summaries.removeWhere((id, _) => !rated.contains(id));
  return (rated: rated, summaries: summaries);
}

int proofOfWork(String vote, {int bits = ratingProofBits}) {
  var nonce =
      (Random.secure().nextInt(1 << 32) << 8) | Random.secure().nextInt(1 << 8);
  while (true) {
    final digest = sha256.convert(utf8.encode('$vote:$nonce')).bytes;
    var zeroBits = 0;
    for (final byte in digest) {
      if (byte == 0) {
        zeroBits += 8;
      } else {
        zeroBits += 8 - byte.bitLength;
        break;
      }
    }
    if (zeroBits >= bits) return nonce;
    nonce++;
  }
}

/// The score More themes orders rated themes by: the lower bound of what
/// the theme's true rating likely is, after a prior of one vote at each star
/// (Evan Miller, "Ranking items with star ratings"). A theme with few votes
/// is held back by how little is known of it, not pulled towards the other
/// themes' average: against a gallery rated 4.5 that let a single five-star
/// vote stand above three averaging 4.7 (owner, 2026-12-22). Only the
/// average and the count are published, so the spread of the votes is taken
/// at its widest for that average.
double ratingScore(ThemeRatingSummary s) {
  const prior = 5, z = 1.65;
  final n = s.count + prior;
  final mean = (s.average * s.count + 3.0 * prior) / n;
  final spread = (mean - 1) * (5 - mean);
  return mean - z * sqrt(max(0.0, spread) / (n + 1));
}

/// [ids] in the order More themes shows them: those in [fresh] (new to the
/// gallery this week) first, then by [ratingScore]; themes nobody has rated
/// after those. Within each, by [nameOf].
List<String> byPopularity(Iterable<String> ids, Map<String, ThemeRatingSummary> summaries, Set<String> fresh, String Function(String id) nameOf) {
  double score(String id) {
    final s = summaries[id];
    if (s == null || s.count <= 0) return -1;
    return ratingScore(s);
  }

  return ids.toList()..sort((a, b) {
    final byFresh = (fresh.contains(b) ? 1 : 0) - (fresh.contains(a) ? 1 : 0);
    if (byFresh != 0) return byFresh;
    final byScore = score(b).compareTo(score(a));
    if (byScore != 0) return byScore;
    return nameOf(a).toLowerCase().compareTo(nameOf(b).toLowerCase());
  });
}
