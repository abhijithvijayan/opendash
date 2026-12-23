import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/gallery_state.dart' show galleryPackSpace;
import 'package:opendash/state/pack_inbox.dart';
import 'package:opendash/state/theme_ratings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('accepts only complete rating summaries in the five-star range', () {
    expect(
      ThemeRatingSummary.parse({'average': 4.25, 'count': 12})?.average,
      4.25,
    );
    expect(ThemeRatingSummary.parse({'average': 4, 'count': 12})?.count, 12);
    expect(ThemeRatingSummary.parse(null), isNull);
    expect(ThemeRatingSummary.parse({'average': 4.2}), isNull);
    expect(ThemeRatingSummary.parse({'average': 0, 'count': 12}), isNull);
    expect(ThemeRatingSummary.parse({'average': 5.1, 'count': 12}), isNull);
    expect(
      ThemeRatingSummary.parse({'average': double.nan, 'count': 12}),
      isNull,
    );
    expect(ThemeRatingSummary.parse({'average': 4.2, 'count': 0}), isNull);
  });

  test('the themes that may be rated are the server\'s list', () {
    final answer = readRatingsAnswer({
      'ratings': {
        'wild-mood': {'average': 4.5, 'count': 2},
        'gone': {'average': 3, 'count': 1},
      },
      'themes': ['classic', 'wild-mood', 'Bad Id', 7],
    });
    expect(answer.rated, {'classic', 'wild-mood'});
    expect(answer.summaries.keys, ['wild-mood']);
    // A server that does not list them: only what it has summaries of.
    final old = readRatingsAnswer({
      'ratings': {
        'apex': {'average': 4, 'count': 1},
      },
    });
    expect(old.rated, {'apex'});
  });

  // A kept gallery theme is a pack; its card and Customise asked the server
  // about `pack:<space>/paper` and offered no stars (owner, 2026-12-23).
  test('a gallery theme kept as a pack is rated under its gallery id', () {
    expect(ratingIdOf('pack:$galleryPackSpace/paper'), 'paper');
    expect(ratingIdOf('pack:$galleryPackSpace/segment'), 'segment');
    expect(ratingIdOf('apex'), 'apex');
    expect(ratingIdOf('classic'), 'classic');
    expect(ratingIdOf('pack:0123456789abcdef/paper'), 'pack:0123456789abcdef/paper', reason: "another publisher's pack is not the gallery's");
  });

  test('the proof of work is 18 bits, and has them', () {
    expect(ratingProofBits, 18);
    const vote = '{"theme":"apex","stars":4,"voter":"x"}';
    final n = proofOfWork(vote, bits: 12);
    final digest = sha256.convert(utf8.encode('$vote:$n')).bytes;
    expect(digest[0], 0);
    expect(digest[1] >> 4, 0);
  });

  group('who the scooter votes as', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await PrefsService.init();
    });
    final a = 'a' * 64, b = 'b' * 64;

    test('its own id until a phone pairs; then the pair\'s, its own kept', () async {
      final own = await RaterIds.own();
      expect(await RaterIds.active(), own);
      expect(await RaterIds.takePair(a), [own]);
      expect(await RaterIds.active(), a);
      expect(await RaterIds.own(), own, reason: 'never replaced');
    });

    test('a second pairing before the merge never drops the first id', () async {
      final own = await RaterIds.own();
      await RaterIds.takePair(a);
      expect(await RaterIds.takePair(b), [own, a]);
      await RaterIds.merged(a, [own]);
      expect(RaterIds.unmerged(), [own, a], reason: 'merged into an id no longer voted as');
      await RaterIds.merged(b, [own]);
      expect(RaterIds.unmerged(), [a]);
    });

    test('the same pair again waits for nothing new', () async {
      await RaterIds.takePair(a);
      expect(await RaterIds.takePair(a), hasLength(1));
    });

    test('the single previous id of the betas is still merged', () async {
      await PrefsService.setString(PrefsKeys.themeRaterPreviousId, b);
      expect(RaterIds.unmerged(), [b]);
      final own = await RaterIds.own();
      expect(await RaterIds.takePair(a), [b, own]);
    });

    test('the pair key is made once and is not the own id', () async {
      final key = RaterIds.pairKey();
      expect(key, matches(RegExp(r'^[0-9a-f]{64}$')));
      await Future<void>.delayed(Duration.zero);
      expect(RaterIds.pairKey(), key);
      expect(key, isNot(await RaterIds.own()));
    });
  });

  test('the companion\'s pairing and merge files are read strictly', () {
    final voter = 'c' * 64, request = '1' * 32;
    expect(
      readThemeRatingPairPending(
        jsonEncode({'v': 2, 'request': request, 'voter': voter}),
      )?.v,
      2,
    );
    expect(
      readThemeRatingPairPending(
        jsonEncode({'v': 1, 'request': request, 'voter': voter}),
      )?.v,
      1,
    );
    expect(
      readThemeRatingPairPending(
        jsonEncode({'v': 3, 'request': request, 'voter': voter}),
      ),
      isNull,
    );
    expect(
      readThemeRatingMerged(
        jsonEncode({
          'v': 1,
          'voter': voter,
          'merged': ['d' * 64],
        }),
      )?.merged,
      ['d' * 64],
    );
    expect(
      readThemeRatingMerged(
        jsonEncode({
          'v': 1,
          'voter': voter,
          'merged': ['nope'],
        }),
      ),
      isNull,
    );
  });
}
