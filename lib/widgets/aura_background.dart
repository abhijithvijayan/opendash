import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/custom_background.dart';
import '../theme/dash_theme.dart';

/// Renders the rider's custom background image (preset, URL, or local file)
/// behind the Aura Dual dashboard or lock screen.
class AuraBackgroundLayer extends ConsumerWidget {
  const AuraBackgroundLayer({
    super.key,
    required this.palette,
    this.forLockScreen = false,
  });

  final DashPalette palette;
  final bool forLockScreen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bg = ref.watch(customBackgroundProvider);
    final path = forLockScreen ? bg.effectiveLockImagePath : bg.imagePath;
    final presetBytes = CustomBackgroundNotifier.presetBytesFor(path);
    final isUrl = path != null &&
        (path.startsWith('http://') || path.startsWith('https://') || path.startsWith('data:image/'));
    final isLocalFile =
        !kIsWeb && path != null && path.isNotEmpty && !isUrl && presetBytes == null && File(path).existsSync();

    if (presetBytes == null && !isUrl && !isLocalFile) {
      return Container(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.15),
            radius: 1.15,
            colors: [palette.inkLift, palette.ink],
          ),
        ),
      );
    }

    final adaptive = forLockScreen ? bg.effectiveLockAdaptive : bg.adaptive;
    final tintBase = adaptive?.scrimTint ?? const Color(0xFF070A10);
    final overlayColor = tintBase.withValues(
      alpha: (bg.scrimOpacity * 0.32).clamp(0.12, 0.40),
    );

    final Widget imageWidget = presetBytes != null
        ? Image.memory(
            presetBytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => ColoredBox(color: palette.ink),
          )
        : isUrl
            ? Image.network(
                path,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => ColoredBox(color: palette.ink),
              )
            : Image.file(
                File(path!),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => ColoredBox(color: palette.ink),
              );

    return Stack(
      fit: StackFit.expand,
      children: [
        imageWidget,
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                overlayColor,
                overlayColor.withValues(alpha: (overlayColor.a * 0.7).clamp(0.1, 0.5)),
                overlayColor,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Frosted backing behind the lock screen keypad when Aura or Panda is active.
class LockKeypadBacking extends StatelessWidget {
  const LockKeypadBacking({
    super.key,
    required this.palette,
    this.borderColor,
  });

  final DashPalette palette;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: palette.inkLift.withValues(alpha: 0.86),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: borderColor ?? palette.slate.withValues(alpha: 0.75),
          width: 1.5,
        ),
      ),
    );
  }
}
