import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/app_surface.dart';
import '../../state/dash_snapshot.dart';

/// Behind the Apps sheet: over the dash, its blurred still (or a plain dim
/// until it is taken); over another app, a dark tint and nothing else.
class AppsSheetBackdrop extends ConsumerWidget {
  const AppsSheetBackdrop({super.key, required this.surface, this.onTap});
  final AppSurface surface;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = surface == AppSurface.dash ? ref.watch(dashSnapshotProvider) : null;
    return GestureDetector(
      key: const ValueKey('apps-sheet-backdrop'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (snapshot != null) RawImage(image: snapshot, fit: BoxFit.cover, filterQuality: FilterQuality.low),
          ColoredBox(color: Colors.black.withValues(alpha: surface == AppSurface.overlay ? 0.45 : (snapshot == null ? 0.7 : 0.45))),
        ],
      ),
    );
  }
}
