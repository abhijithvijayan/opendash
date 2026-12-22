import 'dart:isolate';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/dart.dart' show DartSha256;

import '../services/platform_provider.dart';
import '../services/prefs_service.dart';
import '../theme_pack/core_data.dart';

String sha256Hex(List<int> bytes) => [
  for (final b in const DartSha256().hashSync(bytes).bytes)
    b.toRadixString(16).padLeft(2, '0'),
].join();

/// One installed pack, as the index lists it.
class StoredPack {
  const StoredPack({
    required this.storedId,
    required this.sha256,
    required this.name,
    required this.version,
    required this.origin,
    required this.bytes,
    required this.checkedBuild,
    required this.pictures,
    required this.scrimsSha,
    this.setAside = false,
    this.gallery = false,
  });
  final String storedId, sha256, name, origin;

  /// The SHA-256 of `scrims.json` as OpenDash wrote it: a scrim taken away
  /// by another hand is a pack whose files changed.
  final String scrimsSha;
  final int version, bytes, checkedBuild;
  final bool setAside;

  /// Its SHA-256 was in a gallery index OpenDash verified itself when it
  /// was installed: only then is it the gallery's (its id in the usage
  /// ping, the Gallery label). Written by OpenDash alone, never from what
  /// a file says.
  final bool gallery;

  /// Each picture's name and the SHA-256 of the PNG OpenDash wrote for it.
  final Map<String, String> pictures;

  Map<String, Object?> toJson() => {
    'storedId': storedId,
    'sha256': sha256,
    'name': name,
    'version': version,
    'origin': origin,
    'bytes': bytes,
    'checkedBuild': checkedBuild,
    'pictures': pictures,
    'scrimsSha': scrimsSha,
    if (setAside) 'setAside': true,
    if (gallery) 'gallery': true,
  };

  static StoredPack? fromJson(Object? j) {
    if (j is! Map) return null;
    final pictures = j['pictures'];
    if (j['storedId'] is! String ||
        j['sha256'] is! String ||
        j['name'] is! String ||
        j['version'] is! int ||
        j['origin'] is! String) {
      return null;
    }
    if (j['bytes'] is! int ||
        j['checkedBuild'] is! int ||
        pictures is! Map ||
        j['scrimsSha'] is! String) {
      return null;
    }
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(j['sha256'] as String)) return null;
    return StoredPack(
      storedId: j['storedId'] as String,
      sha256: j['sha256'] as String,
      name: j['name'] as String,
      version: j['version'] as int,
      origin: j['origin'] as String,
      bytes: j['bytes'] as int,
      checkedBuild: j['checkedBuild'] as int,
      scrimsSha: j['scrimsSha'] as String,
      pictures: {
        for (final e in pictures.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      },
      setAside: j['setAside'] == true,
      gallery: j['gallery'] == true,
    );
  }

  StoredPack _with({bool? aside, int? build, String? scrims}) => StoredPack(
    storedId: storedId,
    sha256: sha256,
    name: name,
    version: version,
    origin: origin,
    bytes: bytes,
    checkedBuild: build ?? checkedBuild,
    pictures: pictures,
    scrimsSha: scrims ?? scrimsSha,
    setAside: aside ?? setAside,
    gallery: gallery,
  );

  StoredPack withAside(bool on) => _with(aside: on);

  StoredPack withBuild(int build) => _with(build: build);
}

/// Installed packs: `<root>/packs/<sha256>-<space>/pack.odtheme`,
/// `<picture>.png` and `scrims.json`, written once through a temporary
/// folder, and an index in prefs, the same for every rider. A file that no
/// longer matches the SHA-256 the index holds is not read ([read]); a start
/// goes by the files' sizes and the rest is verified once the dash is up
/// (`PackInbox.recheck`).
class PackStore {
  PackStore(this.root);
  final Directory root;

  static const indexKey = 'theme.packs';

  /// `<internalFilesDir>/themes`; null when Android gives no files folder.
  /// The app's own folder, not the external one: that one can be seconds
  /// late at a start (and a pack a rider keeps would then be missing, and
  /// their choice read as Classic), and adb can write it.
  static PackStore? atBoot() {
    final dir = defaultPlatformService().internalFilesDir();
    return dir == null ? null : PackStore(Directory('$dir/themes'));
  }

  Directory get _packs => Directory('${root.path}/packs');

  /// One folder per pack and publisher: the same file installed from two
  /// places is two installs, and removing one leaves the other whole.
  Directory _dir(String sha, String storedId) =>
      Directory('${_packs.path}/${_folder(sha, storedId)}');

  /// Where [p]'s files are.
  Directory folderOf(StoredPack p) => _dir(p.sha256, p.storedId);

  static String _folder(String sha, String storedId) {
    final slash = storedId.indexOf('/');
    final space = storedId.startsWith('pack:') && slash > 5
        ? storedId.substring(5, slash)
        : 'x';
    return '$sha-${space.replaceAll(RegExp(r'[^0-9a-z]'), '_')}';
  }

  List<StoredPack> index() {
    final raw = PrefsService.getString(indexKey, '');
    if (raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [for (final j in list) ?StoredPack.fromJson(j)];
    } on FormatException {
      return const [];
    }
  }

  void _save(List<StoredPack> packs) => unawaited(
    PrefsService.setString(
      indexKey,
      jsonEncode([for (final p in packs) p.toJson()]),
    ),
  );

  /// An installed pack is `pack:<space>/<id>`. Official gallery themes are
  /// stored under their public id ([PackCore.galleryIds], never Classic),
  /// only after a verified gallery index or the upgrade migration proves
  /// their source.
  static bool installedId(String storedId, {bool gallery = false}) =>
      RegExp(r'^pack:([0-9a-f]{16}|local)/[a-z][a-z0-9-]{2,23}$')
          .hasMatch(storedId) ||
      gallery && PackCore.galleryIds.contains(storedId);

  /// Null when written; otherwise why not, in the rider's words.
  String? write(
    String storedId,
    Uint8List packBytes,
    Map<String, Uint8List> pngs,
    Map<String, double> scrims, {
    required String name,
    required int version,
    required String origin,
    required int build,
    bool gallery = false,
  }) {
    if (staged()?.storedId == storedId) discard();
    return _listed(
      storedId,
      _files(
        storedId,
        packBytes,
        pngs,
        scrims,
        name: name,
        version: version,
        origin: origin,
        build: build,
        gallery: gallery,
      ),
    );
  }

  /// [write] with the hashing and the files written off the UI thread: a
  /// pack of eight pictures held the dashboard still for four seconds, long
  /// enough for the scooter's data to read as stale (the owner's log,
  /// 2026-12-22).
  Future<String?> writeOffThread(
    String storedId,
    Uint8List packBytes,
    Map<String, Uint8List> pngs,
    Map<String, double> scrims, {
    required String name,
    required int version,
    required String origin,
    required int build,
    bool gallery = false,
  }) async {
    if (staged()?.storedId == storedId) discard();
    return _listed(
      storedId,
      await _filesOffThread(
        storedId,
        packBytes,
        pngs,
        scrims,
        name: name,
        version: version,
        origin: origin,
        build: build,
        gallery: gallery,
      ),
    );
  }

  String? _listed(String storedId, Object entry) {
    if (entry is String) return entry;
    final now = index();
    for (final old in now.where((p) => p.storedId == storedId)) {
      if (old.sha256 != (entry as StoredPack).sha256) _drop(old);
    }
    _save([...now.where((p) => p.storedId != storedId), entry as StoredPack]);
    return null;
  }

  /// The next version of an installed pack, written beside it and listed
  /// apart (`theme.packNext`), so the one in use stays whole until the rider
  /// keeps the new one ([promote]) or goes back ([discard]). One at a time.
  /// A staged version replaces an installed pack only after Keep.
  String? stage(
    String storedId,
    Uint8List packBytes,
    Map<String, Uint8List> pngs,
    Map<String, double> scrims, {
    required String name,
    required int version,
    required String origin,
    required int build,
    bool gallery = false,
  }) {
    if (!index().any((p) => p.storedId == storedId && !p.setAside)) {
      return 'It is not installed.';
    }
    discard();
    return _stagedAs(
      _files(
        storedId,
        packBytes,
        pngs,
        scrims,
        name: name,
        version: version,
        origin: origin,
        build: build,
        gallery: gallery,
        replacing: true,
      ),
    );
  }

  /// [stage], off the UI thread as [writeOffThread] is.
  Future<String?> stageOffThread(
    String storedId,
    Uint8List packBytes,
    Map<String, Uint8List> pngs,
    Map<String, double> scrims, {
    required String name,
    required int version,
    required String origin,
    required int build,
    bool gallery = false,
  }) async {
    if (!index().any((p) => p.storedId == storedId && !p.setAside)) {
      return 'It is not installed.';
    }
    discard();
    return _stagedAs(
      await _filesOffThread(
        storedId,
        packBytes,
        pngs,
        scrims,
        name: name,
        version: version,
        origin: origin,
        build: build,
        gallery: gallery,
        replacing: true,
      ),
    );
  }

  String? _stagedAs(Object entry) {
    if (entry is String) return entry;
    unawaited(
      PrefsService.setString(
        nextKey,
        jsonEncode((entry as StoredPack).toJson()),
      ),
    );
    return null;
  }

  static const nextKey = 'theme.packNext';

  /// The staged next version, if any.
  StoredPack? staged() {
    final raw = PrefsService.getString(nextKey, '');
    if (raw.isEmpty) return null;
    try {
      return StoredPack.fromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  /// The staged version takes the installed one's place; its old files go.
  StoredPack? promote() {
    final next = staged();
    if (next == null) return null;
    final now = index();
    for (final old in now.where((p) => p.storedId == next.storedId)) {
      if (old.sha256 != next.sha256) _drop(old);
    }
    _save([...now.where((p) => p.storedId != next.storedId), next]);
    unawaited(PrefsService.remove(nextKey));
    return next;
  }

  /// The staged version is dropped; the installed one is untouched.
  void discard() {
    final next = staged();
    if (next == null) return;
    if (!index().any(
      (p) => p.sha256 == next.sha256 && p.storedId == next.storedId,
    )) {
      _drop(next);
    }
    unawaited(PrefsService.remove(nextKey));
  }

  void _drop(StoredPack p) {
    try {
      final dir = _dir(p.sha256, p.storedId);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Left for [tidy].
    }
  }

  /// Writes the files of one pack; the entry for them, or why not.
  /// [replacing]: room is counted with the installed copy still there.
  Object _files(
    String storedId,
    Uint8List packBytes,
    Map<String, Uint8List> pngs,
    Map<String, double> scrims, {
    required String name,
    required int version,
    required String origin,
    required int build,
    required bool gallery,
    bool replacing = false,
  }) =>
      _noRoom(storedId, packBytes, pngs, gallery: gallery, replacing: replacing) ??
      _put(storedId, packBytes, pngs, scrims, name: name, version: version, origin: origin, build: build, gallery: gallery);

  /// [_files] with its hashing and writing on another thread. Whether there
  /// is room is decided here, from the index; the other thread touches only
  /// the pack's own folder.
  Future<Object> _filesOffThread(
    String storedId,
    Uint8List packBytes,
    Map<String, Uint8List> pngs,
    Map<String, double> scrims, {
    required String name,
    required int version,
    required String origin,
    required int build,
    required bool gallery,
    bool replacing = false,
  }) async {
    final refused = _noRoom(storedId, packBytes, pngs, gallery: gallery, replacing: replacing);
    if (refused != null) return refused;
    final at = root.path;
    return Isolate.run<Object>(
      () => PackStore(Directory(at))._put(storedId, packBytes, pngs, scrims, name: name, version: version, origin: origin, build: build, gallery: gallery),
    );
  }

  /// Why [storedId] may not be written, in the rider's words; null when it may.
  String? _noRoom(
    String storedId,
    Uint8List packBytes,
    Map<String, Uint8List> pngs, {
    required bool gallery,
    required bool replacing,
  }) {
    if (!installedId(storedId, gallery: gallery)) {
      return 'This theme is not from a source OpenDash knows.';
    }
    final now = index();
    final others = replacing
        ? now
        : now.where((p) => p.storedId != storedId).toList();
    final entries = replacing && now.any((p) => p.storedId == storedId)
        ? others.where((p) => p.storedId != storedId)
        : others;
    final count = entries
        .where((p) => !(p.gallery && PackCore.galleryIds.contains(p.storedId)))
        .length;
    if (!(gallery && PackCore.galleryIds.contains(storedId)) &&
        count >= PackCore.maxPacks) {
      return 'There is room for ${PackCore.maxPacks} themes; remove one first.';
    }
    final bytes =
        packBytes.length + pngs.values.fold<int>(0, (a, b) => a + b.length);
    if (others.fold<int>(0, (a, p) => a + p.bytes) + bytes >
        PackCore.maxInstalledBytes) {
      return 'Installed themes may take 40 MB in all; remove one first.';
    }
    return null;
  }

  /// The files of one pack hashed and written; the entry for them, or why
  /// not. Reads no setting, so it may run on another thread.
  Object _put(
    String storedId,
    Uint8List packBytes,
    Map<String, Uint8List> pngs,
    Map<String, double> scrims, {
    required String name,
    required int version,
    required String origin,
    required int build,
    required bool gallery,
  }) {
    final bytes =
        packBytes.length + pngs.values.fold<int>(0, (a, b) => a + b.length);
    final sha = sha256Hex(packBytes);
    final tmp = Directory('${_packs.path}/.tmp-${_folder(sha, storedId)}');
    final scrimsText = jsonEncode(scrims);
    try {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      tmp.createSync(recursive: true);
      File('${tmp.path}/pack.odtheme').writeAsBytesSync(packBytes);
      for (final MapEntry(:key, :value) in pngs.entries) {
        File('${tmp.path}/$key.png').writeAsBytesSync(value);
      }
      File('${tmp.path}/scrims.json').writeAsStringSync(scrimsText);
      final dest = _dir(sha, storedId);
      if (dest.existsSync()) dest.deleteSync(recursive: true);
      tmp.renameSync(dest.path);
    } on FileSystemException {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      return 'The theme could not be written.';
    }
    return StoredPack(
      storedId: storedId,
      sha256: sha,
      name: name,
      version: version,
      origin: origin,
      bytes: bytes,
      checkedBuild: build,
      pictures: {
        for (final MapEntry(:key, :value) in pngs.entries)
          key: sha256Hex(value),
      },
      scrimsSha: sha256Hex(utf8.encode(scrimsText)),
      gallery: gallery,
    );
  }

  /// [p]'s files; null when one is missing or is not what was written.
  /// [verify] off: by the files' sizes alone, for the start (hashing 40 MB
  /// in Dart before the first frame would be seconds); the scrims, which
  /// decide what can be read, are verified either way.
  ({Uint8List pack, Map<String, String> pngPaths, Map<String, double> scrims})?
  read(StoredPack p, {bool verify = true}) {
    try {
      final dir = _dir(p.sha256, p.storedId);
      final pack = File('${dir.path}/pack.odtheme').readAsBytesSync();
      if (verify && sha256Hex(pack) != p.sha256) return null;
      var bytes = pack.length;
      final paths = <String, String>{};
      for (final MapEntry(:key, :value) in p.pictures.entries) {
        final f = File('${dir.path}/$key.png');
        if (verify) {
          final png = f.readAsBytesSync();
          if (sha256Hex(png) != value) return null;
          bytes += png.length;
        } else {
          bytes += f.lengthSync();
        }
        paths[key] = f.path;
      }
      if (bytes != p.bytes) return null;
      final scrimsText = File('${dir.path}/scrims.json').readAsStringSync();
      if (sha256Hex(utf8.encode(scrimsText)) != p.scrimsSha) return null;
      final raw = jsonDecode(scrimsText);
      if (raw is! Map) return null;
      return (
        pack: pack,
        pngPaths: paths,
        scrims: {
          for (final e in raw.entries)
            if (e.key is String && e.value is num)
              e.key as String: (e.value as num).toDouble(),
        },
      );
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// [storedId]'s scrims as this build's check finds them; false when they
  /// could not be written.
  bool rescrim(String storedId, Map<String, double> scrims) {
    final p = index().where((p) => p.storedId == storedId).firstOrNull;
    if (p == null) return false;
    final text = jsonEncode(scrims);
    final sha = sha256Hex(utf8.encode(text));
    if (sha == p.scrimsSha) return true;
    try {
      final dir = _dir(p.sha256, p.storedId);
      File('${dir.path}/scrims.json.tmp').writeAsStringSync(text);
      File('${dir.path}/scrims.json.tmp').renameSync('${dir.path}/scrims.json');
    } on FileSystemException {
      return false;
    }
    _save([
      for (final e in index())
        e.storedId == storedId ? e._with(scrims: sha) : e,
    ]);
    return true;
  }

  void remove(String storedId) {
    if (staged()?.storedId == storedId) discard();
    final now = index();
    now.where((p) => p.storedId == storedId).forEach(_drop);
    _save([
      for (final p in now)
        if (p.storedId != storedId) p,
    ]);
  }

  void setAside(String storedId, bool on) => _save([
    for (final p in index()) p.storedId == storedId ? p.withAside(on) : p,
  ]);

  void checked(String storedId, int build) => _save([
    for (final p in index()) p.storedId == storedId ? p.withBuild(build) : p,
  ]);

  /// Clears what a crash left half written, and folders the index no
  /// longer lists. Never throws: it runs before the first frame.
  void tidy() {
    try {
      if (!_packs.existsSync()) return;
      final kept = {
        for (final p in [...index(), ?staged()]) _folder(p.sha256, p.storedId),
      };
      for (final d in _packs.listSync().whereType<Directory>()) {
        final name = d.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (!kept.contains(name)) d.deleteSync(recursive: true);
      }
    } on FileSystemException {
      // Tried again at the next start.
    }
  }
}
