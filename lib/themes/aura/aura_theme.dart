import 'package:flutter/widgets.dart';

import '../engine/theme_api.dart';
import 'aura_lock.dart';
import 'aura_parts.dart';

/// Aura Dual: a dual-dial instrument cluster with custom background image
/// support and adaptive scrim/color extraction.
class AuraTheme extends DashSkin {
  const AuraTheme();

  @override
  String get id => 'aura';

  @override
  String get name => 'Aura Dual';

  @override
  ThemeCredits get credits => const ThemeCredits(
        author: 'Custom Theme',
        license: 'GPL-3.0',
        note: 'Dual-dial adaptive background theme for OpenDash.',
      );

  static const night = DashTheme(
    name: 'Aura Night',
    ink: Color(0xFF070A10),
    inkLift: Color(0xFF121824),
    bone: Color(0xFFF3F6FA),
    ash: Color(0xFF94A3B8),
    slate: Color(0xFF243044),
    eco: Color(0xFF34D399),
    normal: Color(0xFF38BDF8),
    sport: Color(0xFFFF7A1A),
    hyper: Color(0xFFE84DFF),
    charging: Color(0xFF2DD4BF),
    parked: Color(0xFF7A8699),
    critical: Color(0xFFFF3B4E),
    warning: Color(0xFFFFC53D),
    brand: Color(0xFF38BDF8),
  );

  static const day = DashTheme(
    name: 'Aura Day',
    ink: Color(0xFFEFF3F8),
    inkLift: Color(0xFFFFFFFF),
    bone: Color(0xFF0D131D),
    ash: Color(0xFF475569),
    slate: Color(0xFFCBD5E1),
    eco: Color(0xFF15803D),
    normal: Color(0xFF1858BD),
    sport: Color(0xFFC2410C),
    hyper: Color(0xFFA6158F),
    charging: Color(0xFF0F766E),
    parked: Color(0xFF64748B),
    critical: Color(0xFFB91C1C),
    warning: Color(0xFF7A5200),
    brand: Color(0xFF1858BD),
  );

  @override
  List<PaletteSpec> get palettes => const [
        PaletteSpec('aura-night', night),
        PaletteSpec('aura-day', day),
      ];

  @override
  HostChoices get host => const HostChoices(
        quickControls: QuickControlsPull.topPull,
        appsEntry: {AppsEntry.swipeUp, AppsEntry.clusterKey},
        telltales: TelltaleAnchor.statusLeft,
        nav: NavPlacement.bar,
        shade: ShadeStyle(radius: 18, accent: PaletteRole.brand),
      );

  @override
  ThemeTour get tour => const ThemeTour(
        mode: 'the center mode badge',
        shortcutKey: true,
      );

  @override
  List<ProtectedRegion> get protectedRegions => const [
        ProtectedRegion(
          'power',
          Rect.fromLTWH(
            AuraLayout.leftDialLeft,
            AuraLayout.powerBarTop,
            AuraLayout.bottomBarWidth,
            AuraLayout.powerBarHeight,
          ),
          kind: RegionKind.gauge,
        ),
        ProtectedRegion(
          'speed-dial',
          Rect.fromLTWH(
            AuraLayout.leftDialLeft,
            AuraLayout.dialTop,
            AuraLayout.dialSize,
            AuraLayout.dialSize,
          ),
          kind: RegionKind.gauge,
        ),
        ProtectedRegion(
          'bridge',
          Rect.fromLTWH(
            AuraLayout.bridgeLeft,
            AuraLayout.bridgeTop,
            AuraLayout.bridgeWidth,
            AuraLayout.bridgeHeight,
          ),
        ),
        ProtectedRegion(
          'battery-dial',
          Rect.fromLTWH(
            AuraLayout.rightDialLeft,
            AuraLayout.dialTop,
            AuraLayout.dialSize,
            AuraLayout.dialSize,
          ),
          kind: RegionKind.gauge,
        ),
        ProtectedRegion(
          'bottom-bar',
          Rect.fromLTWH(
            AuraLayout.leftDialLeft,
            AuraLayout.bottomBarTop,
            AuraLayout.bottomBarWidth,
            AuraLayout.bottomBarHeight,
          ),
        ),
      ];

  @override
  Widget buildCluster(ClusterKit kit) => _AuraCluster(kit);

  @override
  Widget buildLockFace(LockKit kit) => AuraLockFace(kit);

  @override
  CustomPainter preview(DashPalette p) => AuraPreview(p);
}

class _AuraCluster extends StatelessWidget {
  const _AuraCluster(this.kit);
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: AuraBackgroundLayer(palette: kit.palette),
        ),
        Positioned(
          left: AuraLayout.leftDialLeft,
          top: AuraLayout.powerBarTop,
          width: AuraLayout.bottomBarWidth,
          height: AuraLayout.powerBarHeight,
          child: RepaintBoundary(child: AuraPowerBar(kit: kit)),
        ),
        Positioned(
          left: AuraLayout.leftDialLeft,
          top: AuraLayout.dialTop,
          width: AuraLayout.dialSize,
          height: AuraLayout.dialSize,
          child: RepaintBoundary(child: AuraSpeedDial(kit: kit)),
        ),
        Positioned(
          left: AuraLayout.bridgeLeft,
          top: AuraLayout.bridgeTop,
          width: AuraLayout.bridgeWidth,
          height: AuraLayout.bridgeHeight,
          child: RepaintBoundary(child: AuraCenterBridge(kit: kit)),
        ),
        Positioned(
          left: AuraLayout.rightDialLeft,
          top: AuraLayout.dialTop,
          width: AuraLayout.dialSize,
          height: AuraLayout.dialSize,
          child: RepaintBoundary(child: AuraBatteryDial(kit: kit)),
        ),
        Positioned(
          left: AuraLayout.bridgeLeft,
          top: AuraLayout.bridgeTop + 76,
          child: kit.modePicker(size: const Size(AuraLayout.bridgeWidth, 224)),
        ),
        Positioned(
          left: AuraLayout.leftDialLeft,
          top: AuraLayout.bottomBarTop,
          width: AuraLayout.bottomBarWidth,
          height: AuraLayout.bottomBarHeight,
          child: RepaintBoundary(child: AuraBottomBar(kit: kit)),
        ),
      ],
    );
  }
}
