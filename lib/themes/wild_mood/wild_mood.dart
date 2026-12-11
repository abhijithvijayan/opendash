import 'package:flutter/widgets.dart';

import '../engine/theme_api.dart';
import 'wild_charging.dart';
import 'wild_cluster.dart';
import 'wild_parts.dart';

class WildMood extends DashSkin {
  const WildMood();

  @override
  String get id => 'wild-mood';

  @override
  String get name => 'Wild Mood';

  @override
  bool get requiresCatalogOffer => true;

  static const night = DashPalette(
    name: 'Wild Mood',
    ink: Color(0xFF0A211A),
    inkLift: Color(0xFF122E25),
    bone: Color(0xFFF8F2E0),
    ash: Color(0xFFB9C5B5),
    slate: Color(0xFF44664B),
    eco: Color(0xFF39D353),
    normal: Color(0xFF5AA9FF),
    sport: Color(0xFFFF6600),
    hyper: Color(0xFFFF2EC4),
    diyColor: Color(0xFFF95581),
    charging: Color(0xFFCEFA9E),
    parked: Color(0xFFB0BCA8),
    critical: Color(0xFFFF6973),
    warning: Color(0xFFFFCC68),
    brand: Color(0xFFA8E879),
  );

  static const day = DashPalette(
    name: 'Wild Mood Day',
    ink: Color(0xFFE6EFE3),
    inkLift: Color(0xFFF7FBF4),
    bone: Color(0xFF142D22),
    ash: Color(0xFF43594A),
    slate: Color(0xFFB4C7B2),
    eco: Color(0xFF127534),
    normal: Color(0xFF1858BD),
    sport: Color(0xFFA54700),
    hyper: Color(0xFFA6158F),
    diyColor: Color(0xFFB0245A),
    charging: Color(0xFF336C2F),
    parked: Color(0xFF616B61),
    critical: Color(0xFFA80C24),
    warning: Color(0xFF7A5C00),
    brand: Color(0xFF376642),
  );

  static const _lockKeys = DashPalette(
    name: 'Wild Mood Lock',
    ink: Color(0xFF000000),
    inkLift: Color(0xFF101010),
    bone: Color(0xFFF3F5EB),
    ash: Color(0xFFC3C9C0),
    slate: Color(0xFF252525),
    eco: Color(0xFFA8E879),
    normal: Color(0xFF85B8FF),
    sport: Color(0xFFFF6600),
    hyper: Color(0xFFFF2EC4),
    charging: Color(0xFFCEFA9E),
    parked: Color(0xFFB0BCA8),
    critical: Color(0xFFFF6973),
    warning: Color(0xFFFFCC68),
  );

  static final _nightLock = _makeLockStyle(_lockKeys);
  static final _dayLock = _makeLockStyle(
    day.copyWith(
      ink: const Color(0xFFFFFFFF),
      inkLift: const Color(0xFFF8F8F8),
      bone: const Color(0xFF000000),
      ash: const Color(0xFF000000),
      slate: const Color(0xFFC6C6C6),
      parked: const Color(0xFF000000),
    ),
  );

  static LockStyle _makeLockStyle(DashPalette palette) => LockStyle(
    keypadCentreX: 640,
    faceLeft: 40,
    footerFace: true,
    emergencySharesChargingSpace: true,
    keyPalette: palette,
    showBrightness: false,
    showVersion: false,
  );

  @override
  LockStyle lockStyleFor(DashPalette palette) =>
      palette.isLight ? _dayLock : _nightLock;

  @override
  List<PaletteSpec> get palettes => const [
    PaletteSpec('wild-mood', night),
    PaletteSpec('wild-mood-day', day),
  ];

  @override
  HostChoices get host => _host;

  static final _host = HostChoices(
    statusStrip: StripEdge.bottom,
    statusOnCharging: true,
    statusClockOnRight: true,
    statusRightShift: 50,
    hasStatusCenter: true,
    chargingTrunkInStatus: true,
    transparentStatusFooter: true,
    footerSignals: true,
    showTrunkOpenIndicator: false,
    showCruiseStandbyIndicator: false,
    showRegenIndicators: false,
    floatingAlertHandlebarAsset: 'assets/themes/wild/handlebar.png',
    footerLampAssets: const StatusLampAssets(
      highBeam: 'assets/themes/wild/high-beam.png',
      lowBeam: 'assets/themes/wild/low-beam.png',
      drl: 'assets/themes/wild/drl.png',
      drlScale: 1.2,
      sideStand: 'assets/themes/wild/side-stand.png',
    ),
    nav: NavPlacement.cluster,
    lock: _nightLock,
    badge: const BadgePlace(top: 157, onCharging: true),
    shade: const ShadeStyle(radius: 20),
    noticeAt: const Offset(90, 495),
  );

  @override
  ThemeTour get tour => ThemeTour(
    mode: 'in the middle of the status strip',
    panel: PanelPages(
      id: WildLayout.rightPagesId,
      names: [for (final page in WildLayout.rightPages) page.label],
      place: 'either panel',
      trip: WildLayout.rightPages.indexOf(WildPage.trip),
    ),
  );

  @override
  bool get applyPaletteOnSelection => true;

  @override
  BackgroundSpec background(DashPalette p) => AssetBackground(
    'assets/themes/wild/foliage.png',
    wash: p.isLight ? const Color(0xD7EEF6E8) : null,
  );

  @override
  List<ProtectedRegion> get protectedRegions => const [
    ProtectedRegion('speed', WildLayout.rideHero),
    ProtectedRegion(
      'left widgets',
      Rect.fromLTWH(
        WildLayout.leftPanelLeft,
        WildLayout.sidePanelTop,
        WildLayout.panelWidth,
        WildLayout.sidePanelHeight,
      ),
    ),
    ProtectedRegion(
      'right widgets',
      Rect.fromLTWH(
        WildLayout.rightPanelLeft,
        WildLayout.sidePanelTop,
        WildLayout.panelWidth,
        WildLayout.sidePanelHeight,
      ),
    ),
  ];

  @override
  Widget buildCluster(ClusterKit kit) => WildCluster(kit);

  @override
  Widget buildChargingFace(ClusterKit kit) => WildCharging(kit);

  @override
  Widget buildStatusLeading(ClusterKit kit) => WildBattery(kit);

  @override
  Widget buildStatusCenter(ClusterKit kit) => kit.mode((context, mode) {
    if (mode.kind == ModeKind.parked || mode.kind == ModeKind.charging) {
      return WildTrunk(kit);
    }
    return kit.modeBadge(
      (context, current, _) => Center(
        child: Text(
          current.label,
          key: const ValueKey('wild-drive-mode'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: wildText(
            31.25,
            kit.palette.isLight
                ? const Color(0xFF000000)
                : const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );
  });

  @override
  Widget buildLockFace(LockKit kit) => kit.view(
    (context, v) => Stack(
      fit: StackFit.expand,
      children: [
        if (v.date case final date?)
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              date,
              key: const ValueKey('lock-date'),
              style: wildText(26, kit.palette.ash),
            ),
          ),
        if (v.charge case final charge?)
          Align(
            alignment: Alignment.topCenter,
            // Leave room for the reconnecting badge below the charging line.
            child: Transform.translate(
              offset: const Offset(0, -8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Text(
                  v.soc == null || v.socSeen
                      ? charge
                      : '$charge · ${v.soc}${v.tenth ?? ''}%',
                  key: const ValueKey('lock-charge-status'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: wildText(
                    24,
                    v.notCharging ? kit.palette.warning : kit.palette.charging,
                  ),
                ),
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            v.time,
            key: const ValueKey('lock-time'),
            style: wildText(30, kit.palette.bone),
          ),
        ),
      ],
    ),
  );

  @override
  CustomPainter preview(DashPalette p) => _WildPreview(p);
}

class _WildPreview extends CustomPainter {
  const _WildPreview(this.p);
  final DashPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 190);
    const center = Offset(95, 51);
    canvas.drawCircle(center, 31, Paint()..color = p.inkLift);
    final vine = Paint()
      ..color = p.brand!
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawCircle(center, 35, vine);
    for (final (x, y) in [
      (66.0, 30.0),
      (93.0, 16.0),
      (125.0, 34.0),
      (122.0, 75.0),
      (90.0, 86.0),
      (63.0, 66.0),
    ]) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: 12, height: 5),
        Paint()..color = p.brand!,
      );
    }
    final speed = TextPainter(
      text: TextSpan(text: '36', style: wildText(32, p.bone)),
      textDirection: TextDirection.ltr,
    )..layout();
    speed.paint(canvas, center - Offset(speed.width / 2, speed.height / 2));
    speed.dispose();
    for (final x in [25.0, 145.0]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, 47, 20, 4),
          const Radius.circular(2),
        ),
        Paint()..color = p.ash,
      );
    }
    final clock = TextPainter(
      text: TextSpan(text: '10:24', style: wildText(8, p.bone)),
      textDirection: TextDirection.ltr,
    )..layout();
    clock.paint(canvas, Offset(174 - clock.width, 97));
    clock.dispose();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WildPreview old) => old.p != p;
}
