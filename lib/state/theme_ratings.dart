import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../services/platform_provider.dart';
import '../services/prefs_service.dart';

const ratedThemeIds = {
  'classic',
  'apex',
  'pulse',
  'ember',
  'cockpit',
  'blades',
  'ribbon',
  'terrain',
};

const _proofBits = 22;
final _raterPattern = RegExp(r'^[0-9a-f]{64}$');

bool get themeRatingsEnabled => _ratingsEndpoint('ratings') != null;

Uri? _ratingsEndpoint(String endpoint) {
  if (!const {
    'ratings',
    'rating',
    'my-ratings',
    'rating/pair',
  }.contains(endpoint))
    return null;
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
    this.votes = const {},
    this.loading = false,
    this.submitting = false,
    this.error,
  });

  final Map<String, ThemeRatingSummary> summaries;
  final Map<String, int> votes;
  final bool loading, submitting;
  final String? error;

  ThemeRatingsState copyWith({
    Map<String, ThemeRatingSummary>? summaries,
    Map<String, int>? votes,
    bool? loading,
    bool? submitting,
    String? error,
    bool clearError = false,
  }) => ThemeRatingsState(
    summaries: summaries ?? this.summaries,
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
    if (enabled) unawaited(Future<void>.microtask(refresh));
    return ThemeRatingsState(votes: _savedVotes(), loading: enabled);
  }

  Future<void> refresh() async {
    final endpoint = _ratingsEndpoint('ratings');
    if (endpoint == null) return;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final url = endpoint.replace(
        queryParameters: {'themes': ratedThemeIds.join(',')},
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
      final summaries = <String, ThemeRatingSummary>{};
      for (final entry in (body['ratings'] as Map).entries) {
        if (entry.key is! String || !ratedThemeIds.contains(entry.key)) {
          continue;
        }
        final summary = ThemeRatingSummary.parse(entry.value);
        if (summary != null) summaries[entry.key as String] = summary;
      }
      if (!ref.mounted) return;
      state = state.copyWith(
        summaries: summaries,
        loading: false,
        clearError: true,
      );
      await _refreshPrivateVotes();
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        error: 'Theme ratings could not be loaded.',
      );
    }
  }

  Future<String?> rate(String theme, int stars) async {
    final endpoint = _ratingsEndpoint('rating');
    if (endpoint == null || !ratedThemeIds.contains(theme)) {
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
      voter = await _raterId();
      final vote = jsonEncode({'theme': theme, 'stars': stars, 'voter': voter});
      final nonce = await Isolate.run(() => _proofOfWork(vote));
      final body = jsonEncode({'vote': vote, 'n': nonce});
      final status = await ref
          .read(platformServiceProvider)
          .usagePingStaged(_ratingsEndpoint('rating')!.toString(), body)
          .timeout(const Duration(seconds: 25));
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
    } catch (_) {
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
      final id = voter ?? await _raterId();
      await _mergePreviousIdentity(id);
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
            ratedThemeIds.contains(entry.key) &&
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

  Future<void> _mergePreviousIdentity(String current) async {
    final previous = PrefsService.getString(PrefsKeys.themeRaterPreviousId, '');
    if (!_raterPattern.hasMatch(previous) || previous == current) return;
    final endpoint = _ratingsEndpoint('rating/pair');
    if (endpoint == null) return;
    try {
      final pair = jsonEncode({'voter': current, 'previous': previous});
      final nonce = await Isolate.run(() => _proofOfWork(pair));
      final status = await ref
          .read(platformServiceProvider)
          .usagePingStaged(
            endpoint.toString(),
            jsonEncode({'pair': pair, 'n': nonce}),
          )
          .timeout(const Duration(seconds: 25));
      if (status == 204) {
        await PrefsService.remove(PrefsKeys.themeRaterPreviousId);
      }
    } catch (_) {
      // Retry on the next ratings refresh; both identities remain available.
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
              ratedThemeIds.contains(entry.key) &&
              entry.value is int &&
              entry.value >= 1 &&
              entry.value <= 5)
            entry.key as String: entry.value as int,
      };
    } catch (_) {
      return const {};
    }
  }

  Future<String> _raterId() async {
    final saved = PrefsService.getString(PrefsKeys.themeRaterId, '');
    if (_raterPattern.hasMatch(saved)) return saved;
    final random = Random.secure();
    final id = List<String>.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await PrefsService.setString(PrefsKeys.themeRaterId, id);
    return id;
  }
}

int _proofOfWork(String vote) {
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
    if (zeroBits >= _proofBits) return nonce;
    nonce++;
  }
}
