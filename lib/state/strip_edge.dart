import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../themes/engine/theme_api.dart' show StripEdge;
import 'active_theme.dart';
import 'overlay_state.dart';
import 'screen_state.dart';

/// Full-screen overlays always use the top strip.
final stripAtBottomProvider = Provider<bool>((ref) {
  final host = ref.watch(activeSkinProvider.select((theme) => theme.host));
  if (host.statusStrip != StripEdge.bottom ||
      ref.watch(overlayTitleProvider) != null) {
    return false;
  }
  return switch (ref.watch(screenStateProvider)) {
    ScreenState.parked || ScreenState.ready || ScreenState.riding => true,
    ScreenState.charging => host.statusOnCharging,
    _ => false,
  };
});

/// Footer tell-tales are replaced by the standard strip on full-screen pages.
final footerSignalsProvider = Provider<bool>(
  (ref) =>
      ref.watch(stripAtBottomProvider) &&
      ref.watch(activeSkinProvider.select((t) => t.host.footerSignals)),
);
