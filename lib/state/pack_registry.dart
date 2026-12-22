import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show Alignment, CustomPainter, Rect;

import '../theme/pack_colors.dart';
import '../theme_pack/core_data.dart' show PackCore, groundKey, scrimKey;
import '../theme_pack/pack_format.dart';
import '../themes/engine/theme_api.dart';
import '../themes/pack/pack_theme.dart';
import '../themes/registry.dart'
    show
        classicTheme,
        classicThemeId,
        themeRegistry,
        installedThemes,
        stagedThemes,
        registerGalleryTheme,
        unregisterGalleryTheme;
import 'pack_store.dart';

/// Turns installed packs into themes, and keeps `installedThemes` in step.
abstract final class PackRegistry {
  /// Before anything reads a theme: every installed pack that is not set
  /// aside and whose files still match joins the themes.
  ///
  /// It runs before the first frame of a HOME launcher, so nothing here may
  /// stop it: a pack that cannot be read, or that throws, is left out, and
  /// the files are held to their sizes only. `PackInbox.recheck` verifies
  /// every byte once the dash is up, off the UI thread.
  static bool atBoot({PackStore? store, List<int>? systemClassic}) {
    clear();
    for (final id in PackCore.galleryThemeIds) {
      unregisterGalleryTheme(id);
    }
    if (!registerSystemClassic(systemClassic ?? _systemClassicBytes)) {
      return false;
    }
    try {
      store ??= PackStore.atBoot();
      if (store == null) return true;
      store.tidy();
      // A trial does not outlive the run it was started in.
      store.discard();
      for (final e in store.index()) {
        if (e.setAside) continue;
        try {
          if (load(store, e, verify: false) case final t?) add(t);
        } catch (_) {
          // Left out; the recheck sets it aside and says why.
        }
      }
    } catch (_) {
      // No packs this run rather than no dashboard.
    }
    return true;
  }

  static List<int>? _systemClassicBytes;

  /// Loads Classic from the bundled system pack. A missing, damaged or
  /// refused definition leaves no Classic theme registered, so startup can
  /// enter the theme-independent recovery screen.
  static bool registerSystemClassic(List<int>? bytes) {
    themeRegistry.removeWhere((t) => t.id == classicThemeId);
    _systemClassicBytes = bytes == null ? null : List<int>.unmodifiable(bytes);
    if (bytes == null) return false;
    try {
      final pack = parsePack(bytes, fromSystemClassic: true).pack;
      if (pack == null ||
          !pack.systemClassic ||
          pack.id != classicThemeId ||
          pack.name != 'Classic' ||
          !_hasSystemClassicLayout(pack) ||
          pack.assets.isNotEmpty ||
          !pack.ownPicture) {
        return false;
      }
      final skin = fromPack('classic', pack, const {}, const {});
      if (skin == null || skin.host.validate().isNotEmpty) return false;
      themeRegistry.insert(0, skin);
      return true;
    } catch (_) {
      return false;
    }
  }

  static bool _hasSystemClassicLayout(Pack pack) {
    if (pack.dash is! PackElements) return false;
    final elements = (pack.dash as PackElements).elements;
    final parts = elements.whereType<PackClassic>().toList();
    final names = parts.map((e) => e.name).toSet();
    return elements.length == PackClassic.names.length &&
        parts.length == PackClassic.names.length &&
        names.length == PackClassic.names.length &&
        names.containsAll(PackClassic.names);
  }

  /// The id a staged update of [storedId] is tried under.
  static String nextId(String storedId) => '$storedId@next';

  /// The installed pack's id behind [id] when it is a staged update's.
  static String? stagedFor(String id) =>
      id.endsWith('@next') ? id.substring(0, id.length - 5) : null;

  /// The staged update in [store] as a theme under [nextId], joined to
  /// [stagedThemes]; null when there is none or it does not read.
  static PackTheme? loadStaged(PackStore store) {
    stagedThemes.clear();
    final e = store.staged();
    if (e == null) return null;
    final files = store.read(e);
    final pack = files == null
        ? null
        : parsePack(files.pack, fromGallery: e.gallery).pack;
    if (files == null || pack == null) return null;
    final t = fromPack(
      nextId(e.storedId),
      pack,
      files.pngPaths,
      files.scrims,
      origin: e.origin,
    );
    if (t != null) stagedThemes.add(t);
    return t;
  }

  /// [e] as a theme; null when its files changed, or no longer parse.
  static PackTheme? load(PackStore store, StoredPack e, {bool verify = true}) {
    if (!PackStore.installedId(e.storedId, gallery: e.gallery)) return null;
    final files = store.read(e, verify: verify);
    if (files == null) return null;
    final pack = parsePack(files.pack, fromGallery: e.gallery).pack;
    if (pack == null) return null;
    final galleryTheme = isGalleryThemeId(e.storedId);
    if (galleryTheme && (pack.id != e.storedId || !pack.galleryCopy)) {
      return null;
    }
    return fromPack(
      e.storedId,
      pack,
      files.pngPaths,
      files.scrims,
      origin: e.origin,
    );
  }

  /// [load] with the files read back, hashed and parsed on another thread:
  /// for a pack that has just been written, with the dashboard on screen.
  static Future<PackTheme?> loadOffThread(PackStore store, StoredPack e) async {
    if (!PackStore.installedId(e.storedId, gallery: e.gallery)) return null;
    final read = await _readOffThread(store, e);
    if (read == null) return null;
    final galleryTheme = isGalleryThemeId(e.storedId);
    if (galleryTheme && (read.pack.id != e.storedId || !read.pack.galleryCopy)) {
      return null;
    }
    return fromPack(e.storedId, read.pack, read.pngPaths, read.scrims, origin: e.origin);
  }

  /// [loadStaged], off the UI thread as [loadOffThread] is.
  static Future<PackTheme?> loadStagedOffThread(PackStore store) async {
    stagedThemes.clear();
    final e = store.staged();
    if (e == null) return null;
    final read = await _readOffThread(store, e);
    if (read == null) return null;
    final t = fromPack(nextId(e.storedId), read.pack, read.pngPaths, read.scrims, origin: e.origin);
    if (t != null) {
      stagedThemes
        ..clear()
        ..add(t);
    }
    return t;
  }

  static Future<({Pack pack, Map<String, String> pngPaths, Map<String, double> scrims})?> _readOffThread(PackStore store, StoredPack e) {
    final at = store.root.path;
    return Isolate.run(() {
      final files = PackStore(Directory(at)).read(e);
      final pack = files == null ? null : parsePack(files.pack, fromGallery: e.gallery).pack;
      return files == null || pack == null ? null : (pack: pack, pngPaths: files.pngPaths, scrims: files.scrims);
    });
  }

  /// Official gallery themes keep their public id; other publishers use
  /// `pack:<space>/<id>`.
  static bool isGalleryThemeId(String id) => PackCore.galleryIds.contains(id);

  /// The version of installed gallery theme [id], or zero when it is not
  /// installed.
  static int versionInUse(PackStore? store, String id) {
    final copy = store
        ?.index()
        .where((p) => p.storedId == id && !p.setAside)
        .firstOrNull;
    return copy?.version ?? 0;
  }

  /// An installed pack joins the themes. Official gallery themes keep their
  /// public id, so a newer version replaces the same registry entry.
  static void add(DashSkin skin) {
    if (isGalleryThemeId(skin.id)) {
      registerGalleryTheme(skin);
      return;
    }
    installedThemes.removeWhere((t) => t.id == skin.id);
    installedThemes.add(skin);
  }

  /// [id] leaves the themes; a removed official gallery theme has no local copy.
  static void drop(String id) {
    if (isGalleryThemeId(id)) return unregisterGalleryTheme(id);
    installedThemes.removeWhere((t) => t.id == id);
  }

  static void clear() {
    installedThemes.clear();
    stagedThemes.clear();
  }

  static const _alignments = {
    'topLeft': Alignment.topLeft,
    'topCenter': Alignment.topCenter,
    'topRight': Alignment.topRight,
    'centerLeft': Alignment.centerLeft,
    'center': Alignment.center,
    'centerRight': Alignment.centerRight,
    'bottomLeft': Alignment.bottomLeft,
    'bottomCenter': Alignment.bottomCenter,
    'bottomRight': Alignment.bottomRight,
  };

  /// HostChoices from a pack's names; null when they do not validate.
  static HostChoices? hostOf(PackHost h) {
    final role = PaletteRole.values.asNameMap();
    final host = HostChoices(
      statusStrip: StripEdge.values.byName(h.statusStrip),
      quickControls: QuickControlsPull.values.byName(h.quickControls),
      appsEntry: {for (final e in h.appsEntry) AppsEntry.values.byName(e)},
      telltales: TelltaleAnchor.values.byName(h.telltales),
      nav: NavPlacement.values.byName(h.nav),
      shade: h.shade
          ? ShadeStyle(
              radius: h.shadeRadius,
              fontFamily: h.shadeFamily,
              accent: role[h.shadeAccent],
            )
          : null,
      settingsKey: h.settingsKey,
      strip: StripStyle(
        slots: {for (final name in h.slots.keys) StripSlot.values.byName(name)},
        clear: h.stripClear,
        onCharging: h.stripOnCharging,
      ),
      lock: LockStyle(
        layout: LockLayout.values.byName(h.lockLayout),
        palette: h.lockPalette,
        lightPalette: h.lockPaletteLight,
        keyShape: KeyShape.values.byName(h.lockLook.keyShape),
        slantedSlots: h.lockLook.slantedSlots,
        fontFamily: h.lockLook.fontFamily,
        accent: role[h.lockLook.accent],
        buttonRadius: h.lockLook.buttonRadius,
        filledButtons: h.lockLook.filledButtons,
        upperCase: h.lockLook.upperCase,
        emergencyHeight: h.lockLook.emergencyHeight,
        faceLeft: h.lockLook.faceLeft,
      ),
      settings: SettingsStyle(
        fontFamily: h.settings.fontFamily,
        upperCase: h.settings.upperCase,
        accent: role[h.settings.accent] ?? PaletteRole.bone,
        header: role[h.settings.header] ?? PaletteRole.ash,
        radius: h.settings.radius,
        slanted: h.settings.slanted,
        filled: h.settings.filled,
      ),
      chrome: ChromeStyle(
        fontFamily: h.chromeFamily,
        upperCase: h.chromeUpperCase,
      ),
      volume: switch (h.volume) {
        final v? => VolumeLook(
          style: VolumeStyle.meter,
          at: v.at,
          fontFamily: v.fontFamily,
          accent: role[v.accent],
          onCharging: v.onCharging,
        ),
        null => const VolumeLook(),
      },
      badge: h.badgeTop == null
          ? null
          : BadgePlace(top: h.badgeTop!, onCharging: h.badgeOnCharging),
      noticeAt: h.noticeAt,
    );
    return host.validate().isEmpty ? host : null;
  }

  /// A checked pack as a theme: over Classic, or its own layout. Null for a
  /// base this OpenDash does not have, or when a picture it names is not
  /// among [pngPaths]. [scrims] are the check's: keyed by element path, and
  /// `classic.<region>` and `lock.<region>`.
  static PackTheme? fromPack(
    String storedId,
    Pack pack,
    Map<String, String> pngPaths,
    Map<String, double> scrims, {
    Map<String, Uint8List> pictureBytes = const {},
    String origin = '',
    CustomPainter? Function(DashPalette)? preview,
  }) {
    final layout = pack.dash is PackElements;
    if (pack.dash case PackBase(:final id) when id != 'classic') return null;
    if (pack.systemClassic && storedId != 'classic') return null;
    if (!pack.systemClassic && storedId == 'classic') return null;
    final host = layout ? hostOf(pack.effectiveHost) : null;
    if (layout && host == null) return null;
    // Only packs with `dash.base: classic` use this; a layout pack, including
    // system Classic, carries its own rendered elements.
    final base = pack.systemClassic ? null : classicTheme;
    // [regions]: scrim name to where it lies.
    // [at]: the background it is, whose own strengths come first.
    BackgroundSpec? ground(
      PackGround g,
      PackPalette p,
      Map<String, Rect> regions, {
      Map<String, ProtectedRegion> shapes = const {},
      required String at,
    }) => switch (g) {
      PackSolid(:final color) => BackgroundSpec.solid(
        p.colors.role(color) ?? p.colors.ink,
      ),
      PackGradient(:final colors, :final stops, :final begin, :final end) =>
        BackgroundSpec.gradient(
          [for (final c in colors) p.colors.role(c) ?? p.colors.ink],
          stops: stops,
          begin: _alignments[begin] ?? Alignment.topCenter,
          end: _alignments[end] ?? Alignment.bottomCenter,
        ),
      PackImage(:final asset) =>
        pngPaths[asset] == null && pictureBytes[asset] == null
            ? null
            : ImageBackground(
                pngPaths[asset] ?? '',
                bytes: pictureBytes[asset],
                ink: p.colors.ink,
                scrims: [
                  for (final MapEntry(:key, :value) in regions.entries)
                    if ((
                          scrims[scrimKey(key, groundKey(at, p.id))] ?? scrims[key] ?? 0,
                          (scrims[scrimKey(PackCore.solid(key), groundKey(at, p.id))] ??
                                  scrims[PackCore.solid(key)]) ==
                              1,
                        )
                        case (final s, final solid) when s > 0 || solid)
                      ScrimRegion.shaped(
                        value,
                        s,
                        key.startsWith('lock.')
                            ? key.substring('lock.'.length)
                            : key,
                        shapes[key],
                        halo: (scrims[scrimKey(PackCore.pill(key), groundKey(at, p.id))] ??
                                scrims[PackCore.pill(key)]) !=
                            1,
                        solid: solid,
                      ),
                ],
              ),
    };

    // A layout's scrims are drawn under each element by the theme; core's
    // strip, drawn with no band of its own, has its own.
    final dashRegions = layout
        ? {
            if (pack.effectiveHost.stripClear)
              StripStyle.regionId: StripStyle.band,
          }
        : {for (final r in base!.protectedRegions) 'classic.${r.id}': r.rect};
    final dashShapes = {
      if (!layout)
        for (final r in base!.protectedRegions) 'classic.${r.id}': r,
    };
    final lockRegions = {
      for (final r in PackCore.lockRegionsFor(
        pack.effectiveHost.lockLayout,
        faceLeft: pack.effectiveHost.lockLook.faceLeft,
      ))
        'lock.${r.id}': r.rect,
    };
    final lockShapes = {
      for (final r in PackCore.lockRegionsFor(
        pack.effectiveHost.lockLayout,
        faceLeft: pack.effectiveHost.lockLook.faceLeft,
      ))
        'lock.${r.id}': ProtectedRegion.of(r),
    };
    final grounds = <String, Map<String, BackgroundSpec>>{};
    for (final b in pack.backgrounds) {
      final byPalette = <String, BackgroundSpec>{};
      for (final p in pack.palettes) {
        if (!b.wornWith(p)) continue;
        final g = ground(
          p.light ? b.light : b.dark,
          p,
          dashRegions,
          shapes: dashShapes,
          at: b.id,
        );
        if (g == null) return null;
        byPalette[p.name] = g;
      }
      grounds[b.id] = byPalette;
    }
    final lockGrounds = <String, BackgroundSpec>{};
    if (pack.lock?.background case final b?) {
      for (final p in pack.palettes) {
        final g = ground(
          p.light ? b.light : b.dark,
          p,
          lockRegions,
          shapes: lockShapes,
          at: b.id,
        );
        if (g == null) return null;
        lockGrounds[p.name] = g;
      }
    }
    final lockSetGrounds = <String, Map<String, BackgroundSpec>>{};
    // Scrims a build before this one found have none for the lock: it keeps
    // its ink until the recheck finds them.
    final lockPictures = scrims.containsKey('lock.emergency')
        ? pack.lockPictures
        : const <(PackBackground, PackPalette)>[];
    for (final (b, p) in lockPictures) {
      final g = ground(
          p.light ? b.light : b.dark,
          p,
          lockRegions,
          shapes: lockShapes,
          at: b.id,
        );
      if (g == null) return null;
      (lockSetGrounds[b.id] ??= {})[p.name] = g;
    }
    for (final asset in _elementPictures(pack)) {
      if (pngPaths[asset] == null && pictureBytes[asset] == null) return null;
    }
    return PackTheme(
      id: storedId,
      name: pack.name,
      base: layout ? null : base,
      layout: layout ? pack : null,
      layoutHost: host ?? const HostChoices(),
      pictures: layout ? pngPaths : const {},
      pictureBytes: layout ? pictureBytes : const {},
      scrims: layout ? scrims : const {},
      ownPicture: pack.ownPicture,
      palettes: [
        for (final p in pack.palettes)
          PaletteSpec(p.id, dashThemeOf(p.name, p.colors)),
      ],
      galleryTheme: pack.galleryCopy,
      systemClassic: pack.systemClassic,
      keepsUnderBanner:
          pack.galleryCopy &&
          waiversOf(pack.id).contains(PackWaiver.mustHaveInBannerReach),
      previewOf: preview,
      grounds: grounds,
      backgroundNames: {for (final b in pack.backgrounds) b.id: b.name},
      backgroundPalettes: {
        for (final b in pack.backgrounds)
          if (b.paired) b.id: (dark: b.darkPalette, light: b.lightPalette),
      },
      lockGrounds: lockGrounds,
      lockSetGrounds: lockSetGrounds,
      credits: ThemeCredits(
        author: pack.credits.author,
        license: pack.credits.license,
        note: _creditNote(pack.credits),
      ),
      family: switch (pack.family) {
        final f? => ThemeFamily(f.id, f.name, f.blurb),
        null => null,
      },
      origin: origin,
    );
  }

  /// The pack's note and, under it, everyone whose work it carries: what
  /// Licences shows. An address is text, never opened here.
  static String? _creditNote(PackCredits c) {
    final lines = [
      if (c.note.isNotEmpty) c.note,
      for (final t in c.thirdParty)
        '${t.what}, by ${t.author}. Licence: ${t.license}${t.url.isEmpty ? '' : '. ${t.url}'}',
    ];
    return lines.isEmpty ? null : lines.join('\n\n');
  }

  static Iterable<String> _elementPictures(Pack pack) sync* {
    Iterable<String> walk(List<PackElement> list) sync* {
      for (final e in list) {
        switch (e) {
          case PackImageElement(:final asset):
            yield asset;
          case PackControl():
            yield* walk(e.inner.toList());
          case PackGroup(:final children):
            yield* walk(children);
          case PackPages(:final pages):
            for (final p in pages) {
              yield* walk(p);
            }
          default:
        }
      }
    }

    if (pack.dash case PackElements(:final elements)) yield* walk(elements);
    yield* walk(pack.charging ?? const []);
    yield* walk(pack.lock?.elements ?? const []);
  }
}
