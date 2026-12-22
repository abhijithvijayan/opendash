import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../state/format_settings.dart';
import '../../state/strip_edge.dart';
import '../../state/theme_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../widgets/controls/apps_swipe_zone.dart';
import '../../widgets/indicators/telltale_strip.dart';
import '../../widgets/overlays/alert_overlay.dart';
import '../../widgets/overlays/call_overlay.dart';
import '../../widgets/overlays/nav_bar.dart';
import '../../theme/tokens.dart';
import '../../widgets/gauges/speed_dial.dart' show DialMark;
import '../../state/active_theme.dart';
import '../../state/ground.dart';
import '../../themes/registry.dart' show classicTheme;
import '../../themes/engine/core_kit.dart';
import '../../themes/engine/wallpaper_glass.dart' show GlassScope, haloShadows;
import '../../themes/engine/theme_api.dart';

import '../../widgets/status_bar/status_bar.dart';

/// The host frame of the riding and parked dashboard: core's background,
/// the active theme's cluster, then the parts every theme shares (the Apps
/// entry, the nav bar), which core places from the theme's host choices.
/// The tell-tales are core's too, but drawn above the quick controls
/// ([HostTelltales], `main.dart`). Every safety layer is above this.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  /// A theme that throws here hands over to Classic (`ThemeFailure`); one
  /// that throws deeper, while building or painting, is caught by the error
  /// handler the same way.
  Widget _cluster(BuildContext context, WidgetRef ref, DashSkin skin, DashPalette palette, BackgroundSpec ground) {
    try {
      return skin.buildCluster(CoreKit(palette, ground: ground));
    } catch (e) {
      if (skin.id == 'classic') rethrow;
      Future.microtask(() {
        if (context.mounted) ref.read(themeFailureProvider.notifier).fail(skin, e);
      });
      return const SizedBox.shrink();
    }
  }

  /// Classic's boot-button row; the charging screen puts its own there.
  static double get trunkTop {
    final classic = classicTheme as PackTheme;
    final elements = (classic.layout!.dash as PackElements).elements;
    return elements.whereType<PackClassic>().firstWhere((e) => e.name == 'leftKeys').rect.top;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skin = ref.watch(activeSkinProvider);
    final palette = ref.watch(uiThemeProvider);
    final ground = ref.watch(groundProvider);
    // With the strip at the bottom the swipe into Apps is on the strip
    // (`main.dart`), and the top band keeps the turn signals and tell-tales.
    final bottom = ref.watch(stripAtBottomProvider);
    return GlassScope(
      child: Stack(
      children: [
        // The canvas is already painted in the palette's ink.
        if (!(ground is SolidBackground && ground.color == palette.ink)) Positioned.fill(child: BackgroundLayer(ground)),

