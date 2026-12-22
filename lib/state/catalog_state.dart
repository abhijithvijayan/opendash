import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/dart.dart' show DartSha256;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../models/app_catalog.dart';
import '../models/catalog_format.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';
import '../services/prefs_service.dart';

/// The key a fetched catalogue must be signed with. Empty in a build that
/// was given none, which then keeps to the copy it carries.
final catalogPublicKeyProvider = Provider<String>((_) => kCatalogPublicKey);

/// The catalogue the build carries: what is shown until a signed one is
/// kept, and the oldest one that may replace it. Tests override it.
final bundledCatalogProvider = Provider<String>((_) => CatalogStore.bundledJson);

/// The apps OpenDash offers, as [appCatalog] has them.
final catalogProvider = NotifierProvider<CatalogNotifier, List<CatalogApp>>(CatalogNotifier.new);

/// The theme entries of the catalogue in use, as written: the bundled
/// copy's until a fetched one is kept. Every accepted copy gives
/// [catalogProvider] a new list, so watching it is enough to follow them.
final catalogThemesProvider = Provider<List<Map<String, Object?>>>((ref) {
  ref.watch(catalogProvider);
  return ref.read(catalogProvider.notifier).themes;
});

/// The notices of the catalogue in use (`CatalogNotifier.notices`).
/// The catalogue's theme sources, for the companion to read: OpenDash only
/// parses them.
final catalogThemeSourcesProvider = Provider<List<CatalogThemeSource>>((ref) {
  ref.watch(catalogProvider);
  return ref.read(catalogProvider.notifier).doc.themeSources;
});

final catalogFlaggedThemeSourcesProvider = Provider<List<CatalogFlaggedSource>>((ref) {
  ref.watch(catalogProvider);
  return ref.read(catalogProvider.notifier).doc.flaggedThemeSources;
});

/// Installed packs the catalogue takes off (`ThemeWithdrawal`).
final catalogWithdrawnPacksProvider = Provider<List<CatalogWithdrawnPack>>((ref) {
  ref.watch(catalogProvider);
  return ref.read(catalogProvider.notifier).withdrawnPacks;
});

final catalogNoticesProvider = Provider<List<CatalogNotice>>((ref) {
  ref.watch(catalogProvider);
  return ref.read(catalogProvider.notifier).notices;
});

/// The build's own update sources: [kUpdateSources], then the pinned
/// bare-IP mirror(s) from [ipSource] (`UPDATE_IP_SOURCE`, injected by the
/// release workflow from a secret so the addresses are not in the repository).
/// [ipSource] reads as one pinned source `{"url":…,"certSha256":…}` or a JSON
/// array of them; only entries that carry a pin are kept (a bare IP is never
/// trusted by name).
List<UpdateSource> builtInUpdateSources({String ipSource = kUpdateIpSource}) {
  List<UpdateSource>? ip;
  if (ipSource.isNotEmpty) {
    try {
      final m = jsonDecode(ipSource);
      final parsed = m is List
          ? readUpdateSources(m)
          : m is Map && m['certSha256'] != null
          ? readUpdateSources([m])
          : null;
      ip = parsed?.where((s) => s.certSha256 != null).toList();
      if (ip != null && ip.isEmpty) ip = null;
    } on FormatException {
      ip = null;
    }
  }
  return [for (final url in kUpdateSources) UpdateSource(url), ...?ip];
}

final builtInUpdateSourcesProvider = Provider<List<UpdateSource>>((_) => builtInUpdateSources());

/// Where OpenDash checks for its own updates, in order: the catalogue's
/// list when it names one, else the build's ([builtInUpdateSources]).
final updateSourcesProvider = Provider<({List<UpdateSource> list, bool catalog})>((ref) {
  ref.watch(catalogProvider);
  final named = ref.read(catalogProvider.notifier).updateSources;
  return named == null ? (list: ref.watch(builtInUpdateSourcesProvider), catalog: false) : (list: named, catalog: true);
});

/// Where the catalogue is asked for, in order: [kCatalogUrl], then each
/// update source that is a mirror (its base ends in `/gh`), which serves
/// the same signed file beside it at `/catalog/v1/catalog.json`: the
/// build's own sources, then those the last verified catalogue names (as
/// the companion does). GitHub Pages does not answer on the scooter's
/// mobile data either. The signature is what makes any of them safe.
List<UpdateSource> catalogSources(List<UpdateSource>? named, List<UpdateSource> builtIn) {
  final out = <UpdateSource>[UpdateSource(kCatalogUrl)];
  for (final s in [...builtIn, ...?named]) {
    final base = s.url.replaceFirst(RegExp(r'/+$'), '');
    if (!base.endsWith('/gh')) continue;
    final url = '${base.substring(0, base.length - 3)}/catalog/v1/catalog.json';
    if (out.every((o) => o.url != url)) out.add(UpdateSource(url, certSha256: s.certSha256));
  }
  return out;
}

/// Where the project posts its news (`CatalogNotifier.links`).
/// The companion phone app's download page: the catalogue's, else the
/// build's own.
final companionPageProvider = Provider<String>((ref) {
  ref.watch(catalogProvider);
  return ref.read(catalogProvider.notifier).companionPage ?? 'https://$companionRepoUrl/releases/latest';
});

/// The project's own page: the catalogue's, else its repository.
final projectPageProvider = Provider<String>((ref) {
  ref.watch(catalogProvider);
  return ref.read(catalogProvider.notifier).projectPage ?? 'https://$repoUrl';
});

/// Where a report goes when the catalogue names a place; null for GitHub's
/// new-issue form.
final issuesPageProvider = Provider<String?>((ref) {
  ref.watch(catalogProvider);
  return ref.read(catalogProvider.notifier).issuesPage;
});

/// [url] as a rider reads it under a code: without its scheme.
String shownAddress(String url) => url.replaceFirst(RegExp(r'^https://'), '').replaceFirst(RegExp(r'/releases/latest$'), '');

final followLinksProvider = Provider<Map<String, String>>((ref) {
  ref.watch(catalogProvider);
  return ref.read(catalogProvider.notifier).links;
});

/// SHA-256 of [json]'s bytes, in hex: the mark of a copy that verified.
String catalogDigest(String json) =>
    [for (final b in const DartSha256().hashSync(utf8.encode(json)).bytes) b.toRadixString(16).padLeft(2, '0')].join();

/// The theme entries the boot path goes by, before anything can check a
/// signature: the kept copy if those exact bytes verified on an earlier run
/// and it is not older than [bundledJson], else the bundled copy's. Trusting
/// a copy a new key would refuse only ever moves a rider to Classic.
List<Map<String, Object?>> bootCatalogThemes({String? bundledJson}) => bootCatalog(bundledJson: bundledJson).themes;

/// The catalogue [bootCatalogThemes] goes by.
CatalogDoc bootCatalog({String? bundledJson}) {
  final bundled = parseCatalog(bundledJson ?? CatalogStore.bundledJson)!;
  final json = PrefsService.getString(PrefsKeys.catalogJson, '');
  final mark = PrefsService.getString(PrefsKeys.catalogVerified, '');
  if (json.isNotEmpty && mark.isNotEmpty && mark == catalogDigest(json)) {
    final doc = parseCatalog(json);
    if (doc != null && notOlder(doc, bundled.issued)) return doc;
  }
  return bundled;
}

/// [doc]'s entries, then every entry the code reads by id that [doc] left
/// out, taken from [bundled] and hidden: a catalogue can hide those, not
/// take them away. Then the [remembered] entries of apps riders have that
/// neither has, hidden too, so an app dropped from the catalogue stays on
/// Apps (and is still updated) for whoever installed it.
List<CatalogApp> mergeCatalog(CatalogDoc doc, CatalogDoc bundled, {List<CatalogApp> remembered = const []}) {
  final apps = _entries(doc);
  final have = {for (final a in apps) a.id};
  for (final e in bundled.apps) {
    if (kRequiredCatalogIds.contains(e['id']) && have.add(e['id']! as String)) {
      apps.add(CatalogApp.fromJson({...e, 'hidden': true}));
    }
  }
  for (final a in remembered) {
    if (have.add(a.id)) apps.add(CatalogApp.fromJson({...a.toJson(), 'hidden': true}));
  }
  return apps;
}

/// The entries kept under [PrefsKeys.appEntry] for apps found installed.
/// One that no longer reads, or that claims to be a system app, is left
/// out.
List<CatalogApp> rememberedApps() {
  final apps = <CatalogApp>[];
  final keys = PrefsService.keysStartingWith('${PrefsKeys.appEntry}.').toList()..sort();
  for (final key in keys) {
    try {
      final e = (jsonDecode(PrefsService.getString(key, '')) as Map).cast<String, Object?>();
      final app = CatalogApp.fromJson(e);
      if (app.downloadable && app.id != CatalogApp.androidSettingsId && app.id != CatalogApp.stockDashboardId) {
        apps.add(app);
      }
    } catch (_) {
      logEvent('catalog', 'dropped', {'id': key.substring(PrefsKeys.appEntry.length + 1), 'reason': 'remembered'});
    }
  }
  return apps;
}

/// The entries of [doc] this build can show. One it cannot read is dropped
/// on its own, not the file with it; so is anything claiming to be a system
/// app, which only the build itself may add.
List<CatalogApp> _entries(CatalogDoc doc) {
  final apps = <CatalogApp>[];
  for (final e in doc.apps) {
    final id = e['id'];
    if (id == CatalogApp.androidSettingsId || id == CatalogApp.stockDashboardId || e['systemApp'] == true) {
      logEvent('catalog', 'dropped', {'id': id, 'reason': 'system'});
      continue;
    }
    try {
      apps.add(CatalogApp.fromJson(e));
    } catch (_) {
      logEvent('catalog', 'dropped', {'id': id, 'reason': 'unreadable'});
    }
  }
  return apps;
}

/// Keeps [CatalogStore] on the newest signed catalogue: the copy kept from
/// the last fetch if it still verifies and is not older than the one the
/// build carries, then whatever GitHub Pages serves, checked again every
/// [refreshEvery], when Wi-Fi joins, and once more [retryAfter] a look that
/// got no usable answer.
class CatalogNotifier extends Notifier<List<CatalogApp>> {
  static const refreshEvery = Duration(hours: 6);

  /// A look that got nothing it could use (no answer, a Wi-Fi login page, a
  /// signature from another generation of the file) is tried once more
  /// this soon: a revocation should not wait six hours for the next.
  static const retryAfter = Duration(minutes: 15);

  /// After Wi-Fi joins, the next look comes this soon: on mobile data GitHub
  /// often never answers. Long enough for the link to settle (as for
  /// self-update).
  static const wifiSettle = Duration(seconds: 30);

  late CatalogDoc _bundled;

  Timer? _timer;
  Timer? _retry;
  Timer? _wifi;
  bool _busy = false;

  /// The catalogue in use when it is not the bundled one.
  CatalogDoc? _held;

  int get _issued => max(_held?.issued ?? 0, _bundled.issued);

  /// [bootCatalogThemes] until the kept copy is checked: what the boot
  /// path went by, so nothing reads the bundled copy's themes over a kept
  /// copy that verified before, and moves a rider off a theme it has back.
  List<Map<String, Object?>>? _bootThemes;

  /// The theme entries of the catalogue in use.
  List<Map<String, Object?>> get themes => _bootThemes ?? (_held ?? _bundled).themes;

  /// The catalogue in use.
  CatalogDoc get doc => _held ?? _bundled;

  /// The parts of OpenDash the catalogue in use names (`part_update.dart`).
  List<CatalogPart> get parts => (_held ?? _bundled).parts;

  /// Installed packs the catalogue in use takes off.
  List<CatalogWithdrawnPack> get withdrawnPacks => doc.withdrawnPacks;

  /// The apps riders are warned about, from the catalogue in use.
  List<Map<String, Object?>> get flagged => (_held ?? _bundled).flagged;

  /// The notices of the catalogue in use that read; each one that does not
  /// is logged once, by id and reason only.
  List<CatalogNotice> get notices {
    final doc = _held ?? _bundled;
    if (!identical(doc, _noticesOf)) {
      _noticesOf = doc;
      final read = readNotices(doc.notices);
      for (final (id, reason) in read.dropped) {
        logEvent('notices', 'dropped', {'id': id, 'reason': reason});
      }
      for (final (id, part) in read.ignored) {
        logEvent('notices', 'dropped', {'id': id, 'reason': part, 'kept': true});
      }
      _notices = read.notices;
    }
    return _notices;
  }

  CatalogDoc? _noticesOf;
  List<CatalogNotice> _notices = const [];

  /// The project's pages from the catalogue in use, or the build's own when
  /// it names none.
  Map<String, String> get links {
    final l = (_held ?? _bundled).links;
    return l.isEmpty ? kDefaultFollowLinks : l;
  }

  /// Where the companion app is had, by the catalogue in use; null for the
  /// build's own address.
  String? get companionPage => (_held ?? _bundled).companionPage;

  /// The project's page and where a report goes, by the catalogue in use;
  /// null for the build's own.
  String? get projectPage => (_held ?? _bundled).projectPage;
  String? get issuesPage => (_held ?? _bundled).issuesPage;

  /// The update sources of the catalogue in use, or null for the build's own.
  List<UpdateSource>? get updateSources => (_held ?? _bundled).updateSources;

  @override
  List<CatalogApp> build() {
    ref.onDispose(() {
      _timer?.cancel();
      _retry?.cancel();
      _wifi?.cancel();
    });
    final bundledJson = ref.read(bundledCatalogProvider);
    _bundled = parseCatalog(bundledJson)!;
    _listed = {for (final e in _bundled.apps) e['id']! as String};
    _bootThemes = bootCatalogThemes(bundledJson: bundledJson);
    _timer = Timer.periodic(refreshEvery, (_) => refresh());
    ref.listen(vehicleProvider.select((v) => v.wifiConnected), (was, now) {
      if (was == false && now) {
        _wifi?.cancel();
        _wifi = Timer(wifiSettle, refresh);
      }
    });
    _start();
    return CatalogStore.apps;
  }

  Future<void> _start() async {
    final cached = await _cached();
    if (!ref.mounted) return;
    _use(cached);
    await refresh();
  }

  /// The kept copy, if it is still one to trust.
  Future<CatalogDoc?> _cached() async {
    final json = PrefsService.getString(PrefsKeys.catalogJson, '');
    final doc = json.isEmpty ? null : parseCatalog(json);
    if (doc == null || !notOlder(doc, _bundled.issued)) return null;
    final sig = PrefsService.getString(PrefsKeys.catalogSig, '');
    final ok = await verifyCatalog(utf8.encode(json), sig, ref.read(catalogPublicKeyProvider));
    await (ok ? _mark(json) : PrefsService.remove(PrefsKeys.catalogVerified));
    return ok ? doc : null;
  }

  static Future<void> _mark(String json) async {
    final digest = catalogDigest(json);
    if (PrefsService.getString(PrefsKeys.catalogVerified, '') != digest) {
      await PrefsService.setString(PrefsKeys.catalogVerified, digest);
    }
  }

  /// Whether [id] is an entry of the catalogue in use as written: not one
  /// kept only because a rider has it, or put back because the code needs it.
  bool lists(String id) => _listed.contains(id);
  Set<String> _listed = const {};

  void _use(CatalogDoc? doc) {
    _bootThemes = null;
    _held = doc;
    _listed = {for (final e in (doc ?? _bundled).apps) e['id']! as String};
    CatalogStore.set(mergeCatalog(doc ?? _bundled, _bundled, remembered: rememberedApps()));
    state = CatalogStore.apps;
  }

  /// Asks for the catalogue once, and takes it if it verifies and is not
  /// older than the one in use.
  Future<void> refresh() => _look(retry: false);

  Future<void> _look({required bool retry}) async {
    final key = ref.read(catalogPublicKeyProvider);
    if (key.isEmpty) {
      logEvent('catalog', 'rejected', {'reason': 'no-key'});
      return;
    }
    if (_busy) return;
    _busy = true;
    _retry?.cancel();
    try {
      final again = await _refresh(key);
      // Once: a retry that fails too waits for the next look.
      if (again && !retry && ref.mounted) _retry = Timer(retryAfter, () => _look(retry: true));
    } finally {
      _busy = false;
    }
  }

  /// One look. True when it got nothing it could use, so it is worth
  /// trying again soon; not for an older copy, which is an answer. Each
  /// place in [catalogSources] in turn until one gives a copy that verifies,
  /// or an answer: "not modified" or an older copy.
  Future<bool> _refresh(String key) async {
    final platform = ref.read(platformServiceProvider);
    final sources = catalogSources(_held?.updateSources, ref.read(builtInUpdateSourcesProvider));
    // What is logged if none gives a copy: the most telling reason seen (a
    // page in its place or a bad signature over no answer), and where.
    ({String reason, int? status, int? issued, int source})? worst;
    void failed(String reason, int source, {int? status, int? issued}) {
      if (worst == null || (worst!.reason == 'unreachable' && reason != 'unreachable')) {
        worst = (reason: reason, status: status, issued: issued, source: source);
      }
    }

    for (final (i, source) in sources.indexed) {
      // The ETag only stands for the kept copy while that copy is in use,
      // and only where it came from (GitHub Pages; a mirror's differs). One
      // that no longer verifies (a new key, a lost signature) would otherwise
      // get a 304 for the same bytes, and the bundled copy forever.
      final etag = i == 0 && _held != null ? PrefsService.getString(PrefsKeys.catalogEtag, '') : '';
      final file = await _fetch(platform, source.url, etag.isEmpty ? null : etag, source.certSha256);
      if (!ref.mounted) return false;
      if (file.status == 304) {
        logEvent('catalog', 'unchanged', {'issued': _issued, if (i > 0) 'source': i});
        return false;
      }
      final body = file.body;
      if (file.status != 200 || body == null) {
        failed('unreachable', i, status: file.status);
        continue;
      }
      final sig = await _fetch(platform, '${source.url}.sig', null, source.certSha256);
      if (!ref.mounted) return false;
      final signature = sig.body;
      if (sig.status != 200 || signature == null) {
        failed('unreachable', i, status: sig.status);
        continue;
      }
      final doc = parseCatalog(body);
      if (doc == null) {
        failed('parse', i);
        continue;
      }
      final signed = await verifyCatalog(utf8.encode(body), signature, key);
      if (!ref.mounted) return false;
      if (!signed) {
        failed('signature', i, issued: doc.issued);
        continue;
      }
      if (!notOlder(doc, _issued)) return _reject('older', issued: doc.issued, source: i);
      await PrefsService.setString(PrefsKeys.catalogJson, body);
      await PrefsService.setString(PrefsKeys.catalogSig, signature);
      // Last: a run cut short before this leaves the new bytes unmarked, and
      // the next boot goes by the bundled copy.
      await _mark(body);
      final newEtag = i == 0 ? file.etag : null;
      await (newEtag == null
          ? PrefsService.remove(PrefsKeys.catalogEtag)
          : PrefsService.setString(PrefsKeys.catalogEtag, newEtag));
      if (!ref.mounted) return false;
      _use(doc);
      logEvent('catalog', 'loaded', {'issued': doc.issued, if (i > 0) 'source': i});
      return false;
    }
    final w = worst!;
    return _reject(w.reason, issued: w.issued, status: w.status, source: w.source);
  }

  static Future<({int status, String? etag, String? body})> _fetch(
    PlatformService platform,
    String url,
    String? etag,
    String? cert,
  ) async {
    try {
      return await platform.fetchText(url, etag: etag, cert: cert);
    } catch (_) {
      return (status: 0, etag: null, body: null);
    }
  }

  /// Logs why a look was turned down; true for the reasons worth another
  /// look soon. `parse` is mostly a Wi-Fi login page in its place.
  /// [source]: by its place in [catalogSources], never its address.
  bool _reject(String reason, {int? issued, int? status, int? source}) {
    logEvent('catalog', 'rejected', {'issued': ?issued, 'reason': reason, 'status': ?status, if (source != null && source > 0) 'source': source});
    return reason != 'older';
  }
}
