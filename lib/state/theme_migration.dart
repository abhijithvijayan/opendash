import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import '../services/analytics_logger.dart';
import '../services/build_info.dart';
import '../services/prefs_service.dart';
import '../theme_pack/pack_format.dart';
import 'pack_store.dart';
import 'pack_inbox.dart' show judgePicturesOffThread;

/// Moves themes selected by riders on pre-gallery builds into durable app
/// storage before the old APK assets disappear. The tiny source packs are
/// generated from opendash-themes at build time; this path is local and does
/// not depend on Wi-Fi or on the companion being available.
abstract final class ThemeMigration {
  static const version = 1;
  static const manifestAsset = 'assets/theme-migrations/manifest.json';
  static const _assetRoot = 'assets/theme-migrations';

  /// Copies every selected built-in gallery theme for every saved rider.
  /// Existing installs and deliberate set-aside entries are left as they are.
  /// Any failure leaves the migration marker unset, so the next start retries.
  static Future<void> atBoot({AssetBundle? bundle, PackStore? store}) async {
    if (PrefsService.getInt(PrefsKeys.themeMigration, 0) >= version) return;
    var complete = true;
    try {
      final ids = savedThemeIds();
      if (ids.isEmpty) {
        PrefsService.setInt(PrefsKeys.themeMigration, version);
        return;
      }
      store ??= PackStore.atBoot();
      if (store == null) return;
      final assets = bundle ?? rootBundle;
      final manifestRaw = jsonDecode(await assets.loadString(manifestAsset));
      final entries = manifestRaw is Map ? manifestRaw['themes'] : null;
      if (manifestRaw is! Map ||
          manifestRaw['version'] != version ||
          entries is! Map) {
        throw const FormatException('bad migration manifest');
      }
      for (final id in ids) {
        if (store.index().any((p) => p.storedId == id)) continue;
        final info = entries[id];
        if (info is! Map ||
            info['version'] is! int ||
            info['sha256'] is! String) {
          complete = false;
          logEvent('theme', 'migration_failed', {
            'id': id,
            'reason': 'missing_asset',
          });
          continue;
        }
        final raw = await assets.load('$_assetRoot/$id.odtheme');
        final bytes = Uint8List.sublistView(raw);
        if (sha256Hex(bytes) != info['sha256']) {
          complete = false;
          logEvent('theme', 'migration_failed', {
            'id': id,
            'reason': 'asset_hash',
          });
          continue;
        }
        final parsed = parsePack(bytes, fromGallery: true);
        final pack = parsed.pack;
        if (pack == null ||
            pack.id != id ||
            pack.version != info['version'] ||
            pack.assets.isNotEmpty ||
            !pack.galleryCopy) {
          complete = false;
          logEvent('theme', 'migration_failed', {
            'id': id,
            'reason': 'asset_format',
          });
          continue;
        }
        final judged = await judgePicturesOffThread(pack, const {});
        if (judged.refusal != null) {
          complete = false;
          logEvent('theme', 'migration_failed', {
            'id': id,
            'reason': 'asset_check',
          });
          continue;
        }
        final failure = store.write(
          id,
          bytes,
          const {},
          judged.scrims,
          name: pack.name,
          version: pack.version,
          origin: 'Gallery',
          build: BuildInfo.number ?? 0,
          gallery: true,
        );
        if (failure != null) {
          complete = false;
          logEvent('theme', 'migration_failed', {'id': id, 'reason': 'store'});
          continue;
        }
        logEvent('theme', 'migration_restored', {
          'id': id,
          'version': pack.version,
        });
      }
    } catch (error) {
      complete = false;
      logEvent('theme', 'migration_failed', {
        'reason': error.runtimeType.toString(),
      });
    }
    if (complete) PrefsService.setInt(PrefsKeys.themeMigration, version);
  }

  /// Gallery themes named by the active choice or by a saved previous choice
  /// (`ThemeChoice.others`), across all scooter rider namespaces. Reading the
  /// raw JSON keeps this independent of which profile is currently active.
  static Set<String> savedThemeIds() {
    final ids = <String>{};
    void add(Object? id) {
      if (id is String && PackCore.galleryIds.contains(id)) ids.add(id);
    }

    for (final rider in PrefsService.riderNamespaces) {
      final raw = PrefsService.getStringForRider(
        rider,
        PrefsKeys.themeChoice,
        '',
      );
      var hasChoice = false;
      if (raw.isNotEmpty) {
        try {
          final choice = jsonDecode(raw);
          if (choice is Map) {
            hasChoice = true;
            add(choice['theme']);
            final others = choice['others'];
            if (others is Map) {
              for (final entry in others.entries) {
                add(entry.key);
                if (entry.value is Map) add((entry.value as Map)['theme']);
              }
            }
          }
        } on FormatException {
          // The legacy theme key below can still identify an old selection.
        }
      }
      if (!hasChoice) {
        add(PrefsService.getStringForRider(rider, PrefsKeys.theme, ''));
      }
    }
    return ids;
  }
}
