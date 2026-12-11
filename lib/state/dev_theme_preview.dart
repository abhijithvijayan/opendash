import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/picture_codec.dart';
import '../state/pack_inbox.dart' show judgePicturesOffThread;
import '../state/pack_registry.dart';
import '../theme_pack/pack_format.dart';
import '../theme_pack/picture_check.dart';
import '../themes/pack/pack_theme.dart';

class DevThemePreview {
  const DevThemePreview({
    this.theme,
    this.fileName,
    this.error,
    this.loading = false,
  });

  final PackTheme? theme;
  final String? fileName, error;
  final bool loading;
}

final devThemePreviewProvider =
    NotifierProvider<DevThemePreviewNotifier, DevThemePreview>(
      DevThemePreviewNotifier.new,
    );

class DevThemePreviewNotifier extends Notifier<DevThemePreview> {
  @override
  DevThemePreview build() => const DevThemePreview();

  Future<void> load(String fileName, Uint8List bytes) async {
    state = const DevThemePreview(loading: true);
    final parsed = parsePack(bytes);
    final pack = parsed.pack;
    if (pack == null) {
      state = DevThemePreview(error: parsed.refusals.take(5).join('\n'));
      return;
    }

    final codec = ref.read(pictureCodecProvider);
    final pixels = <String, PackPicture>{};
    final images = <String, Uint8List>{};
    for (final MapEntry(:key, :value) in pack.assets.entries) {
      final room = pictureRoom(pack, key);
      final coded = await codec.recode(
        value.data,
        size: room.size,
        fit: room.fit,
      );
      if (!ref.mounted) return;
      if (coded == null) {
        state = DevThemePreview(error: 'The picture "$key" could not be read.');
        return;
      }
      pixels[key] = coded.rgba;
      images[key] = coded.png;
    }

    final judged = await judgePicturesOffThread(pack, pixels);
    if (!ref.mounted) return;
    if (judged.refusal case final refusal?) {
      state = DevThemePreview(error: refusal.toString());
      return;
    }
    final theme = PackRegistry.fromPack(
      'preview-${pack.id}',
      pack,
      const {},
      judged.scrims,
      pictureBytes: images,
      origin: 'Local preview',
    );
    if (theme == null) {
      state = const DevThemePreview(
        error: 'This pack needs a base theme this build does not have.',
      );
      return;
    }
    state = DevThemePreview(theme: theme, fileName: fileName);
  }

  void clear() => state = const DevThemePreview();
}
