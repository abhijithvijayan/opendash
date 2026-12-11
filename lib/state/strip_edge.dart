import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../themes/engine/theme_api.dart' show StripEdge;
import 'active_theme.dart';
import 'overlay_state.dart';
import 'screen_state.dart';

/// The status strip lies along the bottom edge now: on the dashboard of a
/// theme that puts it there (`StripEdge.bottom`), with no full-screen page
/// over it, and on its own charging face when it asks (`StripStyle.onCharging`).
/// The lock screen and every page keep core's layout, strip at the top.
final stripAtBottomProvider = Provider<bool>((ref) {
  final host = ref.watch(activeSkinProvider.select((t) => (t.host.statusStrip == StripEdge.bottom, t.host.strip.onCharging || t.host.statusOnCharging)));
  if (!host.$1 || ref.watch(overlayTitleProvider) != null) return false;
  return switch (ref.watch(screenStateProvider)) {
    ScreenState.parked || ScreenState.ready || ScreenState.riding => true,
    ScreenState.charging => host.$2,
    _ => false,
  };
});

/// Footer tell-tales are replaced by the standard strip on full-screen pages.
final footerSignalsProvider = Provider<bool>(
  (ref) =>
      ref.watch(stripAtBottomProvider) &&
      ref.watch(activeSkinProvider.select((t) => t.host.footerSignals)),
);
/// Core's strip is drawn with no band of its own, over the theme's ground.
final stripClearProvider = Provider<bool>((ref) => ref.watch(stripAtBottomProvider) && ref.watch(activeSkinProvider.select((t) => t.host.strip.clear)));
