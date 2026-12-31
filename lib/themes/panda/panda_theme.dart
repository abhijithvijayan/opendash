import 'package:flutter/widgets.dart';

import '../engine/theme_api.dart';
import 'panda_lock.dart';
import 'panda_parts.dart';

/// Panda Dash: a bamboo-and-panda themed dual-dial instrument cluster with
/// panda-eared gauges, bamboo power bar, vector panda badge, and bundled
/// bamboo night wallpapers.
class PandaTheme extends DashSkin {
  const PandaTheme();

  @override
  String get id => 'panda';

  @override
  String get name => 'Panda Dash';

  @override
  ThemeCredits get credits => const ThemeCredits(
        author: 'Custom Theme',
        license: 'GPL-3.0',
        note: 'Panda-inspired bamboo theme for OpenDash.',
      );

  static const night = DashTheme(
    name: 'Panda Night',
    ink: Color(0xFF080C0A),
    inkLift: Color(0xFF111815),
    bone: Color(0xFFF4F7F5),
    ash: Color(0xFF94A39B),
    slate: Color(0xFF222E29),
    eco: Color(0xFF4ADE80),
    normal: Color(0xFF38BDF8),
    sport: Color(0xFFFF7A1A),
    hyper: Color(0xFFE84DFF),
    charging: Color(0xFF2DD4BF),
    parked: Color(0xFF7A8B82),
    critical: Color(0xFFFF3B4E),
    warning: Color(0xFFFFC53D),
    brand: Color(0xFF4ADE80),
  );

  static const day = DashTheme(
    name: 'Panda Bamboo Day',
    ink: Color(0xFFF0F5F2),
    inkLift: Color(0xFFFFFFFF),
    bone: Color(0xFF0B110E),
    ash: Color(0xFF47574E),
    slate: Color(0xFFCBD9D1),
    eco: Color(0xFF15803D),
    normal: Color(0xFF1858BD),
    sport: Color(0xFFC2410C),
    hyper: Color(0xFFA6158F),
    charging: Color(0xFF0F766E),
    parked: Color(0xFF64748B),
    critical: Color(0xFFB91C1C),
    warning: Color(0xFF7A5200),
    brand: Color(0xFF15803D),
  );

  @override
  List<PaletteSpec> get palettes => const [
        PaletteSpec('panda-night', night),
        PaletteSpec('panda-day', day),
      ];

  @override
  HostChoices get host => const HostChoices(
        quickControls: QuickControlsPull.topPull,
        appsEntry: {AppsEntry.swipeUp, AppsEntry.clusterKey},
        telltales: TelltaleAnchor.statusLeft,
        nav: NavPlacement.bar,
        shade: ShadeStyle(radius: 20, accent: PaletteRole.brand),
        badge: BadgePlace(top: 132, onCharging: true),
      );

  @override
  ThemeTour get tour => const ThemeTour(
        mode: 'the panda badge',
        shortcutKey: true,
      );

  @override
  List<ProtectedRegion> get protectedRegions => const [
        ProtectedRegion(
          'power',
          Rect.fromLTWH(
            PandaLayout.leftDialLeft,
            PandaLayout.powerBarTop,
            PandaLayout.bottomBarWidth,
            PandaLayout.powerBarHeight,
          ),
          kind: RegionKind.gauge,
        ),
        ProtectedRegion(
          'speed-dial',
          Rect.fromLTWH(
            PandaLayout.leftDialLeft,
            PandaLayout.dialTop,
            PandaLayout.dialSize,
            PandaLayout.dialSize,
          ),
          kind: RegionKind.gauge,
        ),
        ProtectedRegion(
          'bridge',
          Rect.fromLTWH(
            PandaLayout.bridgeLeft,
            PandaLayout.bridgeTop,
            PandaLayout.bridgeWidth,
            PandaLayout.bridgeHeight,
          ),
        ),
        ProtectedRegion(
          'battery-dial',
          Rect.fromLTWH(
            PandaLayout.rightDialLeft,
            PandaLayout.dialTop,
            PandaLayout.dialSize,
            PandaLayout.dialSize,
          ),
          kind: RegionKind.gauge,
        ),
        ProtectedRegion(
          'bottom-bar',
          Rect.fromLTWH(
            PandaLayout.leftDialLeft,
            PandaLayout.bottomBarTop,
            PandaLayout.bottomBarWidth,
            PandaLayout.bottomBarHeight,
          ),
        ),
      ];

  @override
  Widget buildCluster(ClusterKit kit) => _PandaCluster(kit);

  @override
  Widget buildLockFace(LockKit kit) => PandaLockFace(kit);

  @override
  CustomPainter preview(DashPalette p) => PandaPreview(p);
}

class _PandaCluster extends StatelessWidget {
  const _PandaCluster(this.kit);
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: PandaBackgroundLayer(palette: kit.palette),
        ),
        Positioned(
          left: PandaLayout.leftDialLeft,
          top: PandaLayout.powerBarTop,
          width: PandaLayout.bottomBarWidth,
          height: PandaLayout.powerBarHeight,
          child: RepaintBoundary(child: PandaPowerBar(kit: kit)),
        ),
        Positioned(
          left: PandaLayout.leftDialLeft,
          top: PandaLayout.dialTop,
          width: PandaLayout.dialSize,
          height: PandaLayout.dialSize,
          child: RepaintBoundary(child: PandaSpeedDial(kit: kit)),
        ),
        Positioned(
          left: PandaLayout.bridgeLeft,
          top: PandaLayout.bridgeTop,
          width: PandaLayout.bridgeWidth,
          height: PandaLayout.bridgeHeight,
          child: RepaintBoundary(child: PandaCenterBridge(kit: kit)),
        ),
        Positioned(
          left: PandaLayout.rightDialLeft,
          top: PandaLayout.dialTop,
          width: PandaLayout.dialSize,
          height: PandaLayout.dialSize,
          child: RepaintBoundary(child: PandaBatteryDial(kit: kit)),
        ),
        Positioned(
          left: PandaLayout.bridgeLeft,
          top: PandaLayout.bridgeTop + 76,
          child: kit.modePicker(size: const Size(PandaLayout.bridgeWidth, 220)),
        ),
        Positioned(
          left: PandaLayout.leftDialLeft,
          top: PandaLayout.bottomBarTop,
          width: PandaLayout.bottomBarWidth,
          height: PandaLayout.bottomBarHeight,
          child: RepaintBoundary(child: PandaBottomBar(kit: kit)),
        ),
      ],
    );
  }
}
