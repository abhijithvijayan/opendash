import 'package:flutter/widgets.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import 'classic_layout_fixture.dart';
import '../helpers/apex.dart';

/// Test-only themes for the host choices no registered theme uses yet, so
/// conformance runs every scene with each of them. Both place Classic's parts.

/// The status strip along the bottom edge. The top 72 px are core's (turn
/// signals in the corners, tell-tales from the left); the cluster lives in
/// 72..696, Classic's trip strip right above the status strip, and the next
/// turn in the widget column, since a nav bar would lie on the trip strip.
class BottomStripTheme extends DashSkin {
  const BottomStripTheme({this.nav = NavPlacement.cluster});
  final NavPlacement nav;

  static const lift = 36.0;
  static const tripTop = 768 - 72 - 72.0;

  @override
  String get id => 'test-bottom-strip';
  @override
  String get name => 'Bottom strip';
  @override
  List<PaletteSpec> get palettes => classicTheme.palettes;
  @override
  List<ProtectedRegion> get protectedRegions => const [];
  @override
  HostChoices get host => HostChoices(statusStrip: StripEdge.bottom, nav: nav);

  @override
  Widget buildCluster(ClusterKit kit) => Stack(
    children: [
      Positioned(
        left: ClassicLayout.dialLeft,
        top: ClassicLayout.dialTop - lift,
        child: kit.classic.speedDial(),
      ),
      Positioned(
        left: ClassicLayout.dialLeft,
        width: ClassicLayout.dialWidth,
        top: ClassicLayout.powerBarTop - lift,
        child: kit.classic.powerBar(),
      ),
      Positioned(
        left: ClassicLayout.dialLeft,
        width: ClassicLayout.dialWidth,
        top: ClassicLayout.wordmarkTop - lift,
        child: kit.classic.stateWordmark(),
      ),
      Positioned(
        left: ClassicLayout.leftColumn,
        bottom: 768 - ClassicLayout.ladderBottom + lift,
        child: kit.classic.modeLadder(),
      ),
      Positioned(
        left: ClassicLayout.trunkLeft,
        top: ClassicLayout.trunkTop - lift,
        child: kit.classic.trunk(),
      ),
      Positioned(
        left: ClassicLayout.shortcutLeft,
        top: ClassicLayout.trunkTop - lift,
        child: kit.classic.shortcutKey(),
      ),
      Positioned(
        left: ClassicLayout.leftColumn,
        top: ClassicLayout.trunkTop - lift + 100,
        child: kit.classic.resumeProjection(),
      ),
      Positioned(
        left: ClassicLayout.panelLeft,
        top: ClassicLayout.panelTop - lift,
        width: 300,
        height: 560,
        child: nav == NavPlacement.cluster
            ? kit.nav(
                (context, n) =>
                    n.active ? _NavCard(kit, n) : kit.classic.widgetPages(),
              )
            : kit.classic.widgetPages(),
      ),
      Positioned(
        left: 0,
        right: 0,
        top: tripTop,
        child: kit.classic.tripStrip(),
      ),
    ],
  );
}

class _NavCard extends StatelessWidget {
  const _NavCard(this.kit, this.n);
  final ClusterKit kit;
  final NavView n;

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    return Padding(
      key: const ValueKey('test-nav'),
      padding: const EdgeInsets.fromLTRB(16, 48, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          kit.turnArrow(n.instruction, size: 96, color: p.bone, hole: p.ink),
          const SizedBox(height: 16),
          Text(
            n.distance,
            style: TextStyle(
              fontFamily: 'Archivo',
              fontSize: 48,
              color: p.bone,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            n.instruction,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Archivo',
              fontSize: 26,
              color: p.bone,
            ),
          ),
          const Spacer(),
          kit.navClose(size: const Size(120, 80)),
        ],
      ),
    );
  }
}

/// Classic's cluster with the quick controls pulled down from the top-right.
class TopRightPullTheme extends DashSkin {
  const TopRightPullTheme();
  @override
  String get id => 'test-top-right-pull';
  @override
  String get name => 'Top-right pull';
  @override
  List<PaletteSpec> get palettes => classicTheme.palettes;
  @override
  List<ProtectedRegion> get protectedRegions => const [];
  @override
  HostChoices get host =>
      const HostChoices(quickControls: QuickControlsPull.topRightPull);
  @override
  Widget buildCluster(ClusterKit kit) => classicTheme.buildCluster(kit);
}

/// Apex's cluster with its quick shade pulled from the top, for testing the
/// top shade independently of whichever registered theme currently uses it.
class ApexTopShadeTheme extends DashSkin {
  const ApexTopShadeTheme();

  @override
  String get id => 'test-apex-top-shade';
  @override
  String get name => 'Apex top shade';
  @override
  ThemeTour? get tour => apexTheme.tour;
  @override
  List<PaletteSpec> get palettes => apexTheme.palettes;
  @override
  HostChoices get host => HostChoices(
    statusStrip: apexTheme.host.statusStrip,
    strip: apexTheme.host.strip,
    quickControls: QuickControlsPull.topPull,
    appsEntry: apexTheme.host.appsEntry,
    telltales: apexTheme.host.telltales,
    nav: apexTheme.host.nav,
    lock: apexTheme.host.lock,
    settings: apexTheme.host.settings,
    chrome: apexTheme.host.chrome,
    shade: apexTheme.host.shade,
    volume: apexTheme.host.volume,
    badge: apexTheme.host.badge,
    noticeAt: apexTheme.host.noticeAt,
    settingsKey: apexTheme.host.settingsKey,
  );
  @override
  List<ProtectedRegion> get protectedRegions => apexTheme.protectedRegions;
  @override
  Widget buildCluster(ClusterKit kit) => apexTheme.buildCluster(kit);
  @override
  Widget? buildChargingFace(ClusterKit kit) => apexTheme.buildChargingFace(kit);
}

/// Classic's cluster with the right edge's panel and, at a stop, the quick
/// shade's column beside its keys: Classic's own quick controls until they
/// moved to the top, kept as an option for a theme to come.
class RightEdgeTheme extends DashSkin {
  const RightEdgeTheme();
  @override
  String get id => 'test-right-edge';
  @override
  String get name => 'Right edge';
  @override
  List<PaletteSpec> get palettes => classicTheme.palettes;
  @override
  List<ProtectedRegion> get protectedRegions => const [];
  @override
  HostChoices get host => const HostChoices(shade: ShadeStyle());
  @override
  Widget buildCluster(ClusterKit kit) => classicTheme.buildCluster(kit);
}

const hostTestThemes = <DashSkin>[
  BottomStripTheme(),
  TopRightPullTheme(),
  RightEdgeTheme(),
];
