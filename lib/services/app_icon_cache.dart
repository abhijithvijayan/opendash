import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'platform_provider.dart';
import 'platform_service.dart';

/// Turns the PNG Kotlin drew into an image; replaced in tests, where the
/// engine's decoder does not run.
final appIconDecoderProvider = Provider<Future<ui.Image> Function(Uint8List png)>((_) => _decode);

Future<ui.Image> _decode(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

final appIconCacheProvider = Provider<AppIconCache>((ref) {
  final cache = AppIconCache(ref.read(platformServiceProvider), ref.read(appIconDecoderProvider));
  ref.onDispose(cache.dispose);
  return cache;
});

/// Apps' own icons, decoded once and kept in memory, never on disk (the
/// head unit's storage wears with every write): about 15 KB each at the
/// sheet's size. Loaded when first shown; a tile shows a placeholder
/// until then, never a wait. An app replaced reloads, one removed drops.
class AppIconCache extends ChangeNotifier {
  AppIconCache(this._platform, this._decode) {
    try {
      _changes = _platform.packageChanges.listen(_changed);
    } catch (_) {}
  }

  final PlatformService _platform;
  final Future<ui.Image> Function(Uint8List png) _decode;
  final _images = <String, ui.Image>{};
  final _loading = <String, Future<ui.Image?>>{};
  StreamSubscription<PackageChange>? _changes;
  bool _disposed = false;

  int get count => _images.length;

  /// Every load in flight, for a test to wait on.
  Future<void> get pending => Future.wait(_loading.values.toList());

  ui.Image? peek(String pkg) => _images[pkg];

  Future<ui.Image?> load(String pkg) {
    final have = _images[pkg];
    if (have != null) return SynchronousFuture(have);
    // A block, not an arrow: whenComplete would wait on the future it removes.
    return _loading[pkg] ??= _fetch(pkg).whenComplete(() {
      _loading.remove(pkg);
    });
  }

  Future<ui.Image?> _fetch(String pkg) async {
    try {
      final png = await _platform.appIconSized(pkg);
      if (png == null || _disposed) return null;
      final image = await _decode(png);
      if (_disposed) {
        image.dispose();
        return null;
      }
      _images.remove(pkg)?.dispose();
      _images[pkg] = image;
      notifyListeners();
      return image;
    } catch (_) {
      return null;
    }
  }

  void evict(String pkg) {
    final image = _images.remove(pkg);
    if (image == null) return;
    image.dispose();
    if (!_disposed) notifyListeners();
  }

  void _changed(PackageChange c) {
    switch (c.action) {
      case 'removed':
        evict(c.package);
      case 'replaced':
        if (!_images.containsKey(c.package)) return;
        evict(c.package);
        unawaited(load(c.package));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _changes?.cancel();
    for (final i in _images.values) {
      i.dispose();
    }
    _images.clear();
    super.dispose();
  }
}
