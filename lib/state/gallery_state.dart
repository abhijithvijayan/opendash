import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/catalog_format.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/build_info.dart';
import '../services/platform_provider.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import '../theme_pack/gallery_index.dart';
import '../theme_pack/core_data.dart';
import '../themes/registry.dart';
import 'ota_state.dart' show betaChannelProvider;
import 'catalog_state.dart';
import 'pack_inbox.dart';
import 'pack_registry.dart';
import 'pack_store.dart';
import 'prompt_turn.dart';
import 'riding_lockout.dart';
import 'settings_state.dart';
import 'theme_states.dart';
import 'theme_trial.dart';
import 'official_build.dart';
import 'theme_choice.dart';
import 'toast_state.dart';
import 'whats_new.dart';

/// Where the gallery's signed index is published (`index.json`, with
/// `index.json.sig` beside it). A fork sets its own; an empty one turns More
/// themes off.
const kGalleryUrl = String.fromEnvironment(
  'GALLERY_URL',
  defaultValue:
      'https://abhijithvijayan.github.io/opendash-themes/themes/v1/index.json',
);

/// The Ed25519 public key the gallery's index must be signed with, as
/// base64 of its 32 raw bytes. The private half signs in the themes repo's
/// publish workflow, which checks it against this value (its
/// GALLERY_PUBLIC_KEY). A fork sets its own.
const kGalleryKey = String.fromEnvironment(
  'GALLERY_KEY',
  defaultValue: 'T9OCKOx82z9bl87vwpSic6yQPlp8OdBWdaZzHdX2ZUU=',
);

/// A publisher's space: the first 16 hex of the SHA-256 of its raw public
/// key, as the companion works it out. A space that no key can have when
/// [key] is empty or not a key, so nothing is ever proven against it.
String gallerySpaceOf(String key) {
  try {
    final raw = base64.decode(key.trim());
    if (raw.length == 32) return sha256Hex(raw).substring(0, 16);
  } on FormatException {
    // Below.
  }
  return '0000000000000000';
}

/// The gallery's space, from the key built in.
final String galleryPackSpace = gallerySpaceOf(kGalleryKey);

/// The gallery's address and key; tests override it.
final galleryConfigProvider = Provider<({String url, String key})>(
  (_) => (url: kGalleryUrl, key: kGalleryKey),
);

/// Where the gallery's index is asked for, in order: [url], then each update
/// source that is a mirror (its base ends in `/gh`), which serves the same
/// signed tree at `/themes/v1/`. The signature is what makes any of them
/// safe, as for the catalogue ([catalogSources]).
List<UpdateSource> gallerySources(
  String url,
  List<UpdateSource>? named,
  List<UpdateSource> builtIn,
) {
  final out = <UpdateSource>[if (url.isNotEmpty) UpdateSource(url)];
  for (final s in [...builtIn, ...?named]) {
    final base = s.url.replaceFirst(RegExp(r'/+$'), '');
    if (!base.endsWith('/gh')) continue;
    final at = '${base.substring(0, base.length - 3)}/themes/v1/index.json';
    if (out.every((o) => o.url != at)) {
      out.add(UpdateSource(at, certSha256: s.certSha256));
    }
  }
  return out;
}

/// What More themes shows.
class GalleryView {
  const GalleryView({
    this.index,
    this.looking = false,
    this.failed = false,
    this.getting = const {},
  });

  /// The last index OpenDash verified (fetched, or kept from a fetch).
  final GalleryIndex? index;

  /// A look is in progress.
  final bool looking;

  /// The last look got nothing it could use.
  final bool failed;

  /// Pack ids being fetched or installed now.
  final Set<String> getting;

  GalleryView copyWith({
    GalleryIndex? index,
    bool? looking,
    bool? failed,
    Set<String>? getting,
  }) => GalleryView(
    index: index ?? this.index,
    looking: looking ?? this.looking,
    failed: failed ?? this.failed,
    getting: getting ?? this.getting,
  );
}

final galleryProvider = NotifierProvider<GalleryNotifier, GalleryView>(
  GalleryNotifier.new,
);

/// Keeps the gallery's index: the copy kept from the last fetch if it still
/// verifies, then whatever the gallery's hosts serve, checked again every
/// [refreshEvery], when Wi-Fi joins, when More themes is opened, and once
/// more [retryAfter] a look that got nothing (the catalogue's rules). An
/// index is taken only if it verifies against the built-in key and its
/// `issued` is not below the kept one's. The kept copy is two files under
/// the themes folder, written only when the bytes change.
class GalleryNotifier extends Notifier<GalleryView> {
  static const refreshEvery = Duration(hours: 6);
  /// After a look nothing answered: sooner at first (a start comes before
  /// the network does), then further apart, then the next [refreshEvery].
  static const retryAfter = [Duration(minutes: 1), Duration(minutes: 5), Duration(minutes: 15)];
  static const wifiSettle = Duration(seconds: 30);

  /// More themes asks again on opening when the last look is older.
  static const lookOnOpenAfter = Duration(minutes: 15);

  Timer? _timer, _retry, _wifi;
  bool _busy = false;
  bool _restoring = false;

  /// Since the last look; not the wall clock, which cannot be trusted.
  final _sinceLook = Stopwatch();

  /// Where the index in use was fetched from: its entries' paths are
  /// relative to it, and every gallery host serves the same tree.
  String? _from;

  /// Previews fetched this run, by `<id>-<version>`; in memory only.
  final _previews = <String, Uint8List?>{};
  static const _previewsKept = 24;

  bool get configured {
    final c = ref.read(galleryConfigProvider);
    return c.url.isNotEmpty && c.key.isNotEmpty;
  }

  @override
  GalleryView build() {
    ref.onDispose(() {
      _timer?.cancel();
      _retry?.cancel();
      _wifi?.cancel();
    });
    if (!configured) return const GalleryView();
    _timer = Timer.periodic(refreshEvery, (_) => refresh());
    ref.listen(vehicleProvider.select((v) => v.wifiConnected), (was, now) {
      if (was == false && now) {
        _wifi?.cancel();
        _wifi = Timer(wifiSettle, refresh);
      }
    });
    // Mobile data coming up after a look that failed (a start before the
    // modem had a network): asked again once the link has had time to
    // connect, not at the next retry.
    ref.listen(vehicleProvider.select((v) => v.mobileValidated), (was, now) {
      if (was == false && now && state.failed) {
        _wifi?.cancel();
        _wifi = Timer(wifiSettle, refresh);
      }
    });
    ref.listen(vehicleProvider.select((v) => (v.provenStopped, v.locked)), (
      _,
      now,
    ) {
      if (now.$1 && !now.$2 && !ref.read(ridingLockoutProvider)) {
        _restoreSelectedFromCurrentIndex();
      }
    });
    ref.listen(ridingLockoutProvider, (_, moving) {
      if (!moving &&
          ref.read(vehicleProvider).provenStopped &&
          !ref.read(vehicleProvider).locked) {
        _restoreSelectedFromCurrentIndex();
      }
    });
    _started = Future.microtask(_start);
    return const GalleryView();
  }

  Future<void>? _started;

  /// The first look (the kept copy, then a fetch), for tests.
  Future<void> get started => _started ?? Future.value();

  Future<void> _start() async {
    if (!ref.mounted) return;
    final kept = await _kept();
    if (!ref.mounted) return;
    if (kept != null) _use(kept, announce: false);
    await refresh();
  }

  Directory? get _dir {
    final d = ref.read(platformServiceProvider).internalFilesDir();
    return d == null ? null : Directory('$d/themes/gallery');
  }

  /// The kept index, if it still verifies.
  Future<GalleryIndex?> _kept() async {
    final dir = _dir;
    if (dir == null) return null;
    try {
      final f = File('${dir.path}/index.json'),
          s = File('${dir.path}/index.json.sig');
      if (!f.existsSync() || !s.existsSync()) return null;
      if (f.lengthSync() > galleryIndexMaxBytes ||
          s.lengthSync() > gallerySigMaxBytes) {
        return null;
      }
      final bytes = f.readAsBytesSync();
      if (!await verifyCatalog(
        bytes,
        s.readAsStringSync(),
        ref.read(galleryConfigProvider).key,
      )) {
        return null;
      }
      final index = parseGalleryIndex(bytes);
      // The folder is one adb can write: an older index put back there is not taken.
      return index == null || index.issued < _floor ? null : index;
    } on FileSystemException {
      return null;
    }
  }

  void _keep(Uint8List bytes, String sig) {
    final dir = _dir;
    if (dir == null) return;
    try {
      final f = File('${dir.path}/index.json');
      // Written once per change: a look that brings the same bytes writes nothing.
      if (f.existsSync() && sha256Hex(f.readAsBytesSync()) == sha256Hex(bytes)) {
        return;
      }
      dir.createSync(recursive: true);
      File('${dir.path}/index.json.tmp').writeAsBytesSync(bytes);
      File('${dir.path}/index.json.sig').writeAsStringSync(sig);
      File('${dir.path}/index.json.tmp').renameSync(f.path);
    } on FileSystemException {
      // Kept in memory for this run; fetched again next start.
    }
  }

  /// The hashes of the index in use: a pack whose hash is here is the
  /// gallery's.
  bool proven(String sha256) => state.index?.hashes.contains(sha256) ?? false;

  /// The highest `issued` ever verified here, kept in prefs.
  int get _floor => PrefsService.getInt(PrefsKeys.galleryIssued, 0);

  /// A gallery index the companion handed over with its packs. The hashes it
  /// lists when it verifies and is no older than the newest index seen
  /// here, else none: an old index replayed would prove a pack the gallery
  /// has since dropped. One newer than the kept index is kept as if fetched.
  Future<Set<String>> handOver(Uint8List? bytes, Uint8List? sig) async {
    if (bytes == null || sig == null || !configured) return const {};
    // The kept copy first, so this one is weighed against it.
    await started;
    if (!ref.mounted) return const {};
    final String sigText;
    try {
      sigText = utf8.decode(sig);
    } on FormatException {
      return const {};
    }
    if (!await verifyCatalog(
      bytes,
      sigText,
      ref.read(galleryConfigProvider).key,
    )) {
      logEvent('gallery', 'rejected', {
        'reason': 'signature',
        'from': 'companion',
      });
      return const {};
    }
    final index = parseGalleryIndex(bytes);
    if (index == null || !ref.mounted) return const {};
    final held = math.max(state.index?.issued ?? 0, _floor);
    if (index.issued < held) {
      logEvent('gallery', 'rejected', {
        'reason': 'older',
        'issued': index.issued,
        'from': 'companion',
      });
      return const {};
    }
    if (index.issued > (state.index?.issued ?? -1)) {
      _keep(bytes, sigText);
      _use(index, announce: true);
      logEvent('gallery', 'loaded', {
        'issued': index.issued,
        'from': 'companion',
      });
    }
    return index.hashes;
  }

  /// Asks again when the last look is older than [lookOnOpenAfter].
  void opened() {
    if (!configured) return;
    if (!_sinceLook.isRunning || _sinceLook.elapsed > lookOnOpenAfter) {
      refresh();
    }
  }

  Future<void> refresh() => _look(retry: 0);

  Future<void> _look({required int retry}) async {
    if (!configured || _busy) return;
    // An unofficial build does not ask OpenDash's gallery.
    if (await catalogWithheld(ref) || !ref.mounted || _busy) return;
    _busy = true;
    _retry?.cancel();
    state = state.copyWith(looking: true);
    try {
      final again = await _refresh();
      _sinceLook
        ..reset()
        ..start();
      if (!ref.mounted) return;
      state = state.copyWith(looking: false, failed: again);
      if (!again) _restoreSelectedFromCurrentIndex();
      if (again && retry < retryAfter.length) {
        _retry = Timer(retryAfter[retry], () => _look(retry: retry + 1));
      }
    } finally {
      _busy = false;
    }
  }

  List<UpdateSource> get _sources => gallerySources(
    ref.read(galleryConfigProvider).url,
    _catalogSources(),
    ref.read(builtInUpdateSourcesProvider),
  );

  /// The catalogue's sources, once it has one: the gallery may look before
  /// the catalogue has read its bundled copy, and then asks its own address.
  List<UpdateSource>? _catalogSources() {
    try {
      ref.read(catalogProvider);
      return ref.read(catalogProvider.notifier).updateSources;
    } catch (_) {
      return null;
    }
  }

  /// One look; true when it got nothing it could use.
  Future<bool> _refresh() async {
    final key = ref.read(galleryConfigProvider).key;
    String reason = 'unreachable';
    for (final (i, source) in _sources.indexed) {
      final file = await _text(source.url, source.certSha256);
      if (!ref.mounted) return false;
      final body = file.body;
      if (file.status != 200 || body == null) continue;
      final sig = await _text('${source.url}.sig', source.certSha256);
      if (!ref.mounted) return false;
      if (sig.status != 200 || sig.body == null) continue;
      final bytes = Uint8List.fromList(utf8.encode(body));
      final index = parseGalleryIndex(bytes);
      if (index == null) {
        reason = 'parse';
        continue;
      }
      if (!await verifyCatalog(bytes, sig.body!, key)) {
        reason = 'signature';
        continue;
      }
      if (!ref.mounted) return false;
      final held = math.max(state.index?.issued ?? -1, _floor);
      if (index.issued < held) {
        logEvent('gallery', 'rejected', {
          'reason': 'older',
          'issued': index.issued,
          if (i > 0) 'source': i,
        });
        return false;
      }
      _from = source.url;
      _keep(bytes, sig.body!);
      if (index.issued > held || state.index == null) {
        _use(index, announce: true);
        logEvent('gallery', 'loaded', {
          'issued': index.issued,
          'packs': index.packs.length,
          if (index.skipped > 0) 'skipped': index.skipped,
          if (i > 0) 'source': i,
        });
      }
      return false;
    }
    logEvent('gallery', 'rejected', {'reason': reason});
    return true;
  }

  Future<({int status, String? body})> _text(String url, String? cert) async {
    try {
      final r = await ref
          .read(platformServiceProvider)
          .fetchText(url, cert: cert);
      final body = r.body;
      if (body != null && body.length > galleryIndexMaxBytes) {
        return (status: 0, body: null);
      }
      return (status: r.status, body: body);
    } catch (_) {
      return (status: 0, body: null);
    }
  }

  void _use(GalleryIndex index, {required bool announce}) {
    if (index.issued > _floor) {
      PrefsService.setInt(PrefsKeys.galleryIssued, index.issued);
    }
    state = state.copyWith(index: index);
    if (announce) ref.read(galleryOfferProvider.notifier).told(index);
    unawaited(_restoreSelectedTheme(index));
  }

  void _restoreSelectedFromCurrentIndex() {
    final index = state.index;
    if (index != null) unawaited(_restoreSelectedTheme(index));
  }

  /// Recover a selected gallery theme if an update could not migrate its
  /// local copy. Keep its choice and palette preferences while offline; once
  /// fetched, install without a trial.
  Future<void> _restoreSelectedTheme(GalleryIndex index) async {
    if (_restoring || !ref.mounted) return;
    final id = ThemeChoice.load().theme;
    if (!PackCore.galleryIds.contains(id) || themeById(id).id == id) return;
    final existing =
        (ref.read(packStoreProvider)?.index() ?? const <StoredPack>[])
            .where((p) => p.storedId == id)
            .firstOrNull;
    if (existing != null) return; // Includes packs deliberately set aside.
    final entry = index.byId(id);
    if (entry == null ||
        _tooNew(entry) ||
        !ref.read(vehicleProvider).provenStopped ||
        ref.read(vehicleProvider).locked ||
        ref.read(ridingLockoutProvider)) {
      return;
    }
    _restoring = true;
    try {
      Uint8List? bytes;
      for (final host in _hostsFor(entry.url)) {
        final got = await _bytes(host, entry.bytes);
        if (!ref.mounted) return;
        if (got != null &&
            got.length == entry.bytes &&
            await _hashOffThread(got) == entry.sha256) {
          bytes = got;
          break;
        }
      }
      if (!ref.mounted) return;
      if (bytes == null) {
        logEvent('gallery', 'theme_restore_failed', {
          'id': id,
          'reason': 'fetch',
        });
        return;
      }
      final got = await ref
          .read(packInboxProvider.notifier)
          .installBytes(
            bytes,
            space: galleryPackSpace,
            sourceName: 'Gallery',
            gallery: true,
            silent: true,
            hashed: (sha: entry.sha256, ms: 0),
          );
      if (!ref.mounted || got == null) return;
      ref.read(installedThemesProvider.notifier).changed();
      logEvent('gallery', 'theme_restored', {
        'id': id,
        'version': entry.version,
      });
    } finally {
      _restoring = false;
    }
  }

  bool _tooNew(GalleryEntry entry) =>
      entry.minOpenDash > (BuildInfo.number ?? 0);

  /// The entries the scooter offers: the gallery's own copies only (a path
  /// under the index, never an address elsewhere), and not a theme the app
  /// already has, except an official gallery theme's newer version.
  /// A beta entry only to a rider on the beta channel; one they already
  /// have stays theirs if they leave it.
  List<GalleryEntry> get offered {
    final beta = ref.read(betaChannelProvider);
    final store = ref.read(packStoreProvider);
    return [
      for (final e in state.index?.packs ?? const <GalleryEntry>[])
        if (!e.url.startsWith('https://') &&
            galleryOffers(e, store) &&
            (beta || !e.beta))
          e,
    ];
  }

  /// The installed version of an official gallery theme, if one is kept.
  int? galleryThemeVersion(GalleryEntry e) =>
      PackRegistry.isGalleryThemeId(e.id) ? installed(e)?.version : null;

  /// Each host's address for [path] (relative to the index), the one the
  /// index came from first.
  List<UpdateSource> _hostsFor(String path) {
    final sources = _sources;
    final from = sources.where((s) => s.url == _from).toList();
    return [
      for (final s in [...from, ...sources.where((s) => s.url != _from)])
        UpdateSource(galleryResolve(s.url, path), certSha256: s.certSha256),
    ];
  }

  Future<bool> _linkCarrying() async {
    try {
      return await ref.read(platformServiceProvider).linkCarrying();
    } catch (_) {
      return false;
    }
  }

  /// [e]'s preview, kept for the run once fetched and only shown when its
  /// bytes match the index; null when there is none or it cannot be had.
  /// One that could not be had is asked for again the next time it is
  /// shown: kept as "none", a gallery opened on a weak link stayed without
  /// pictures until OpenDash restarted (the owner, 2026-12-21).
  Future<Uint8List?> preview(GalleryEntry e) async {
    final key = '${e.id}-${e.version}';
    if (_previews.containsKey(key)) return _previews[key];
    final path = e.preview, sha = e.previewSha256;
    Uint8List? got;
    if (path != null && sha != null && !path.startsWith('https://')) {
      for (final host in _hostsFor(path)) {
        final r = await _bytes(host, galleryPreviewMaxBytes);
        if (r != null && sha256Hex(r) == sha && _isSmallPng(r)) {
          got = r;
          break;
        }
      }
    }
    if (got == null && path != null) return null;
    if (_previews.length >= _previewsKept) {
      _previews.remove(_previews.keys.first);
    }
    _previews[key] = got;
    return got;
  }

  /// A PNG of at most 800x480, read from its header before anything decodes it.
  static bool _isSmallPng(Uint8List b) {
    const magic = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    if (b.length < 24) return false;
    for (var i = 0; i < 8; i++) {
      if (b[i] != magic[i]) return false;
    }
    final d = ByteData.sublistView(b);
    final w = d.getUint32(16), h = d.getUint32(20);
    return w > 0 && h > 0 && w <= 800 && h <= 480;
  }

  Future<Uint8List?> _bytes(UpdateSource host, int max) async {
    try {
      final r = await ref
          .read(platformServiceProvider)
          .fetchBytes(host.url, max: max, cert: host.certSha256);
      return r.status == 200 ? r.body : null;
    } catch (_) {
      return null;
    }
  }

  /// The installed copy of [e], if any (by the gallery's space and its id,
  /// or an official gallery theme's public id). One set aside is not: Get puts the
  /// listed version in its place.
  StoredPack? installed(GalleryEntry e) {
    final id = PackRegistry.isGalleryThemeId(e.id)
        ? e.id
        : 'pack:$galleryPackSpace/${e.id}';
    return ref
        .read(packStoreProvider)
        ?.index()
        .where((p) => p.storedId == id && !p.setAside)
        .firstOrNull;
  }

  /// Get, or Update for an installed older version: fetched from the
  /// gallery's hosts, held to the index's size and hash, then the inbox's
  /// install path (check, re-encode, store) and a trial. An update of the
  /// theme the rider keeps is staged: tried, and kept only on Keep.
  String? _lastAsked;

  Future<void> get(GalleryEntry e) async {
    if (state.getting.contains(e.id) || !offered.contains(e)) return;
    if (ref.read(catalogWithheldProvider)) {
      logEvent('gallery', 'get_refused', {'id': e.id, 'reason': 'unofficial'});
      return;
    }
    final v = ref.read(vehicleProvider);
    if (ref.read(ridingLockoutProvider) || v.locked || !v.provenStopped) {
      ref.read(toastProvider.notifier).show('Stop to get a theme');
      return;
    }
    if (e.minOpenDash > (BuildInfo.number ?? 0)) {
      ref.read(toastProvider.notifier).show('${e.name} needs a newer OpenDash');
      return;
    }
    // Over the scooter's bare mobile data the gallery's host stalls; the
    // update link carries it.
    if (!(v.wifiConnected && v.wifiValidated) && !await _linkCarrying()) {
      ref.read(toastProvider.notifier).show('Connect to Wi-Fi to download themes');
      return;
    }
    if (!ref.mounted || state.getting.contains(e.id)) return;
    state = state.copyWith(getting: {...state.getting, e.id});
    // Of several asked for together, the one asked for last is the one
    // tried: each used to start its own trial as it arrived, the second
    // taking the first off screen inside a second (the owner's log,
    // 2026-12-22).
    _lastAsked = e.id;
    final checking = ref.read(galleryCheckingProvider.notifier);
    // How much of it has come, for the card: a few megabytes took minutes
    // on mobile data behind a bare "Getting…" (the owner, 2026-12-22).
    final progress = ref.read(galleryProgressProvider.notifier);
    final platform = ref.read(platformServiceProvider);
    String? fetching;
    final tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final url = fetching;
      if (url == null || e.bytes <= 0) return;
      try {
        progress.set(e.id, platform.downloadProgress(url) / e.bytes);
      } catch (_) {}
    });
    try {
      Uint8List? bytes;
      var hashMs = 0;
      for (final host in _hostsFor(e.url)) {
        fetching = host.url;
        progress.set(e.id, 0);
        final r = await _bytes(host, e.bytes);
        if (!ref.mounted) return;
        if (r == null || r.length != e.bytes) continue;
        // From here the card says Checking: the bytes are in, and what is
        // left (their hash, OpenDash's check, the pictures) is not a download.
        fetching = null;
        progress.clear(e.id);
        checking.set(e.id, true);
        final hashing = Stopwatch()..start();
        final sha = await _hashOffThread(r);
        hashMs = hashing.elapsedMilliseconds;
        if (!ref.mounted) return;
        if (sha == e.sha256) {
          bytes = r;
          break;
        }
        checking.set(e.id, false);
      }
      if (bytes == null) {
        logEvent('gallery', 'get_failed', {'id': e.id, 'version': e.version});
        ref
            .read(toastProvider.notifier)
            .show('${e.name} could not be fetched. Try again later.');
        return;
      }
      // An update of an installed pack is never put in its place here,
      // whoever keeps it: it is tried beside it, and kept only on Keep.
      final inbox = ref.read(packInboxProvider.notifier);
      final got = await inbox.installBytes(
        bytes,
        space: galleryPackSpace,
        sourceName: 'Gallery',
        gallery: true,
        hashed: (sha: e.sha256, ms: hashMs),
        // The pictures are most of the check: the card counts them, the
        // last share kept for what follows them.
        onPicture: (done, of) => progress.set(e.id, done / (of + 1)),
      );
      if (!ref.mounted || got == null) return;
      logEvent('gallery', got.staged ? 'updated' : 'got', {
        'id': e.id,
        'version': e.version,
        if (got.staged) 'trial': true,
      });
      ref.read(installedThemesProvider.notifier).changed();
      if (got.staged) {
        inbox.tryUpdate(got.id, got.name, source: 'gallery');
      } else if (_lastAsked == e.id && ref.read(themeTrialProvider) == null) {
        ref.read(themeTrialProvider.notifier).start(got.id, source: 'gallery');
      } else {
        logEvent('gallery', 'trial_skipped', {'id': e.id, 'reason': _lastAsked == e.id ? 'trial_running' : 'another_asked_later'});
      }
    } finally {
      tick.cancel();
      if (ref.mounted) {
        progress.clear(e.id);
        checking.set(e.id, false);
        state = state.copyWith(getting: {...state.getting}..remove(e.id));
      }
    }
  }
}

/// The gallery themes first seen here within [GalleryNew.shownFor]: their
/// cards say NEW (owner, 2026-12-22). Nothing by a clock that cannot be
/// trusted.
final galleryNewProvider = Provider<Set<String>>((ref) {
  if (!TrustedClock.trusted) return const {};
  final now = TrustedClock.now().millisecondsSinceEpoch;
  return {
    for (final e in GalleryNew.read().entries)
      if (now >= e.value && now - e.value < GalleryNew.shownFor.inMilliseconds) e.key,
  };
});

abstract final class GalleryNew {
  static const shownFor = Duration(days: 7);

  static Map<String, int> read() {
    final out = <String, int>{};
    for (final s in PrefsService.getString(PrefsKeys.galleryNewAt, '').split(',')) {
      final i = s.lastIndexOf('@');
      final at = i > 0 ? int.tryParse(s.substring(i + 1)) : null;
      if (at != null) out[s.substring(0, i)] = at;
    }
    return out;
  }
}

/// How far each theme being fetched has come, 0 to 1, by its id.
final galleryProgressProvider = NotifierProvider<GalleryProgress, Map<String, double>>(GalleryProgress.new);

class GalleryProgress extends Notifier<Map<String, double>> {
  @override
  Map<String, double> build() => const {};

  void set(String id, double part) {
    final p = part.isFinite ? part.clamp(0.0, 1.0) : 0.0;
    if (state[id] != p) state = {...state, id: p};
  }

  void clear(String id) {
    if (state.containsKey(id)) state = {...state}..remove(id);
  }
}

/// [bytes]' SHA-256, found on another thread. A function of its own: a
/// closure written where it is used would take that scope with it, and what
/// is there (the platform, its streams) cannot be sent.
Future<String> _hashOffThread(Uint8List bytes) => Isolate.run(() => sha256Hex(bytes));

/// The themes whose bytes have arrived and are being checked and installed.
final galleryCheckingProvider = NotifierProvider<GalleryChecking, Set<String>>(GalleryChecking.new);

class GalleryChecking extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void set(String id, bool on) {
    if (state.contains(id) == on) return;
    state = on ? {...state, id} : ({...state}..remove(id));
  }
}

/// Whether the head unit has a way out now: a validated Wi-Fi or mobile
/// network. More themes is hidden without one.
final galleryReachableProvider = Provider<bool>((ref) {
  final v = ref.watch(
    vehicleProvider.select(
      (v) =>
          (wifi: v.wifiConnected && v.wifiValidated, mobile: v.mobileValidated),
    ),
  );
  return v.wifi || v.mobile;
});

/// Whether the gallery may offer [e] here: not a theme the app already
/// has, unless it is an official gallery theme with a newer version.
/// Classic never.
bool galleryOffers(GalleryEntry e, PackStore? store) {
  if (PackRegistry.isGalleryThemeId(e.id)) {
    final installed = store
        ?.index()
        .where((p) => p.storedId == e.id && !p.setAside)
        .firstOrNull;
    return installed == null || e.version > installed.version;
  }
  return !themeRegistry.any((t) => t.id == e.id);
}

/// For an installed gallery pack: the higher version the verified index has,
/// else null.
GalleryEntry? galleryUpdateFor(GalleryIndex? index, StoredPack p) {
  if (!p.gallery || index == null) return null;
  final id = p.storedId.substring(p.storedId.indexOf('/') + 1);
  final e = index.byId(id);
  return e != null && e.version > p.version ? e : null;
}

final galleryOfferProvider = NotifierProvider<GalleryOffer, List<String>>(
  GalleryOffer.new,
);

/// New gallery themes, said quietly: a dot on Settings → Display until More
/// themes is open, and once per batch one card at a calm stop, at most one
/// card in [every]. Nothing is decided by time while the clock is not
/// trusted. The state is the batch the card would tell of.
class GalleryOffer extends Notifier<List<String>> {
  static const every = Duration(days: 14);

  @override
  List<String> build() => _batch();

  static List<String> _batch() => PrefsService.getString(
    PrefsKeys.galleryBatch,
    '',
  ).split(',').where((s) => s.isNotEmpty).toList();

  /// A verified index: the ids not told of before join the batch and light
  /// the dot. An official gallery theme counts as new once per version
  /// (seen as `<id>@<version>`).
  void told(GalleryIndex index) {
    final seen = PrefsService.getString(
      PrefsKeys.gallerySeen,
      '',
    ).split(',').where((s) => s.isNotEmpty).toSet();
    final store = ref.read(packStoreProvider);
    String key(GalleryEntry e) =>
        PackRegistry.isGalleryThemeId(e.id) ? '${e.id}@${e.version}' : e.id;
    final news = [
      for (final e in index.packs)
        if (!seen.contains(key(e)) && galleryOffers(e, store)) e,
    ];
    final fresh = [for (final e in news) e.id];
    if (fresh.isEmpty) return;
    // Not the first index a scooter ever reads: every theme would be NEW.
    if (seen.isNotEmpty && TrustedClock.trusted) {
      final now = TrustedClock.now().millisecondsSinceEpoch;
      PrefsService.setString(
        PrefsKeys.galleryNewAt,
        [
          for (final e in GalleryNew.read().entries)
            if (!fresh.contains(e.key) && now - e.value < GalleryNew.shownFor.inMilliseconds) '${e.key}@${e.value}',
          for (final id in fresh) '$id@$now',
        ].join(','),
      );
      ref.invalidate(galleryNewProvider);
    }
    PrefsService.setString(
      PrefsKeys.gallerySeen,
      {...seen, for (final e in news) key(e)}.join(','),
    );
    final batch = {..._batch(), ...fresh}.toList();
    PrefsService.setString(PrefsKeys.galleryBatch, batch.join(','));
    PrefsService.setBool(PrefsKeys.galleryDot, true);
    ref.invalidate(galleryDotProvider);
    logEvent('gallery', 'new', {'count': fresh.length});
    state = batch;
  }

  /// The card's answer: the batch is told; the next card waits [every].
  void answered(String answer) {
    final batch = state;
    if (batch.isEmpty) return;
    PrefsService.setString(PrefsKeys.galleryBatch, '');
    PrefsService.setInt(
      PrefsKeys.galleryCardAt,
      TrustedClock.now().millisecondsSinceEpoch,
    );
    logEvent('gallery', 'offered', {'answer': answer, 'count': batch.length});
    state = const [];
  }

  void look() {
    answered('look');
    openThemeListAtGallery(ref);
  }

  void notNow() => answered('not_now');

  /// Whether a card may come up now, by the clock alone.
  static bool due() {
    if (!TrustedClock.trusted) return false;
    final at = PrefsService.getInt(PrefsKeys.galleryCardAt, 0);
    return at == 0 ||
        TrustedClock.now().millisecondsSinceEpoch - at >= every.inMilliseconds;
  }
}

/// The new gallery themes the card would tell of: still listed, not
/// installed. Empty when there is nothing to say.
final galleryOfferBatchProvider = Provider<List<String>>((ref) {
  final batch = ref.watch(galleryOfferProvider);
  final view = ref.watch(galleryProvider);
  final listed = {
    for (final e in ref.read(galleryProvider.notifier).offered) e.id,
  };
  final have = {for (final t in ref.watch(installedThemesProvider)) t.id};
  if (view.index == null) return const [];
  return [
    for (final id in batch)
      if (listed.contains(id) && !have.contains('pack:$galleryPackSpace/$id'))
        id,
  ];
});

/// The card would be up now: something new, a card due, a network to get
/// it over, the dash calm, no update notes unread.
final galleryOfferWantedProvider = Provider<List<String>?>((ref) {
  final batch = ref.watch(galleryOfferBatchProvider);
  if (batch.isEmpty ||
      ref.watch(catalogWithheldProvider) ||
      !GalleryOffer.due() ||
      !ref.watch(galleryReachableProvider)) {
    return null;
  }
  if (ref.watch(whatsNewPendingProvider) != null) return null;
  return ref.watch(homeCalmProvider) ? batch : null;
});

/// [galleryOfferWantedProvider] on its turn (`promptTurnProvider`).
final galleryOfferShownProvider = Provider<List<String>?>(
  (ref) => ref.watch(promptTurnProvider) == DashPrompt.galleryOffer
      ? ref.watch(galleryOfferWantedProvider)
      : null,
);

/// A dot on Settings → Display while gallery themes wait to be looked at.
final galleryDotProvider = NotifierProvider<GalleryDot, bool>(GalleryDot.new);

class GalleryDot extends Notifier<bool> {
  @override
  bool build() => PrefsService.getBool(PrefsKeys.galleryDot, false);

  void seen() {
    if (!state) return;
    PrefsService.setBool(PrefsKeys.galleryDot, false);
    state = false;
  }
}

/// Settings → Display, scrolled to More themes.
final galleryFocusProvider = NotifierProvider<GalleryFocus, bool>(
  GalleryFocus.new,
);

class GalleryFocus extends Notifier<bool> {
  @override
  bool build() => false;
  void request() => state = true;
  void done() => state = false;
}

void openThemeListAtGallery(Ref ref) {
  openThemeList(ref);
  // Refused (riding, locked): nothing is left asked for a later visit.
  if (ref.read(themeLibraryOpenProvider)) ref.read(galleryFocusProvider.notifier).request();
}

/// The id a staged update keeps under once kept, or null when [id] is not
/// a staged update's.
String? stagedUpdateOf(String id) => PackRegistry.stagedFor(id);
