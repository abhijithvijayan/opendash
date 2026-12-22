import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../theme_pack/pack_format.dart';
import '../themes/pack/pack_theme.dart';
import 'pack_inbox.dart';
import 'pack_registry.dart';
import 'pack_store.dart';
import 'riding_lockout.dart';
import 'theme_migration.dart';
import 'theme_states.dart';
import 'gallery_state.dart' show galleryPackSpace;
import 'theme_trial.dart';
import 'toast_state.dart';

/// A gallery theme this build carries (`assets/theme-migrations`), checked
/// against the build's manifest: offered when the gallery cannot be reached,
/// so a rider on a stalled network still has more than Classic.
class BundledTheme {
  const BundledTheme(
    this.id,
    this.name,
    this.author,
    this.bytes,
    this.preview, {
    this.picture,
  });
  final String id, name, author;
  final Uint8List bytes;

  /// Drawn on its card when there is no [picture]; never registered.
  final PackTheme? preview;

  /// The gallery's own picture of this version, when the build has it.
  final Uint8List? picture;
}

/// The carried gallery themes, in the gallery's order; empty when the build
/// carries none or its manifest does not read.
final bundledThemesProvider = FutureProvider<List<BundledTheme>>(
  (ref) => loadBundledThemes(rootBundle),
);

Future<List<BundledTheme>> loadBundledThemes(AssetBundle assets) async {
  try {
    final manifest = jsonDecode(
      await assets.loadString(ThemeMigration.manifestAsset),
    );
    final entries = manifest is Map ? manifest['themes'] : null;
    if (entries is! Map) return const [];
    final out = <BundledTheme>[];
    for (final id in PackCore.galleryThemeIds) {
      final info = entries[id];
      if (info is! Map || info['sha256'] is! String) continue;
      final raw = await assets.load('assets/theme-migrations/$id.odtheme');
      final bytes = Uint8List.sublistView(raw);
      if (sha256Hex(bytes) != info['sha256']) continue;
      final pack = parsePack(bytes, fromGallery: true).pack;
      if (pack == null || pack.id != id || pack.assets.isNotEmpty) continue;
      Uint8List? picture;
      try {
        picture = Uint8List.sublistView(
          await assets.load('assets/theme-migrations/$id.png'),
        );
      } catch (_) {}
      out.add(
        BundledTheme(
          id,
          pack.name,
          pack.credits.author,
          bytes,
          PackRegistry.fromPack('pack:bundled/$id', pack, const {}, const {}),
          picture: picture,
        ),
      );
    }
    return out;
  } catch (e) {
    logEvent('theme', 'bundled_unreadable', {'error': e.runtimeType.toString()});
    return const [];
  }
}

/// Whether [id] is on the scooter already (and not set aside).
bool bundledInstalled(String id, PackStore? store) =>
    store?.index().any((p) => p.storedId == id && !p.setAside) ?? false;

/// Adds a carried theme as the gallery's Get does, then its trial.
Future<void> addBundled(Ref ref, BundledTheme b) async {
  final v = ref.read(vehicleProvider);
  if (ref.read(ridingLockoutProvider) || v.locked || !v.provenStopped) {
    ref.read(toastProvider.notifier).show('Stop to add a theme');
    return;
  }
  final got = await ref
      .read(packInboxProvider.notifier)
      .installBytes(
        b.bytes,
        space: galleryPackSpace,
        sourceName: 'Gallery',
        gallery: true,
      );
  if (!ref.mounted || got == null) return;
  logEvent('theme', 'bundled_added', {'id': b.id});
  ref.read(installedThemesProvider.notifier).changed();
  ref.read(themeTrialProvider.notifier).start(got.id, source: 'bundled');
}

/// [addBundled] for a widget.
final addBundledProvider = Provider<Future<void> Function(BundledTheme)>(
  (ref) => (b) => addBundled(ref, b),
);

/// The gallery's picture of [id] as the build carries it; null while the
/// carried themes load or when there is none.
final bundledPictureProvider = Provider.family<Uint8List?, String>(
  (ref, id) => ref
      .watch(bundledThemesProvider)
      .value
      ?.where((b) => b.id == id)
      .firstOrNull
      ?.picture,
);
