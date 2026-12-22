import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/painting.dart' show Size;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/build_info.dart';
import '../services/picture_codec.dart';
import '../services/platform_provider.dart';
import '../theme/dash_theme.dart' show DashTheme;
import '../theme/pack_colors.dart';
import '../theme_pack/core_data.dart';
import '../theme_pack/ground_check.dart';
import '../theme_pack/pack_check.dart';
import '../theme_pack/pack_format.dart';
import '../theme_pack/picture_check.dart';
import '../themes/engine/theme_api.dart' show DashSkin;
import '../themes/pack/pack_theme.dart';
import '../themes/registry.dart';
import 'ground.dart';
import 'pack_registry.dart';
import 'pack_store.dart';
import 'rider_state.dart' show riderEpochProvider;
import 'riding_lockout.dart';
import 'theme_choice.dart';
import 'theme_state.dart' show dayNightStylesProvider;
import 'theme_states.dart';
import 'active_theme.dart';
import 'theme_ratings.dart' show RaterIds;
import 'theme_trial.dart';
import 'toast_state.dart';
import '../models/catalog_format.dart' show withdrawnMatch;
import '../theme_pack/gallery_index.dart'
    show galleryIndexMaxBytes, gallerySigMaxBytes;
import 'catalog_state.dart' show catalogWithdrawnPacksProvider;
import 'gallery_state.dart';

/// `<externalFilesDir>/companion`, where the companion leaves what it sends.
final packInboxDirProvider = Provider<Directory?>((ref) {
  final dir = ref.read(platformServiceProvider).externalFilesDir();
  return dir == null ? null : Directory('$dir/companion');
});

final packStoreProvider = Provider<PackStore?>((ref) {
  final dir = ref.read(platformServiceProvider).internalFilesDir();
  return dir == null ? null : PackStore(Directory('$dir/themes'));
});

final _sha = RegExp(r'^[0-9a-f]{64}$');
final _space = RegExp(r'^(local|[0-9a-f]{16})$');
final _request = RegExp(r'^[0-9a-f]{32}$');
final _unsafe = RegExp(
  r'[\u0000-\u001F\u007F-\u009F\u200B-\u200F\u2028\u2029\u202A-\u202E\u2060-\u2069\uFEFF]',
  unicode: true,
);

/// A theme's id as the log may hold it: official gallery themes are public;
/// any other pack is only "a pack" (its publisher's space and the rider's
/// own are theirs).
String logThemeId(String id) {
  if (!id.startsWith('pack:')) return id;
  return id.startsWith('pack:$galleryPackSpace/') ? id : 'pack';
}

/// Official gallery themes use their public id in the store; the catalogue
/// names them by the gallery publisher's pack id.
String withdrawalId(String storedId) => PackRegistry.isGalleryThemeId(storedId)
    ? 'pack:$galleryPackSpace/$storedId'
    : storedId;

Future<String> _shaOf(Uint8List bytes) => Isolate.run(() => sha256Hex(bytes));

Future<({Pack? pack, List<PackRefusal> refusals})> _parse(
  Uint8List bytes,
  bool gallery,
) => Isolate.run(() => parsePack(bytes, fromGallery: gallery));

Future<(({Pack? pack, List<PackRefusal> refusals}), String)> _parseAndHash(
  Uint8List bytes,
  bool gallery,
) => Isolate.run(
  () => (parsePack(bytes, fromGallery: gallery), sha256Hex(bytes)),
);

const _pendingMax = 16 * 1024;
const _pictureMax = 8 * 1024 * 1024;

/// `theme-pack-pending.json`: `{"v":1,"packs":[{"sha256","space","sourceName"}],"try":sha|null}`; null when not that.
({
  List<({String sha256, String space, String sourceName})> packs,
  String? tryIt,
  String? request,
})?
readPackPending(String raw) {
  try {
    final j = jsonDecode(raw);
    if (j is! Map || j['v'] != 1 || j['packs'] is! List) return null;
    final list = j['packs'] as List;
    if (list.isEmpty || list.length > PackCore.maxPacks) return null;
    final packs = <({String sha256, String space, String sourceName})>[];
    for (final p in list) {
      if (p is! Map) return null;
      final sha = p['sha256'], space = p['space'], name = p['sourceName'];
      if (sha is! String ||
          !_sha.hasMatch(sha) ||
          space is! String ||
          !_space.hasMatch(space)) {
        return null;
      }
      if (name is! String || name.runes.length > 24 || _unsafe.hasMatch(name)) {
        return null;
      }
      packs.add((sha256: sha, space: space, sourceName: name));
    }
    final t = j['try'];
    if (t != null && (t is! String || !packs.any((p) => p.sha256 == t))) {
      return null;
    }
    final request = j['request'];
    if (request != null && (request is! String || !_request.hasMatch(request))) {
      return null;
    }
    return (packs: packs, tryIt: t as String?, request: request as String?);
  } on FormatException {
    return null;
  }
}

/// `own-picture-pending.json`: a picture handoff or a request to clear the
/// rider's dashboard/lock wallpaper. The built-in theme definition is never
/// edited; these are rider-specific grounds held in ThemeChoice.
({
  String theme,
  String? dash,
  String? lock,
  List<String> remove,
  double extra,
  String side,
  String? request,
})?
readOwnPicturePending(String raw) {
  try {
    final j = jsonDecode(raw);
    if (j is! Map || j['v'] != 1) return null;
    final theme = j['theme'],
        dash = j['dash'],
        lock = j['lock'],
        extra = j['extra'] ?? 0,
        side = j['side'] ?? 'both',
        removeRaw = j['remove'] ?? const [],
        request = j['request'];
    if (side is! String || !const {'dark', 'light', 'both'}.contains(side)) {
      return null;
    }
    if (theme is! String ||
        theme.length > 48 ||
        !RegExp(r'^[a-z][a-z0-9:/-]*$').hasMatch(theme)) {
      return null;
    }
    if (dash != null && (dash is! String || !_sha.hasMatch(dash))) return null;
    if (lock != null && (lock is! String || !_sha.hasMatch(lock))) return null;
    if (removeRaw is! List ||
        removeRaw.any(
          (part) => part is! String || !const {'dash', 'lock'}.contains(part),
        ) ||
        removeRaw.toSet().length != removeRaw.length) {
      return null;
    }
    if (request != null && (request is! String || !_request.hasMatch(request))) {
      return null;
    }
    if (dash == null && lock == null && removeRaw.isEmpty) return null;
    if (extra is! num || !extra.isFinite || extra < 0 || extra > 0.4) {
      return null;
    }
    return (
      theme: theme,
      dash: dash as String?,
      lock: lock as String?,
      remove: [for (final part in removeRaw) part as String],
      extra: extra.toDouble(),
      side: side,
      request: request as String?,
    );
  } on FormatException {
    return null;
  }
}

/// The id of this scooter and the phone, handed over only by Companion
/// while connected to a verified OpenDash install. The 256-bit id is a
/// private bearer credential. v 2: the phone derived it for this pair and
/// merges what waits; v 1 (older companions): the phone's own id.
({String voter, String request, int v})? readThemeRatingPairPending(
  String raw,
) {
  try {
    final value = jsonDecode(raw);
    if (value is! Map || (value['v'] != 1 && value['v'] != 2)) return null;
    final voter = value['voter'], request = value['request'];
    if (voter is! String ||
        !_sha.hasMatch(voter) ||
        request is! String ||
        !_request.hasMatch(request)) {
      return null;
    }
    return (voter: voter, request: request, v: value['v'] as int);
  } on FormatException {
    return null;
  }
}

/// `theme-rating-merged.json`: the phone merged these ids' votes into
/// [voter] on the server.
({String voter, List<String> merged})? readThemeRatingMerged(String raw) {
  try {
    final value = jsonDecode(raw);
    if (value is! Map || value['v'] != 1) return null;
    final voter = value['voter'], merged = value['merged'];
    if (voter is! String || !_sha.hasMatch(voter) || merged is! List) {
      return null;
    }
    if (merged.length > 32 ||
        merged.any((id) => id is! String || !_sha.hasMatch(id))) {
      return null;
    }
    return (voter: voter, merged: merged.cast<String>());
  } on FormatException {
    return null;
  }
}

final packInboxProvider = NotifierProvider<PackInbox, void>(PackInbox.new);

String? _requestFrom(String? raw) {
  if (raw == null) return null;
  try {
    final value = jsonDecode(raw);
    final request = value is Map ? value['request'] : null;
    return request is String && _request.hasMatch(request) ? request : null;
  } on FormatException {
    return null;
  }
}

/// Installs the packs and pictures the companion sent, only while not
/// riding and unlocked; otherwise at the next such moment. Each is checked
/// here, whatever checked it before.
class PackInbox extends Notifier<void> {
  bool _waiting = false;
  Future<void>? _running;

  /// The look in progress, for tests.
  Future<void> get settled => _running ?? Future.value();

  @override
  void build() {
    void retry() {
      if (_waiting && !_held) {
        scheduleMicrotask(() => ref.mounted ? look() : null);
      }
      if (_recheckWaiting && !_held) {
        scheduleMicrotask(() => ref.mounted ? recheck() : null);
      }
    }

    // Another rider's own pictures were kept under their settings: they are
    // held to their hashes, and to this build, when that rider is here.
    ref.listen(
      riderEpochProvider,
      (_, _) => scheduleMicrotask(() {
        if (!ref.mounted) return;
        if (_held) {
          _recheckWaiting = true;
        } else {
          unawaited(_recheckOwn(BuildInfo.number ?? 0));
        }
      }),
    );
    ref.listen(ridingLockoutProvider, (_, _) => retry());
    ref.listen(vehicleProvider.select((v) => v.locked), (_, _) => retry());
  }

  bool get _held =>
      ref.read(ridingLockoutProvider) || ref.read(vehicleProvider).locked;

  Future<void> look() =>
      _running ??= _look().whenComplete(() => _running = null);

  /// Takes [id] off the scooter. The kept theme goes to Classic first.
  ///
  /// Removing a selected theme returns the rider to Classic.
  void remove(String id) {
    final galleryTheme = PackRegistry.isGalleryThemeId(id);
    final trial = ref.read(themeTrialProvider)?.to;
    if (trial == id || galleryTheme && trial == PackRegistry.nextId(id)) {
      ref.read(themeTrialProvider.notifier).revert('removed');
    }
    if (ref.read(storedThemeIdProvider) == id) keepTheme(ref, classicTheme.id);
    _dropOwn(id);
    ref.read(packStoreProvider)?.remove(id);
    PackRegistry.drop(id);
    ref.read(installedThemesProvider.notifier).changed();
    ref.read(groundsRevisionProvider.notifier).bump();
    logEvent('theme', 'pack_removed', {'id': logThemeId(id)});
  }

  /// Takes the rider's own picture off [themeId]'s dash or lock ([part]).
  void removeOwnPicture(
    String themeId,
    String part, {
    String why = 'rider',
    bool preserve = false,
  }) {
    final grounds = {...ThemeChoice.groundsFor(themeId)};
    final own = grounds.remove(part);
    if (own == null) return;
    if (preserve && own is Map) {
      final archived = grounds['archivedPictures'] is Map
          ? Map<String, Object?>.from(grounds['archivedPictures'] as Map)
          : <String, Object?>{};
      archived[part] = Map<String, Object?>.from(own);
      grounds['archivedPictures'] = archived;
    } else if (own is Map && own['file'] is String) {
      _delete(File(own['file'] as String));
    }
    ThemeChoice.setGroundsFor(themeId, grounds);
    ref.read(groundsRevisionProvider.notifier).bump();
    logEvent('theme', 'own_picture_removed', {'part': part, 'why': why});
  }

  /// Reattaches a legacy picture archived by Companion's Restore Classic
  /// action, after checking it against this build's current layout.
  Future<bool> restoreOwnPicture(String themeId, String part) async {
    if (!const {'dash', 'lock'}.contains(part)) return false;
    if (_held) {
      ref
          .read(toastProvider.notifier)
          .show('Stop and unlock before restoring a picture.');
      return false;
    }
    final grounds = {...ThemeChoice.groundsFor(themeId)};
    final archivedRaw = grounds['archivedPictures'];
    if (archivedRaw is! Map || archivedRaw[part] is! Map) return false;
    if (grounds[part] is Map) {
      ref
          .read(toastProvider.notifier)
          .show('Remove the current picture before restoring.');
      return false;
    }
    final skin = themeById(themeId);
    Map<String, Object?>? checked;
    try {
      checked = await _ownStillPasses(
        skin,
        part,
        archivedRaw[part] as Map,
        BuildInfo.number ?? 0,
      );
    } catch (_) {
      checked = null;
    }
    if (!ref.mounted) return false;
    if (_held) {
      ref
          .read(toastProvider.notifier)
          .show('Stop and unlock before restoring a picture.');
      return false;
    }
    if (checked == null) {
      ref
          .read(toastProvider.notifier)
          .show('Saved picture failed. Choose another in Companion.');
      return false;
    }
    final archived = Map<String, Object?>.from(archivedRaw)..remove(part);
    if (archived.isEmpty) {
      grounds.remove('archivedPictures');
    } else {
      grounds['archivedPictures'] = archived;
    }
    grounds[part] = checked;
    ThemeChoice.setGroundsFor(themeId, grounds);
    ref.read(groundsRevisionProvider.notifier).bump();
    ref.read(toastProvider.notifier).show('Your saved picture was restored.');
    logEvent('theme', 'own_picture_restored', {'part': part});
    return true;
  }

  /// This rider's own pictures under [themeId], and what the theme kept of
  /// them: they were judged against a pack that is going.
  void _dropOwn(String themeId) {
    final grounds = ThemeChoice.groundsFor(themeId);
    for (final part in const ['dash', 'lock']) {
      if (grounds[part] != null) {
        removeOwnPicture(themeId, part, why: 'pack_removed');
      }
    }
  }

  void _delete(File f) {
    try {
      if (f.existsSync()) f.deleteSync();
    } on FileSystemException {
      // Nothing reads it again.
    }
  }

  /// The background of [themeId] the rider picked; in a picture set, with
  /// its palettes.
  void chooseBackground(String themeId, String background) {
    ThemeChoice.setGroundsFor(themeId, {
      ...ThemeChoice.groundsFor(themeId),
      'choice': background,
    });
    final skin = ref.read(activeSkinProvider);
    if (skin is PackTheme && skin.id == themeId) {
      if (skin.backgroundPalettes[background] case final pair?) {
        DashTheme? of(String? id) => id == null ? null : skin.palette(id)?.palette;
        ref
            .read(dayNightStylesProvider.notifier)
            .wear(day: of(pair.light), night: of(pair.dark));
      }
    }
    ref.read(groundsRevisionProvider.notifier).bump();
  }

  Future<void> _look() async {
    final dir = ref.read(packInboxDirProvider);
    if (dir == null) return;
    final packs = File('${dir.path}/theme-pack-pending.json'),
        own = File('${dir.path}/own-picture-pending.json'),
        ratingPair = File('${dir.path}/theme-rating-pair-pending.json'),
        ratingMerged = File('${dir.path}/theme-rating-merged.json');
    if (!packs.existsSync() &&
        !own.existsSync() &&
        !ratingPair.existsSync() &&
        !ratingMerged.existsSync()) {
      return;
    }
    // The rating link shows nothing and changes no theme, so a locked
    // scooter answers it (on its charger is when the phone is in hand: the
    // owner's phone gave up twice before the unlock, 2026-12-21). Not on
    // the move, like the rest.
    if (!ref.read(ridingLockoutProvider)) {
      if (ratingPair.existsSync()) await _ratingPair(dir, ratingPair);
      if (!ref.mounted) return;
      if (ratingMerged.existsSync()) {
        final raw = _take(ratingMerged, _pendingMax);
        final merged = raw == null ? null : readThemeRatingMerged(raw);
        if (merged != null) await RaterIds.merged(merged.voter, merged.merged);
      }
      if (!ref.mounted) return;
    }
    if (_held) {
      _waiting = true;
      return;
    }
    _waiting = false;
    if (packs.existsSync()) await _packs(dir, packs);
    if (!ref.mounted) return;
    if (own.existsSync()) await _own(dir, own);
  }

  String? _take(File f, int max) {
    try {
      final text = f.lengthSync() <= max ? f.readAsStringSync() : null;
      f.deleteSync();
      return text;
    } on FileSystemException {
      return null;
    }
  }

  Uint8List? _takeBytes(File f, int max) {
    try {
      if (!f.existsSync()) return null;
      final bytes = f.lengthSync() <= max ? f.readAsBytesSync() : null;
      f.deleteSync();
      return bytes;
    } on FileSystemException {
      return null;
    }
  }

  void _clear(Directory d) {
    try {
      if (d.existsSync()) d.deleteSync(recursive: true);
    } on FileSystemException {
      // Read again next time, and refused again.
    }
  }

  Null _refuse(
    String what,
    String why, {
    String? id,
    PackRule? rule,
    void Function(String reason)? onRefused,
  }) {
    onRefused?.call(why);
    logEvent('theme', 'pack_refused', {
      'id': ?(id == null ? null : logThemeId(id)),
      'rule': rule?.name ?? 'other',
    });
    ref.read(toastProvider.notifier).show('$what was not installed: $why');
  }

  Future<void> _publishReceipt(
    Directory dir, {
    required String request,
    required String kind,
    required List<Map<String, Object?>> items,
    String? error,
    String? trial,
  }) async {
    final result = File('${dir.path}/theme-handoff-result.json');
    final part = File('${result.path}.part');
    try {
      await part.writeAsString(
        jsonEncode({
          'v': 1,
          'request': request,
          'kind': kind,
          'items': items,
          'error': ?error,
          'trial': ?trial,
        }),
      );
      await part.rename(result.path);
    } on FileSystemException {
      logEvent('theme', 'handoff_receipt_failed', {'kind': kind});
    }
  }

  Future<void> _packs(Directory dir, File pendingFile) async {
    final raw = _take(pendingFile, _pendingMax);
    final request = _requestFrom(raw);
    final pending = raw == null ? null : readPackPending(raw);
    if (pending == null) {
      _clear(Directory('${dir.path}/theme-packs'));
      if (request != null) {
        await _publishReceipt(
          dir,
          request: request,
          kind: 'packs',
          items: const [],
          error: 'What the phone sent could not be read.',
        );
      }
      return _refuse('A theme', 'what the phone sent could not be read.');
    }
    // A gallery index the companion handed over with its packs: proof, for
    // this read, that a pack is the gallery's (spec §3, §6).
    final handed = await ref
        .read(galleryProvider.notifier)
        .handOver(
          _takeBytes(
            File('${dir.path}/theme-packs/index.json'),
            galleryIndexMaxBytes,
          ),
          _takeBytes(
            File('${dir.path}/theme-packs/index.json.sig'),
            gallerySigMaxBytes,
          ),
        );
    if (!ref.mounted) return;
    String? tryId;
    // An update is tried beside the version in use, one at a time.
    ({String id, String name, String sha256})? update;
    final items = <Map<String, Object?>>[];
    for (final p in pending.packs) {
      String? refusal;
      final got = await _install(
        dir,
        p.sha256,
        p.space,
        p.sourceName,
        handed,
        mayStage: update == null,
        onRefused: (why) => refusal = why,
      );
      if (!ref.mounted) return;
      if (got == null) {
        items.add({
          'sha256': p.sha256,
          'accepted': false,
          'reason': refusal ?? 'OpenDash could not install this theme.',
        });
        continue;
      }
      items.add({
        'sha256': p.sha256,
        'accepted': true,
        'state': got.staged ? 'staged' : 'installed',
      });
      if (got.staged) {
        update = (id: got.id, name: got.name, sha256: p.sha256);
      } else if (p.sha256 == pending.tryIt) {
        tryId = got.id;
      }
    }
    _clear(Directory('${dir.path}/theme-packs'));
    ref.read(installedThemesProvider.notifier).changed();
    ref.read(groundsRevisionProvider.notifier).bump();
    var trialStarted = false;
    if (update != null) {
      trialStarted = tryUpdate(update.id, update.name, source: 'companion');
    } else if (tryId != null) {
      trialStarted = ref
          .read(themeTrialProvider.notifier)
          .start(tryId, source: 'companion');
    }
    if (pending.request case final request?) {
      await _publishReceipt(
        dir,
        request: request,
        kind: 'packs',
        items: items,
        trial: pending.tryIt == null
            ? 'not_requested'
            : trialStarted
            ? 'started'
            : 'not_started',
      );
    }
  }

  /// Puts a staged update on trial. One that cannot be tried now (the rider
  /// set off, or locked, while it was being checked) is dropped: it is
  /// never kept unseen.
  bool tryUpdate(String nextId, String name, {required String source}) {
    if (ref.read(themeTrialProvider.notifier).start(nextId, source: source)) {
      return true;
    }
    ref.read(packStoreProvider)?.discard();
    stagedThemes.clear();
    logEvent('theme', 'pack_update_dropped', {
      'id': logThemeId(PackRegistry.stagedFor(nextId) ?? nextId),
    });
    ref
        .read(toastProvider.notifier)
        .show('$name was not updated. Send it again.');
    return false;
  }

  /// What was installed. [handed]: the hashes of a gallery index that came
  /// with the packs and verified.
  Future<({String id, String name, bool staged})?> _install(
    Directory dir,
    String sha,
    String space,
    String sourceName,
    Set<String> handed, {
    required bool mayStage,
    required void Function(String reason) onRefused,
  }) async {
    final bytes = _takeBytes(
      File('${dir.path}/theme-packs/$sha.odtheme'),
      PackCore.maxBytes,
    );
    final hashing = Stopwatch()..start();
    if (bytes == null || await _shaOf(bytes) != sha) {
      return _refuse(
        'A theme',
        'the file did not arrive whole.',
        onRefused: onRefused,
      );
    }
    if (!ref.mounted) return null;
    final gallery =
        handed.contains(sha) || ref.read(galleryProvider.notifier).proven(sha);
    // Only a verified index makes a pack the gallery's; one that says so
    // and is in none is refused. One that is listed is the gallery's
    // whatever space the phone said.
    if (space == galleryPackSpace && !gallery) {
      return _refuse(
        'A theme',
        'it says it is from the gallery, and the gallery does not list it.',
        rule: PackRule.format,
        onRefused: onRefused,
      );
    }
    return installBytes(
      bytes,
      space: gallery ? galleryPackSpace : space,
      sourceName: gallery ? 'Gallery' : sourceName,
      gallery: gallery,
      mayStage: mayStage,
      onRefused: onRefused,
      hashed: (sha: sha, ms: hashing.elapsedMilliseconds),
    );
  }

  /// Checks [bytes] as the scooter checks every pack, re-encodes its
  /// pictures and stores it: the inbox's path and the gallery's. Null, with
  /// the rider told why, when refused. [gallery]: its hash is in a gallery
  /// index OpenDash verified.
  ///
  /// A pack that is not installed yet is installed, and changes nothing on
  /// screen. A newer version of an installed one is never put in its place
  /// here: it is written beside it (`PackStore.stage`, `staged` in the
  /// answer, its id the one to try) and takes the place only when a rider
  /// has tried it and pressed Keep. [mayStage] off refuses such an update:
  /// only one can be tried at a time.
  ///
  /// [hashed]: [bytes]' SHA-256, already found by the caller, and how long
  /// that took. [onPicture]: how many of its pictures are made, of how many.
  Future<({String id, String name, bool staged})?> installBytes(
    Uint8List bytes, {
    required String space,
    required String sourceName,
    bool gallery = false,
    bool mayStage = true,
    bool silent = false,
    void Function(String reason)? onRefused,
    ({String sha, int ms})? hashed,
    void Function(int done, int of)? onPicture,
  }) async {
    final store = ref.read(packStoreProvider);
    if (store == null) {
      onRefused?.call('OpenDash could not store this theme.');
      return null;
    }
    // How long each step took, logged once it is in: a photo pack sat on
    // Checking for long on the scooter and nothing said where (2026-12-22).
    final watch = Stopwatch()..start();
    final timing = <String, Object>{
      if (hashed != null && hashed.ms > 0) 'hashMs': hashed.ms,
    };
    int lap() {
      final ms = watch.elapsedMilliseconds;
      watch.reset();
      return ms;
    }

    final (parsed, sha) = hashed == null
        ? await _parseAndHash(bytes, gallery)
        : (await _parse(bytes, gallery), hashed.sha);
    timing['parseMs'] = lap();
    if (!ref.mounted) return null;
    final pack = parsed.pack;
    if (pack == null) {
      return _refuse(
        'A theme',
        parsed.refusals.first.message,
        rule: parsed.refusals.first.rule,
        onRefused: onRefused,
      );
    }
    // Official gallery themes use their public id, including on first install.
    final galleryTheme = gallery && PackRegistry.isGalleryThemeId(pack.id);
    final id = galleryTheme ? pack.id : 'pack:$space/${pack.id}';
    // A pack that says it needs a newer OpenDash is taken at its word: it may
    // count on drawing this build does not do.
    if (_tooNew(pack)) {
      return _refuse(
        pack.name,
        'it needs a newer OpenDash.',
        id: id,
        rule: PackRule.format,
        onRefused: onRefused,
      );
    }
    if (withdrawnMatch(
          ref.read(catalogWithdrawnPacksProvider),
          sha256: sha,
          storedId: withdrawalId(id),
          version: pack.version,
        ) !=
        null) {
      return _refuse(
        pack.name,
        'it was withdrawn.',
        id: id,
        onRefused: onRefused,
      );
    }
    // A base that is another pack is not resolved yet.
    if (pack.dash case PackBase(id: final base) when base != 'classic') {
      return _refuse(
        pack.name,
        'it needs a newer OpenDash.',
        id: id,
        rule: PackRule.format,
        onRefused: onRefused,
      );
    }
    final old = store.index().where((p) => p.storedId == id).firstOrNull;
    // A missing gallery theme is a first install. Only a kept pack needs a
    // staged update; a set-aside pack may be replaced directly.
    final inUse = old != null && !old.setAside;
    final have = old?.version ?? 0;
    if (galleryTheme && inUse && have >= pack.version) {
      return _refuse(
        pack.name,
        have == pack.version
            ? 'OpenDash already has this version.'
            : 'OpenDash already has version $have.',
        id: id,
        onRefused: onRefused,
      );
    }
    if (!galleryTheme && inUse && have >= pack.version) {
      return _refuse(
        pack.name,
        'version $have is already installed.',
        id: id,
        onRefused: onRefused,
      );
    }
    if (inUse && !mayStage) {
      return _refuse(
        pack.name,
        'one update is tried at a time. Send it again.',
        id: id,
        onRefused: onRefused,
      );
    }
    final codec = ref.read(pictureCodecProvider);
    final pictures = <String, PackPicture>{};
    final pngs = <String, Uint8List>{};
    // A few at a time: each one's PNG is made on a thread of its own while
    // the engine decodes the next. Not all at once, for the memory.
    final assets = pack.assets.entries.toList();
    final coded = List<CodedPicture?>.filled(assets.length, null);
    var next = 0, done = 0, slowest = 0;
    var unreadable = false;
    if (assets.isNotEmpty) onPicture?.call(0, assets.length);
    Future<void> worker() async {
      while (!unreadable && next < assets.length && ref.mounted) {
        final i = next++;
        final MapEntry(:key, :value) = assets[i];
        final room = pictureRoom(pack, key);
        final one = Stopwatch()..start();
        coded[i] = await codec.recode(value.data, size: room.size, fit: room.fit);
        slowest = math.max(slowest, one.elapsedMilliseconds);
        if (!ref.mounted) return;
        onPicture?.call(++done, assets.length);
        if (coded[i] == null) unreadable = true;
      }
    }

    await Future.wait([for (var w = 0; w < math.min(3, assets.length); w++) worker()]);
    if (!ref.mounted) return null;
    timing['pictures'] = assets.length;
    timing['recodeMs'] = lap();
    timing['recodeMaxMs'] = slowest;
    for (final (i, MapEntry(:key)) in assets.indexed) {
      final c = coded[i];
      if (c == null) {
        return _refuse(
          pack.name,
          'the picture "$key" could not be read.',
          id: id,
          rule: PackRule.picture,
          onRefused: onRefused,
        );
      }
      pictures[key] = c.rgba;
      pngs[key] = c.png;
    }
    final judged = await judgePicturesOffThread(pack, pictures);
    timing['judgeMs'] = lap();
    if (!ref.mounted) return null;
    if (judged.refusal case final r?) {
      return _refuse(
        pack.name,
        r.message,
        id: id,
        rule: r.rule,
        onRefused: onRefused,
      );
    }
    final scrims = judged.scrims;
    // "Gallery" is said only of a pack the gallery's index proved; a source
    // may not borrow the word.
    final origin = gallery
        ? 'Gallery'
        : space == 'local'
        ? 'Yours'
        : sourceName.toLowerCase().contains('gallery')
        ? 'Other source'
        : sourceName;
    final build = BuildInfo.number ?? 0;
    if (inUse) {
      final failed = await store.stageOffThread(
        id,
        bytes,
        pngs,
        scrims,
        name: pack.name,
        version: pack.version,
        origin: origin,
        build: build,
        gallery: gallery,
      );
      if (!ref.mounted) return null;
      if (failed != null) {
        return _refuse(pack.name, failed, id: id, onRefused: onRefused);
      }
      timing['writeMs'] = lap();
      final theme = await PackRegistry.loadStagedOffThread(store);
      timing['loadMs'] = lap();
      if (!ref.mounted) return null;
      if (theme == null) {
        store.discard();
        return _refuse(
          pack.name,
          'it could not be read back.',
          id: id,
          onRefused: onRefused,
        );
      }
      logEvent('theme', 'install_timing', {'id': logThemeId(id), ...timing});
      logEvent('theme', 'pack_staged', {
        'id': logThemeId(id),
        'version': pack.version,
        'from': have,
        if (galleryTheme) 'galleryTheme': true,
      });
      return (id: theme.id, name: pack.name, staged: true);
    }
    // It replaces one set aside: what this rider kept of that one goes with it.
    if (old != null) _dropOwn(id);
    final failed = await store.writeOffThread(
      id,
      bytes,
      pngs,
      scrims,
      name: pack.name,
      version: pack.version,
      origin: origin,
      build: build,
      gallery: gallery,
    );
    if (!ref.mounted) return null;
    if (failed != null) {
      return _refuse(pack.name, failed, id: id, onRefused: onRefused);
    }
    timing['writeMs'] = lap();
    final entry = store.index().firstWhere((p) => p.storedId == id);
    final theme = await PackRegistry.loadOffThread(store, entry);
    timing['loadMs'] = lap();
    if (!ref.mounted) return null;
    if (theme == null) {
      // Never an entry with nothing behind it.
      store.remove(id);
      return _refuse(
        pack.name,
        'it could not be read back.',
        id: id,
        onRefused: onRefused,
      );
    }
    PackRegistry.add(theme);
    logEvent('theme', 'install_timing', {'id': logThemeId(id), ...timing});
    logEvent('theme', 'pack_installed', {
      'id': logThemeId(id),
      'version': pack.version,
      if (gallery) 'gallery': true,
    });
    if (!silent) {
      ref.read(toastProvider.notifier).show('${pack.name} is installed');
    }
    return (id: id, name: pack.name, staged: false);
  }

  /// It asks for a newer OpenDash than this build. A build of unknown number
  /// (a development run) is not held to it.
  static bool _tooNew(Pack pack) {
    final build = BuildInfo.number;
    return build != null && (pack.minOpenDash ?? 0) > build;
  }

  bool _recheckWaiting = false;
  bool _verified = false;

  /// Once the dash is up, at a stop, off the UI thread:
  ///
  /// - every installed pack's files are held to their hashes (a start reads
  ///   them by size alone), once a run;
  /// - a pack checked on another build is checked again on this one, its
  ///   scrims found again; one set aside by an earlier build gets another
  ///   go, and comes back if it passes now;
  /// - this rider's own pictures likewise.
  ///
  /// A pack that fails is set aside (Classic for its rider, told once). It
  /// stays listed, to be removed or replaced. Nothing is switched on the
  /// move or while locked: the rest waits for the next stop.
  Future<void> recheck() async {
    final store = ref.read(packStoreProvider);
    if (store == null) return;
    final build = BuildInfo.number ?? 0;
    final everyByte = !_verified;
    for (final e in store.index()) {
      if (_held) {
        _recheckWaiting = true;
        return;
      }
      final newBuild = e.checkedBuild != build;
      if (e.setAside ? !newBuild : !newBuild && !everyByte) continue;
      final r = await _stillPasses(store, e, judge: newBuild);
      if (!ref.mounted) return;
      if (_held) {
        _recheckWaiting = true;
        return;
      }
      if (r.why == null) {
        if (!newBuild) continue;
        final scrims = r.scrims;
        if (scrims != null) store.rescrim(e.storedId, scrims);
        store.checked(e.storedId, build);
        if (e.setAside) store.setAside(e.storedId, false);
        final now = store
            .index()
            .where((p) => p.storedId == e.storedId)
            .firstOrNull;
        final theme = now == null ? null : PackRegistry.load(store, now);
        if (theme != null) {
          PackRegistry.add(theme);
          ref.read(installedThemesProvider.notifier).changed();
          ref.read(groundsRevisionProvider.notifier).bump();
          if (e.setAside) {
            logEvent('theme', 'pack_back', {'id': logThemeId(e.storedId)});
          }
        }
        continue;
      }
      if (e.setAside) {
        store.checked(e.storedId, build);
        continue;
      }
      ref
          .read(themeWithdrawalProvider.notifier)
          .setAsideNow(e.storedId, e.name, r.why!);
      store.setAside(e.storedId, true);
      if (newBuild) store.checked(e.storedId, build);
      PackRegistry.drop(e.storedId);
      ref.read(installedThemesProvider.notifier).changed();
      logEvent('theme', 'pack_set_aside', {'id': logThemeId(e.storedId)});
    }
    _verified = true;
    _recheckWaiting = false;
    await _recheckOwn(build);
  }

  /// Null `why` when [e] still passes; otherwise why not, in the rider's
  /// words. [judge]: checked in full, with the scrims this build finds;
  /// otherwise only that its files are what was written.
  Future<({String? why, Map<String, double>? scrims})> _stillPasses(
    PackStore store,
    StoredPack e, {
    required bool judge,
  }) async {
    final root = store.root.path;
    final gallery = e.gallery;
    final read = await Isolate.run(() {
      final files = PackStore(Directory(root)).read(e);
      if (files == null) return null;
      return (
        pack: judge ? parsePack(files.pack, fromGallery: gallery).pack : null,
        pngPaths: files.pngPaths,
        read: true,
      );
    });
    if (read == null) {
      return (why: 'Its files changed on the scooter.', scrims: null);
    }
    if (!judge) return (why: null, scrims: null);
    final pack = read.pack;
    if (pack == null) {
      return (why: 'This OpenDash cannot read it.', scrims: null);
    }
    if (_tooNew(pack)) return (why: 'It needs a newer OpenDash.', scrims: null);
    final pictures = await _storedPictures(pack, read.pngPaths);
    if (pictures == null) {
      return (why: 'Its picture could not be read.', scrims: null);
    }
    final judged = await judgePicturesOffThread(pack, pictures);
    return (
      why: judged.refusal?.message,
      scrims: judged.refusal == null ? judged.scrims : null,
    );
  }

  /// [pack]'s pictures as stored, decoded again for the check; null when one
  /// cannot be read.
  Future<Map<String, PackPicture>?> _storedPictures(
    Pack pack,
    Map<String, String> pngPaths,
  ) async {
    final pictures = <String, PackPicture>{};
    for (final MapEntry(:key, :value) in pngPaths.entries) {
      final room = pictureRoom(pack, key);
      final Uint8List png;
      try {
        png = File(value).readAsBytesSync();
      } on FileSystemException {
        return null;
      }
      final coded = await ref
          .read(pictureCodecProvider)
          .recode(png, size: room.size, fit: room.fit);
      if (coded == null) return null;
      pictures[key] = coded.rgba;
    }
    return pictures;
  }

  /// This rider's own pictures, under every theme that has one: the file is
  /// the one OpenDash wrote, and on a build that has not judged it, or under
  /// a pack that changed since, it is judged again and its scrims found
  /// again. One that fails is taken off, and the theme's own ground shows.
  Future<void> _recheckOwn(int build) async {
    for (final theme in [...allThemes]) {
      if (PackRegistry.stagedFor(theme.id) != null) continue;
      for (final part in const ['dash', 'lock']) {
        final own = ThemeChoice.groundsFor(theme.id)[part];
        if (own is! Map) continue;
        if (_held) {
          _recheckWaiting = true;
          return;
        }
        final ok = await _ownStillPasses(theme, part, own, build);
        if (!ref.mounted) return;
        if (_held) {
          _recheckWaiting = true;
          return;
        }
        if (ok != null) {
          final grounds = {...ThemeChoice.groundsFor(theme.id), part: ok};
          ThemeChoice.setGroundsFor(theme.id, grounds);
          ref.read(groundsRevisionProvider.notifier).bump();
        } else {
          // A picture that is still the one OpenDash wrote is kept aside,
          // never deleted: an update's stricter check is not the rider's
          // choice, and Themes offers it back. One changed by another hand
          // goes.
          final intact = await _intact(own);
          if (!ref.mounted) return;
          removeOwnPicture(theme.id, part, why: 'recheck', preserve: intact);
          ref
              .read(toastProvider.notifier)
              .show(
                intact
                    ? 'Your ${theme.name} picture is saved in Themes'
                    : 'Your picture on ${theme.name} was taken off',
              );
        }
      }
    }
  }

  /// Whether [own]'s file is still the one OpenDash wrote.
  Future<bool> _intact(Map own) async {
    final path = own['file'], sha = own['sha'];
    if (path is! String || sha is! String) return false;
    try {
      return await _shaOf(File(path).readAsBytesSync()) == sha;
    } on FileSystemException {
      return false;
    }
  }

  /// The pack a theme's own pictures were judged under: its id and version.
  String _under(DashSkin theme) {
    final e = ref
        .read(packStoreProvider)
        ?.index()
        .where((p) => p.storedId == theme.id)
        .firstOrNull;
    return e == null ? theme.id : '${e.sha256.substring(0, 12)}:${e.version}';
  }

  /// [own] as it may stay (the same entry, or with scrims found again); null
  /// when it may not.
  Future<Map<String, Object?>?> _ownStillPasses(
    DashSkin theme,
    String part,
    Map own,
    int build,
  ) async {
    final path = own['file'],
        sha = own['sha'],
        side = own['side'] ?? 'both',
        extra = own['extra'] ?? 0;
    if (!theme.ownPicture ||
        path is! String ||
        sha is! String ||
        side is! String ||
        extra is! num) {
      return null;
    }
    final Uint8List png;
    try {
      png = File(path).readAsBytesSync();
    } on FileSystemException {
      return null;
    }
    if (await _shaOf(png) != sha) return null;
    final entry = Map<String, Object?>.from(own);
    if (own['build'] == build && own['under'] == _under(theme)) return entry;
    final coded = await ref.read(pictureCodecProvider).recode(png);
    if (coded == null || !ref.mounted) return null;
    final judged = await _judgeOwn(
      theme,
      part,
      coded.rgba,
      side,
      extra.toDouble().clamp(0.0, 0.4),
    );
    if (judged.refusal != null) return null;
    return {
      ...entry,
      'scrims': judged.scrims,
      'build': build,
      'under': _under(theme),
    };
  }

  List<PackPalette> _sideOf(DashSkin theme, String side) => [
    for (final p in theme.palettes)
      if (side == 'both' || p.palette.isLight == (side == 'light'))
        PackPalette(p.id, packColorsOf(p.palette)),
  ];

  /// A rider's picture under [theme]'s dash or lock, on [side]'s palettes:
  /// the scrims to draw with it, or why it may not be used.
  Future<({String? refusal, Map<String, double> scrims})> _judgeOwn(
    DashSkin theme,
    String part,
    PackPicture picture,
    String side,
    double extra,
  ) async {
    final palettes = _sideOf(theme, side);
    if (palettes.isEmpty) {
      return (
        refusal: '${theme.name} has no $side palette.',
        scrims: const <String, double>{},
      );
    }
    if (part == 'dash' &&
        theme is PackTheme &&
        theme.layout != null &&
        !theme.systemClassic) {
      return _ownUnderLayout(theme, palettes, picture, extra);
    }
    final regions = part == 'dash'
        ? [
            for (final r in theme.groundRegions)
              CoreRegion(r.id, r.rect, r.kind.name, inks: r.inks, ring: r.ring),
          ]
        : PackCore.lockRegionsFor(
            theme.host.lock.layout.name,
            faceLeft: theme.host.lock.faceLeft,
          );
    final r = await Isolate.run(
      () => checkGroundUnder(
        regions,
        palettes,
        picture,
        where: 'picture',
        extra: extra,
      ),
    );
    return (
      refusal: r.refusals.firstOrNull?.message,
      scrims: r.refusals.isEmpty ? r.scrims : const <String, double>{},
    );
  }

  /// A rider's picture under a layout pack's dash, held to its elements as a
  /// picture the pack brought would be: the scrims by element path, with
  /// the rider's [extra]; or the first refusal.
  Future<({String? refusal, Map<String, double> scrims})> _ownUnderLayout(
    PackTheme theme,
    List<PackPalette> palettes,
    PackPicture picture,
    double extra,
  ) async {
    final pack = theme.layout!;
    final store = ref.read(packStoreProvider);
    final entry = store
        ?.index()
        .where((p) => p.storedId == theme.id)
        .firstOrNull;
    final files = entry == null ? null : store!.read(entry);
    if (files == null) {
      return (
        refusal: 'its theme\'s files changed on the scooter.',
        scrims: const <String, double>{},
      );
    }
    final pictures = await _storedPictures(pack, files.pngPaths);
    if (pictures == null) {
      return (
        refusal: 'its theme\'s picture could not be read.',
        scrims: const <String, double>{},
      );
    }
    const own = '-own-';
    final under = Pack(
      format: pack.format,
      id: pack.id,
      version: pack.version,
      name: pack.name,
      blurb: pack.blurb,
      credits: pack.credits,
      minOpenDash: pack.minOpenDash,
      appearance: pack.appearance,
      family: pack.family,
      baseable: pack.baseable,
      ownPicture: pack.ownPicture,
      // The pack's own, with its colours of its own, on the picture's side.
      palettes: [
        for (final p in pack.palettes)
          if (palettes.any((x) => x.id == p.id)) p,
      ],
      assets: pack.assets,
      backgrounds: const [
        PackBackground(own, '', PackImage(own), PackImage(own)),
      ],
      host: pack.host,
      dash: pack.dash,
      charging: null,
      lock: null,
      preview: pack.preview,
    );
    final checked = await checkPackOffThread(under, {
      ...pictures,
      own: picture,
    });
    if (checked.refusals.isNotEmpty) {
      return (
        refusal: checked.refusals.first.message,
        scrims: const <String, double>{},
      );
    }
    return (
      refusal: null,
      scrims: {
        for (final MapEntry(:key, :value) in checked.scrims.entries)
          key: (value + extra).clamp(0.0, 1.0),
      },
    );
  }

  Future<void> _own(Directory dir, File pendingFile) async {
    final raw = _take(pendingFile, _pendingMax);
    final request = _requestFrom(raw);
    final pending = raw == null ? null : readOwnPicturePending(raw);
    final folder = Directory('${dir.path}/own-picture');
    if (pending == null) {
      _clear(folder);
      if (request != null) {
        await _publishReceipt(
          dir,
          request: request,
          kind: 'picture',
          items: const [],
          error: 'What the phone sent could not be read.',
        );
      }
      return _refuse('Your picture', 'what the phone sent could not be read.');
    }
    final theme = themeById(pending.theme);
    if (theme.id != pending.theme || !theme.ownPicture) {
      _clear(folder);
      final reason =
          '${theme.id == pending.theme ? theme.name : 'That theme'} takes no picture of yours.';
      if (pending.request case final request?) {
        await _publishReceipt(
          dir,
          request: request,
          kind: 'picture',
          items: const [],
          error: reason,
        );
      }
      return _refuse('Your picture', reason);
    }
    final items = <Map<String, Object?>>[];
    for (final part in pending.remove) {
      removeOwnPicture(
        theme.id,
        part,
        why: 'companion_restore',
        preserve: true,
      );
      items.add({'part': part, 'accepted': true});
    }
    if (pending.dash == null && pending.lock == null) {
      _clear(folder);
      if (pending.request case final request?) {
        await _publishReceipt(
          dir,
          request: request,
          kind: 'picture',
          items: items,
        );
      }
      return;
    }
    final store = ref.read(packStoreProvider);
    if (store == null) {
      _clear(folder);
      if (pending.request case final request?) {
        await _publishReceipt(
          dir,
          request: request,
          kind: 'picture',
          items: const [],
          error: 'OpenDash could not store your picture.',
        );
      }
      return;
    }
    final grounds = {...ThemeChoice.groundsFor(theme.id)};
    if (_sideOf(theme, pending.side).isEmpty) {
      _clear(folder);
      final reason = '${theme.name} has no ${pending.side} palette.';
      if (pending.request case final request?) {
        await _publishReceipt(
          dir,
          request: request,
          kind: 'picture',
          items: const [],
          error: reason,
        );
      }
      return _refuse('Your picture', reason);
    }
    final build = BuildInfo.number ?? 0;
    void refusePicture(String part, String reason, {PackRule? rule}) {
      _refuse(
        'Your picture',
        reason,
        rule: rule,
        onRefused: (message) {
          items.add({'part': part, 'accepted': false, 'reason': message});
        },
      );
    }

    for (final (part, sha) in [
      ('dash', pending.dash),
      ('lock', pending.lock),
    ]) {
      if (sha == null) continue;
      final bytes = _takeBytes(File('${folder.path}/$sha.img'), _pictureMax);
      if (bytes == null || await _shaOf(bytes) != sha) {
        refusePicture(part, 'the file did not arrive whole.');
        continue;
      }
      final coded = await ref
          .read(pictureCodecProvider)
          .recode(bytes, limit: PictureCodec.photoLimit);
      if (!ref.mounted) return;
      if (coded == null) {
        refusePicture(part, 'it could not be read.');
        continue;
      }
      final judged = await _judgeOwn(
        theme,
        part,
        coded.rgba,
        pending.side,
        pending.extra,
      );
      if (!ref.mounted) return;
      if (judged.refusal != null) {
        refusePicture(part, judged.refusal!, rule: PackRule.picture);
        continue;
      }
      final pngSha = await _shaOf(coded.png);
      final safe = theme.id.replaceAll(RegExp(r'[^a-z0-9-]'), '_');
      final file = File(
        '${store.root.path}/own/$safe-$part-${pngSha.substring(0, 12)}.png',
      );
      try {
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(coded.png);
      } on FileSystemException {
        refusePicture(part, 'it could not be written.');
        continue;
      }
      final before = grounds[part];
      if (before is Map &&
          before['file'] is String &&
          before['file'] != file.path) {
        _delete(File(before['file'] as String));
      }
      // The hash, in prefs: a file put in its place by another hand is not drawn.
      grounds[part] = {
        'file': file.path,
        'sha': pngSha,
        'scrims': judged.scrims,
        'side': pending.side,
        'extra': pending.extra,
        'build': build,
        'under': _under(theme),
      };
      logEvent('theme', 'own_picture', {
        'theme': theme.id.startsWith('pack:') ? 'pack' : theme.id,
        'part': part,
      });
      items.add({'part': part, 'accepted': true});
    }
    _clear(folder);
    ThemeChoice.setGroundsFor(theme.id, grounds);
    ref.read(groundsRevisionProvider.notifier).bump();
    if (pending.request case final request?) {
      await _publishReceipt(
        dir,
        request: request,
        kind: 'picture',
        items: items,
      );
    }
  }

  Future<void> _ratingPair(Directory dir, File pendingFile) async {
    final raw = _take(pendingFile, _pendingMax);
    final pending = raw == null ? null : readThemeRatingPairPending(raw);
    if (pending == null) return;
    // This install's own id stays its own; what it voted as before waits
    // to be merged, and only the phone that derived this pair's id (v 2)
    // is told which ids those are, to merge them while it is online.
    final waiting = await RaterIds.takePair(pending.voter);
    final result = File('${dir.path}/theme-rating-pair-result.json');
    final part = File('${result.path}.part');
    try {
      await part.writeAsString(
        jsonEncode({
          'v': 1,
          'request': pending.request,
          'paired': true,
          if (pending.v == 2) 'merge': waiting,
        }),
      );
      await part.rename(result.path);
      logEvent('theme', 'rating_pair', {'v': pending.v, 'merge': waiting.length});
    } on FileSystemException {
      logEvent('theme', 'rating_pair_receipt_failed', {});
    }
  }
}

/// [checkPackFully] off the UI thread. Text can only be measured on it (the
/// bundled faces are loaded there), so the pack is first walked here with
/// one-pixel pictures, which costs nothing, to measure every text it asks
/// about; the walk over the real pictures then runs in an isolate with
/// those measures. A text not measured here counts as not fitting.
Future<({List<PackRefusal> refusals, Map<String, double> scrims})>
checkPackOffThread(Pack pack, Map<String, PackPicture> pictures) async {
  final sizes = <String, Size>{};
  final dot = Uint8List.fromList(const [0, 0, 0, 255]);
  checkPackFully(
    pack,
    pictures: {for (final k in pictures.keys) k: PackPicture(1, 1, dot)},
    measure:
        (
          text, {
          required family,
          required size,
          required weight,
          required tabular,
          spacing = 0,
          height,
        }) {
          return sizes[_measureKey(
            text,
            family,
            size,
            weight,
            tabular,
            spacing,
            height,
          )] = painterMeasure(
            text,
            family: family,
            size: size,
            weight: weight,
            tabular: tabular,
            spacing: spacing,
            height: height,
          );
        },
  );
  return Isolate.run(
    () => checkPackFully(
      pack,
      pictures: pictures,
      measure:
          (
            text, {
            required family,
            required size,
            required weight,
            required tabular,
            spacing = 0,
            height,
          }) =>
              sizes[_measureKey(
                text,
                family,
                size,
                weight,
                tabular,
                spacing,
                height,
              )] ??
              Size.infinite,
    ),
  );
}

String _measureKey(
  String text,
  String family,
  double size,
  int weight,
  bool tabular,
  double spacing,
  double? height,
) => '$family|$size|$weight|$tabular|$spacing|$height|$text';

/// [judgePictures] off the UI thread ([checkPackOffThread]).
Future<({PackRefusal? refusal, Map<String, double> scrims})>
judgePicturesOffThread(Pack pack, Map<String, PackPicture> pictures) async =>
    _judged(await checkPackOffThread(pack, pictures));

/// [pack] judged with its pictures as OpenDash decoded them: the first
/// refusal, or the scrims to store (`classic.<region>`, `lock.<region>`).
/// On the calling thread: a start-up or a test's; an install uses
/// [judgePicturesOffThread].
({PackRefusal? refusal, Map<String, double> scrims}) judgePictures(
  Pack pack,
  Map<String, PackPicture> pictures,
) => _judged(checkPackFully(pack, pictures: pictures));

({PackRefusal? refusal, Map<String, double> scrims}) _judged(
  ({List<PackRefusal> refusals, Map<String, double> scrims}) checked,
) => checked.refusals.isNotEmpty
    ? (refusal: checked.refusals.first, scrims: const {})
    : (refusal: null, scrims: checked.scrims);

/// The version of each theme the rider made on a phone (`local` space) that
/// is here, installed or waiting for Keep: the companion sends the next one
/// above it (`accepts.json`).
Map<String, int> localPackVersions(PackStore? store) {
  if (store == null) return const {};
  const prefix = 'pack:local/';
  final out = <String, int>{};
  for (final p in [...store.index(), ?store.staged()]) {
    if (!p.storedId.startsWith(prefix)) continue;
    final id = p.storedId.substring(prefix.length);
    if ((out[id] ?? 0) < p.version) out[id] = p.version;
  }
  return out;
}
