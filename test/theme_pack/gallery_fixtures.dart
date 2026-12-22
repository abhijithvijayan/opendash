import 'dart:convert';
import 'dart:io';

import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/pack/pack_theme.dart';

/// Test themes are assembled from the sibling opendash-themes checkout, or
/// from the checkout CI places at `opendash-themes/`.
abstract final class GalleryFixtures {
  static Directory? _directory;

  static Directory get directory {
    final cached = _directory;
    if (cached != null && cached.existsSync()) return cached;
    final env = Platform.environment['OPENDASH_THEME_PACKS'];
    final candidates = [
      if (env != null && env.isNotEmpty) Directory(env),
      Directory('../opendash-themes/build/packs'),
      Directory('opendash-themes/build/packs'),
    ];
    for (final dir in candidates) {
      if (dir.existsSync()) return _directory = dir;
    }
    throw StateError(
      'Theme fixtures are missing. Assemble opendash-themes/tool with `dart run bin/gallery.dart assemble`.',
    );
  }

  static List<int> bytes(String id, {int? version}) {
    final files =
        directory
            .listSync()
            .whereType<File>()
            .where(
              (f) =>
                  RegExp('^${RegExp.escape(id)}-[0-9]+\\.odtheme\$')
                      .hasMatch(f.uri.pathSegments.last),
            )
            .where((f) => version == null || _version(f) == version)
            .toList()
          ..sort((a, b) => _version(b).compareTo(_version(a)));
    if (files.isEmpty) {
      throw StateError(
        'Theme $id${version == null ? '' : ' v$version'} is missing from ${directory.path}.',
      );
    }
    return files.first.readAsBytesSync();
  }

  static int _version(File f) =>
      int.parse(RegExp(r'-(\d+)\.odtheme$').firstMatch(f.path)!.group(1)!);

  static PackTheme theme(String id, {String? asId}) {
    final parsed = parsePack(bytes(id), fromGallery: true);
    if (parsed.pack == null) {
      throw StateError(
        'Gallery theme $id failed to parse: ${parsed.refusals.join('; ')}',
      );
    }
    final t = PackRegistry.fromPack(
      asId ?? id,
      parsed.pack!,
      const {},
      const {},
      origin: 'Gallery',
    );
    if (t == null) throw StateError('Gallery theme $id did not build.');
    return t;
  }

  static void loadIntoRegistry() {
    for (final id in PackCore.galleryThemeIds) {
      PackRegistry.add(theme(id));
    }
  }

  static Map<String, dynamic> json(String id, {int? version}) =>
      jsonDecode(utf8.decode(bytes(id, version: version)))
          as Map<String, dynamic>;
}
