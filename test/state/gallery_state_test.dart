import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/gallery_state.dart';
import 'package:opendash/state/official_build.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/pack_inbox.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/state/usage_ping.dart';
import 'package:opendash/theme_pack/gallery_index.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';

class _Files extends MockPlatformService {
  _Files(this.dir);
  final Directory dir;
  @override
  String? externalFilesDir() => dir.path;

  @override
  String? internalFilesDir() => dir.path;
}

class _Held extends RidingLockout {
  @override
  bool build() => false;
}

const url = 'https://gallery.example/themes/v1/index.json';
const mirror = 'https://mirror.example/themes/v1/index.json';

Uint8List pack({int version = 1, String id = 'dusk'}) {
  final j = jsonDecode(File('test/theme_pack/fixtures/minimal.odtheme').readAsStringSync()) as Map<String, dynamic>;
  j['version'] = version;
  j['id'] = id;
  return Uint8List.fromList(utf8.encode(jsonEncode(j)));
}

void main() {
  late SimpleKeyPair pair;
  late String key;
  late Directory files, inbox;
  late _Files p;
  late ProviderContainer c;
  var up = false;

  setUpAll(() async {
    await loadDashFonts();
    pair = await Ed25519().newKeyPair();
    key = base64.encode((await pair.extractPublicKey()).bytes);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetForTest();
    await PrefsService.init();
    AnalyticsLogger.instance.resetForTest();
    PackRegistry.clear();
    TrustedClock.resetForTest();
    files = Directory.systemTemp.createTempSync('files');
    inbox = Directory.systemTemp.createTempSync('inbox');
    p = _Files(files);
  });
  tearDown(() {
    if (up) c.dispose();
    up = false;
    files.deleteSync(recursive: true);
    inbox.deleteSync(recursive: true);
    TrustedClock.wall = DateTime.now;
  });

  Future<String> sign(List<int> bytes) async => base64.encode((await Ed25519().sign(bytes, keyPair: pair)).bytes);

  Map<String, Object?> entryFor(Uint8List bytes, {String id = 'dusk', int version = 1, String? kind, String? channel}) => {
        'id': id,
        'version': version,
        'name': 'Dusk',
        'blurb': 'Soft rings',
        'author': 'Someone',
        'appearance': 'dark',
        'sha256': sha256Hex(bytes),
        'bytes': bytes.length,
        'url': 'packs/$id-$version.odtheme',
        'minOpenDash': 0,
        'kind': ?kind,
        'channel': ?channel,
      };

  /// Serves an index at [at] (and its packs beside it), signed with [signer]'s key.
  Future<Uint8List> serve(String at, {required int issued, Map<String, Uint8List> packs = const {}, List<Map<String, Object?>>? entries, bool badSig = false}) async {
    final index = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 1,
      'name': 'OpenDash gallery',
      'issued': issued,
      'packs': entries ?? [for (final MapEntry(:key, :value) in packs.entries) entryFor(value, id: key.split('@').first, version: int.parse(key.split('@').last))],
    })));
    final sig = badSig ? await sign(utf8.encode('something else')) : await sign(index);
    p.fetchAnswers[at] = (status: 200, etag: null, body: utf8.decode(index));
    p.fetchAnswers['$at.sig'] = (status: 200, etag: null, body: sig);
    for (final MapEntry(:key, :value) in packs.entries) {
      final id = key.split('@').first, v = key.split('@').last;
      p.byteAnswers[galleryResolve(at, 'packs/$id-$v.odtheme')] = (status: 200, body: value);
    }
    return index;
  }

  Future<ProviderContainer> boot({List<UpdateSource> builtIn = const [], bool unofficial = false}) async {
    c = ProviderContainer(overrides: [
      if (unofficial) unofficialBuildProvider.overrideWith((ref) async => true),
      platformServiceProvider.overrideWithValue(p),
      galleryConfigProvider.overrideWithValue((url: url, key: key)),
      builtInUpdateSourcesProvider.overrideWithValue(builtIn),
      packInboxDirProvider.overrideWithValue(inbox),
      ridingLockoutProvider.overrideWith(_Held.new),
    ]);
    up = true;
    c.read(vehicleProvider.notifier).setLocked(false);
    c.read(galleryProvider);
    await c.read(galleryProvider.notifier).started;
    return c;
  }

  File kept() => File('${files.path}/themes/gallery/index.json');

  test('the gallery is built in: its address and the key its publish workflow checks against', () {
    expect(kGalleryUrl, 'https://abhijithvijayan.github.io/opendash-themes/themes/v1/index.json');
    expect(base64.decode(kGalleryKey), hasLength(32));
    expect(galleryPackSpace, isNot('0000000000000000'));
  });

  test('the space is the first 16 hex of the SHA-256 of the raw key, as the companion has it', () {
    expect(gallerySpaceOf(key), sha256Hex(base64.decode(key)).substring(0, 16));
    expect(gallerySpaceOf(''), '0000000000000000');
    expect(gallerySpaceOf('not a key'), '0000000000000000');
  });

  test('sources: the gallery\'s address, then each mirror\'s /themes/v1/', () {
    final s = gallerySources(url, [const UpdateSource('https://named.example/gh', certSha256: 'ab')], [const UpdateSource('https://api.github.com'), const UpdateSource('https://mirror.example/gh/')]);
    expect([for (final x in s) x.url], [url, mirror, 'https://named.example/themes/v1/index.json']);
    expect(s.last.certSha256, 'ab');
  });

  test('a signed index is taken and kept once; an older one is refused; a bad signature is not taken', () async {
    await serve(url, issued: 5, packs: {'dusk@1': pack()});
    await boot();
    expect(c.read(galleryProvider).index?.issued, 5);
    expect(kept().existsSync(), isTrue);
    kept().setLastModifiedSync(DateTime(2000));
    await c.read(galleryProvider.notifier).refresh();
    expect(kept().lastModifiedSync().year, 2000, reason: 'the same bytes are not written again');

    await serve(url, issued: 4, packs: {'dusk@1': pack(), 'dawn@1': pack(id: 'dawn')});
    await c.read(galleryProvider.notifier).refresh();
    expect(c.read(galleryProvider).index?.issued, 5, reason: 'issued only rises');

    await serve(url, issued: 9, packs: {'dawn@1': pack(id: 'dawn')}, badSig: true);
    await c.read(galleryProvider.notifier).refresh();
    expect(c.read(galleryProvider).index?.issued, 5);
    expect(c.read(galleryProvider).failed, isTrue);
  });

  test('an unofficial build does not ask the gallery', () async {
    await serve(url, issued: 5, packs: {'dusk@1': pack()});
    await boot(unofficial: true);
    await c.read(galleryProvider.notifier).refresh();
    expect(c.read(galleryProvider).index, isNull);
    expect(kept().existsSync(), isFalse);
  });

  test('the kept index is used at the next start without a network, if it still verifies', () async {
    await serve(url, issued: 5, packs: {'dusk@1': pack()});
    await boot();
    c.dispose();
    p.fetchAnswers.clear();
    await boot();
    expect(c.read(galleryProvider).index?.issued, 5);
  });

  test('the mirror answers when the gallery\'s address does not', () async {
    await serve(mirror, issued: 2, packs: {'dusk@1': pack()});
    await boot(builtIn: [const UpdateSource('https://mirror.example/gh')]);
    expect(c.read(galleryProvider).index?.issued, 2);
  });

  test('a beta theme is offered only on the beta channel, marked; an unknown channel never', () async {
    final b = pack(), w = pack(id: 'wild');
    await serve(url, issued: 1, entries: [entryFor(b), entryFor(w, id: 'wild', channel: 'beta'), entryFor(pack(id: 'odd'), id: 'odd', channel: 'nightly')]);
    await boot();
    final g = c.read(galleryProvider.notifier);
    expect(g.offered.map((e) => e.id), ['dusk']);
    c.read(otaProvider.notifier).setBeta(true);
    expect(g.offered.map((e) => e.id).toSet(), {'dusk', 'wild'});
    expect(g.offered.firstWhere((e) => e.id == 'wild').beta, isTrue);
  });

  test('an unknown kind is not offered', () async {
    final b = pack();
    await serve(url, issued: 1, entries: [entryFor(b, kind: 'paid'), entryFor(b, id: 'dawn', kind: 'linked')]);
    await boot();
    expect([for (final e in c.read(galleryProvider.notifier).offered) e.id], ['dawn']);
  });

  test('Get installs a listed pack as the gallery\'s and tries it', () async {
    await serve(url, issued: 1, packs: {'dusk@1': pack()});
    await boot();
    final e = c.read(galleryProvider.notifier).offered.single;
    await c.read(galleryProvider.notifier).get(e);
    final stored = PackStore(Directory('${files.path}/themes')).index().single;
    expect(stored.storedId, 'pack:$galleryPackSpace/dusk');
    expect(stored.gallery, isTrue);
    expect(stored.origin, 'Gallery');
    expect(c.read(themeTrialProvider)?.to, 'pack:$galleryPackSpace/dusk');
    expect(pingTheme(stored.storedId, installed: [stored]), 'dusk');
  });

  // The owner's log, 2026-12-22: Get on Horizons and then on Blades; each
  // started its own trial as it arrived, Blades taking Horizons off screen
  // 0.85 s after it appeared.
  test('of two asked for together, only the one asked for last is tried; both are installed', () async {
    await serve(url, issued: 1, packs: {'dusk@1': pack(), 'dawn@1': pack(id: 'dawn')});
    await boot();
    final g = c.read(galleryProvider.notifier);
    final dusk = g.offered.firstWhere((e) => e.id == 'dusk'), dawn = g.offered.firstWhere((e) => e.id == 'dawn');
    final first = g.get(dusk);
    final second = g.get(dawn);
    await Future.wait([first, second]);
    final installed = [for (final p in PackStore(Directory('${files.path}/themes')).index()) p.storedId]..sort();
    expect(installed, ['pack:$galleryPackSpace/dawn', 'pack:$galleryPackSpace/dusk']);
    expect(c.read(themeTrialProvider)?.to, 'pack:$galleryPackSpace/dawn');
    final trials = [for (final e in AnalyticsLogger.instance.recent('theme', 'trial')) (e['data']! as Map)['theme']];
    expect(trials, hasLength(1), reason: 'one trial, not one a theme');
    expect((AnalyticsLogger.instance.recent('gallery', 'trial_skipped').single['data']! as Map)['id'], 'dusk');
    expect(c.read(galleryCheckingProvider), isEmpty, reason: 'nothing is left saying Checking');
  });

  // The owner, 2026-12-21: with the update link up on mobile data,
  // GitHub answered and themes were still refused as Wi-Fi only.
  test('off Wi-Fi a theme is fetched while the update link carries it, and refused without', () async {
    await serve(url, issued: 1, packs: {'dusk@1': pack()});
    await boot();
    c.read(vehicleProvider.notifier).setWifi(false);
    final e = c.read(galleryProvider.notifier).offered.single;
    await c.read(galleryProvider.notifier).get(e);
    expect(PackStore(Directory('${files.path}/themes')).index(), isEmpty);
    expect(c.read(toastProvider)?.message, 'Connect to Wi-Fi to download themes');
    p.linkIsCarrying = true;
    await c.read(galleryProvider.notifier).get(e);
    expect(PackStore(Directory('${files.path}/themes')).index().single.storedId, 'pack:$galleryPackSpace/dusk');
  });

  test('a preview that could not be had is asked for again; one that was had is kept', () async {
    final png = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
      0, 0, 0, 8, 0, 0, 0, 8, 8, 6, 0, 0, 0, 0, 0, 0, 0,
    ]);
    final bytes = pack();
    await serve(url, issued: 1, entries: [
      {...entryFor(bytes), 'preview': 'previews/dusk-1.png', 'previewSha256': sha256Hex(png)},
    ]);
    await boot();
    final g = c.read(galleryProvider.notifier);
    final e = g.offered.single;
    expect(await g.preview(e), isNull);
    p.byteAnswers[galleryResolve(url, 'previews/dusk-1.png')] = (status: 200, body: png);
    expect(await g.preview(e), png);
    p.byteAnswers.clear();
    expect(await g.preview(e), png);
  });

  test('a look nothing answered is tried again after 1, 5 and 15 minutes, then left to the next refresh', () {
    fakeAsync((async) {
      boot();
      async.flushMicrotasks();
      int looks() => AnalyticsLogger.instance.recent('gallery', 'rejected').length;
      expect(looks(), 1);
      async.elapse(const Duration(minutes: 1, seconds: 1));
      expect(looks(), 2);
      async.elapse(const Duration(minutes: 5, seconds: 1));
      expect(looks(), 3);
      async.elapse(const Duration(minutes: 15, seconds: 1));
      expect(looks(), 4);
      async.elapse(const Duration(hours: 1));
      expect(looks(), 4);
    });
  });

  test('bytes that do not hash to the index are not installed', () async {
    await serve(url, issued: 1, packs: {'dusk@1': pack()});
    p.byteAnswers[galleryResolve(url, 'packs/dusk-1.odtheme')] = (status: 200, body: pack(version: 1, id: 'dusx'));
    await boot();
    await c.read(galleryProvider.notifier).get(c.read(galleryProvider.notifier).offered.single);
    expect(PackStore(Directory('${files.path}/themes')).index(), isEmpty);
    expect(c.read(themeTrialProvider), isNull);
  });

  test('an update of the kept theme is tried beside it: Go back keeps the old, Keep takes the new', () async {
    await serve(url, issued: 1, packs: {'dusk@1': pack()});
    await boot();
    final g = c.read(galleryProvider.notifier);
    await g.get(g.offered.single);
    c.read(themeTrialProvider.notifier).keep();
    final id = 'pack:$galleryPackSpace/dusk';
    expect(c.read(storedThemeIdProvider), id);
    final store = PackStore(Directory('${files.path}/themes'));
    final v1 = store.index().single.sha256;
    final v1Folder = store.folderOf(store.index().single);

    await serve(url, issued: 2, packs: {'dusk@2': pack(version: 2)});
    await g.refresh();
    expect(galleryUpdateFor(c.read(galleryProvider).index, store.index().single)?.version, 2);
    await g.get(g.offered.single);
    expect(c.read(themeTrialProvider)?.to, PackRegistry.nextId(id));
    expect(store.index().single.version, 1, reason: 'nothing replaced before Keep');
    c.read(themeTrialProvider.notifier).goBack();
    expect(store.staged(), isNull);
    expect(store.index().single.sha256, v1);
    expect(v1Folder.existsSync(), isTrue);

    await g.get(g.offered.single);
    c.read(themeTrialProvider.notifier).keep();
    expect(store.index().single.version, 2);
    expect(store.index().single.gallery, isTrue);
    expect(c.read(storedThemeIdProvider), id);
    expect(themeById(id).id, id);
    expect(v1Folder.existsSync(), isFalse, reason: 'the old files go on Keep');
  });

  void handOver(Uint8List bytes, {String space = '', Uint8List? index, String? sig}) {
    final sha = sha256Hex(bytes);
    Directory('${inbox.path}/theme-packs').createSync(recursive: true);
    File('${inbox.path}/theme-packs/$sha.odtheme').writeAsBytesSync(bytes);
    if (index != null) File('${inbox.path}/theme-packs/index.json').writeAsBytesSync(index);
    if (sig != null) File('${inbox.path}/theme-packs/index.json.sig').writeAsStringSync(sig);
    File('${inbox.path}/theme-pack-pending.json').writeAsStringSync(jsonEncode({
      'v': 1,
      'packs': [{'sha256': sha, 'space': space.isEmpty ? galleryPackSpace : space, 'sourceName': 'OpenDash gallery'}],
      'try': null,
    }));
  }

  test('from the phone: a pack in the gallery\'s space that no verified index lists is refused', () async {
    await boot();
    handOver(pack());
    await c.read(packInboxProvider.notifier).look();
    expect(PackStore(Directory('${files.path}/themes')).index(), isEmpty);
  });

  test('from the phone with the gallery\'s index and signature: installed as the gallery\'s, the index kept', () async {
    await boot();
    final b = pack();
    final index = await serve('https://unused.example/index.json', issued: 3, packs: {'dusk@1': b});
    handOver(b, index: index, sig: await sign(index));
    await c.read(packInboxProvider.notifier).look();
    final stored = PackStore(Directory('${files.path}/themes')).index().single;
    expect(stored.gallery, isTrue);
    expect(stored.storedId, 'pack:$galleryPackSpace/dusk');
    expect(c.read(galleryProvider).index?.issued, 3);
  });

  test('an old signed index replayed from the phone proves nothing: its pack is not the gallery\'s', () async {
    // The gallery listed "dawn" at issued 3 and has dropped it since.
    await serve(url, issued: 5, packs: {'dusk@1': pack()});
    await boot();
    final dropped = pack(id: 'dawn');
    final old = await serve('https://unused.example/index.json', issued: 3, packs: {'dawn@1': dropped});
    handOver(dropped, index: old, sig: await sign(old));
    await c.read(packInboxProvider.notifier).look();
    expect(PackStore(Directory('${files.path}/themes')).index(), isEmpty);
    expect(c.read(galleryProvider).index?.issued, 5);
  });

  test('an older index put back in the kept folder is not taken at the next start', () async {
    await serve(url, issued: 5, packs: {'dusk@1': pack()});
    await boot();
    c.dispose();
    final old = await serve('https://unused.example/index.json', issued: 3, packs: {'dawn@1': pack(id: 'dawn')});
    kept().writeAsBytesSync(old);
    File('${kept().path}.sig').writeAsStringSync(await sign(old));
    p.fetchAnswers.clear();
    await boot();
    expect(c.read(galleryProvider).index, isNull);
  });

  test('an older index from the phone, with the kept folder emptied, is still refused', () async {
    await serve(url, issued: 5, packs: {'dusk@1': pack()});
    await boot();
    c.dispose();
    kept().deleteSync();
    p.fetchAnswers.clear();
    await boot();
    final dropped = pack(id: 'dawn');
    final old = await serve('https://unused.example/index.json', issued: 3, packs: {'dawn@1': dropped});
    p.fetchAnswers.clear();
    handOver(dropped, index: old, sig: await sign(old));
    await c.read(packInboxProvider.notifier).look();
    expect(PackStore(Directory('${files.path}/themes')).index(), isEmpty);
  });

  test('an update of a pack this rider does not keep is tried beside it too', () async {
    await serve(url, issued: 1, packs: {'dusk@1': pack()});
    await boot();
    final g = c.read(galleryProvider.notifier);
    await g.get(g.offered.single);
    c.read(themeTrialProvider.notifier).revert('go_back');
    final id = 'pack:$galleryPackSpace/dusk';
    expect(c.read(storedThemeIdProvider), isNot(id));
    await serve(url, issued: 2, packs: {'dusk@2': pack(version: 2)});
    await g.refresh();
    await g.get(g.offered.single);
    final store = PackStore(Directory('${files.path}/themes'));
    expect(store.index().single.version, 1);
    expect(c.read(themeTrialProvider)?.to, PackRegistry.nextId(id));
  });

  test('a source that calls itself the gallery is not labelled Gallery, nor named in the ping', () async {
    await boot();
    final b = pack();
    final sha = sha256Hex(b);
    Directory('${inbox.path}/theme-packs').createSync(recursive: true);
    File('${inbox.path}/theme-packs/$sha.odtheme').writeAsBytesSync(b);
    File('${inbox.path}/theme-pack-pending.json')
        .writeAsStringSync(jsonEncode({'v': 1, 'packs': [{'sha256': sha, 'space': '1234567890abcdef', 'sourceName': 'Gallery'}], 'try': null}));
    await c.read(packInboxProvider.notifier).look();
    final stored = PackStore(Directory('${files.path}/themes')).index().single;
    expect(stored.gallery, isFalse);
    expect(stored.origin, 'Other source');
    expect(pingTheme(stored.storedId, installed: [stored]), 'pack');
  });

  test('new gallery themes: a dot and one batch; the next card waits 14 days by a trusted clock', () async {
    TrustedClock.wall = () => DateTime(2026, 12, 8, 10);
    await serve(url, issued: 1, packs: {'dusk@1': pack()});
    await boot();
    expect(c.read(galleryOfferProvider), ['dusk']);
    expect(c.read(galleryDotProvider), isTrue);
    expect(GalleryOffer.due(), isTrue);
    c.read(galleryOfferProvider.notifier).notNow();
    expect(c.read(galleryOfferProvider), isEmpty);

    await serve(url, issued: 2, packs: {'dusk@1': pack(), 'dawn@1': pack(id: 'dawn')});
    await c.read(galleryProvider.notifier).refresh();
    expect(c.read(galleryOfferProvider), ['dawn'], reason: 'only what was not told of before');
    expect(GalleryOffer.due(), isFalse);
    TrustedClock.wall = () => DateTime(2026, 12, 23, 10);
    expect(GalleryOffer.due(), isTrue);
  });

  // Owner, 2026-12-22: a card for a theme that has just come says NEW.
  test('a theme that joins the gallery is NEW for a week; the first index a scooter reads marks none', () async {
    TrustedClock.wall = () => DateTime(2026, 12, 8, 10);
    await serve(url, issued: 1, packs: {'dusk@1': pack()});
    await boot();
    expect(c.read(galleryNewProvider), isEmpty, reason: 'everything is new to a new scooter');
    await serve(url, issued: 2, packs: {'dusk@1': pack(), 'dawn@1': pack(id: 'dawn')});
    await c.read(galleryProvider.notifier).refresh();
    expect(c.read(galleryNewProvider), {'dawn'});
    TrustedClock.wall = () => DateTime(2026, 12, 16, 10);
    c.invalidate(galleryNewProvider);
    expect(c.read(galleryNewProvider), isEmpty);
  });

  test('how far a theme being fetched has come is kept by its id, and cleared when it ends', () async {
    await serve(url, issued: 1, packs: {'dusk@1': pack()});
    await boot();
    final p = c.read(galleryProgressProvider.notifier);
    p.set('dusk', 0.42);
    expect(c.read(galleryProgressProvider), {'dusk': 0.42});
    p.set('dusk', 7);
    expect(c.read(galleryProgressProvider)['dusk'], 1.0);
    await c.read(galleryProvider.notifier).get(c.read(galleryProvider.notifier).offered.single);
    expect(c.read(galleryProgressProvider), isEmpty);
  });
}
