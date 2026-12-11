import 'package:flutter/widgets.dart';

import '../engine/theme_api.dart';
import 'wild_meter.dart';
import 'wild_music.dart';
import 'wild_parts.dart';
import 'wild_temperatures.dart';
import 'wild_trip.dart';
import 'wild_weather.dart';

class WildCluster extends StatelessWidget {
  const WildCluster(this.kit, {super.key});

  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    // Center each page's visible content on the same line.
    Widget centerPage(Widget child) =>
        Align(alignment: Alignment.centerLeft, child: child);

    final temperatures = WildTemperatures(kit);
    final music = centerPage(WildMusic(kit));
    final power = centerPage(WildPower(kit));
    final torque = centerPage(WildTorque(kit));
    final trip = WildTrip(kit);
    final pages = {
      WildPage.temperatures: temperatures,
      WildPage.music: music,
      WildPage.power: power,
      WildPage.torque: torque,
      WildPage.trip: trip,
      WildPage.thisTrip: centerPage(WildThisTrip(kit)),
      WildPage.weather: centerPage(WildWeather(kit)),
    };
    Widget panel(String id, List<WildPage> order) => kit.pages(
      id: id,
      size: const Size(WildLayout.panelWidth, WildLayout.sidePanelHeight),
      pageIds: [for (final page in order) page.name],
      children: [for (final page in order) pages[page]!],
    );

    return Stack(
      key: const ValueKey('wild-cluster'),
      children: [
        Positioned.fromRect(
          rect: WildLayout.rideDisc,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.lerp(p.inkLift, p.brand, p.isLight ? 0.10 : 0.09)!,
                  p.ink.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
        Positioned.fromRect(
          rect: WildLayout.rideArtwork,
          child: const WildArtwork('ride', key: ValueKey('wild-ride-art')),
        ),
        Positioned.fromRect(
          rect: WildLayout.rideHero,
          child: kit.hero((context, hero) {
            final unavailable = hero.speed == null;
            final color = hero.kind == HeroKind.reverse || unavailable
                ? p.warning
                : p.bone;
            final sub = switch (hero.kind) {
              _ when unavailable => 'Speed unavailable',
              HeroKind.speed => hero.unit.toLowerCase(),
              HeroKind.reverse =>
                '${hero.speed ?? '—'} ${hero.unit.toLowerCase()} · REVERSE',
              _ => hero.wordText ?? '',
            };
            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      unavailable ? '—' : hero.text,
                      key: const ValueKey('wild-speed'),
                      style: wildText(185, color),
                    ),
                  ),
                ),
                Text(
                  sub,
                  key: const ValueKey('wild-speed-unit'),
                  maxLines: 1,
                  style: wildText(30, unavailable ? p.bone : p.ash),
                ),
                if (hero.kind == HeroKind.speed &&
                    !unavailable &&
                    hero.wordText != null)
                  Text(
                    hero.wordText!,
                    maxLines: 1,
                    style: wildText(25, p.bone),
                  ),
              ],
            );
          }),
        ),
        Positioned(
          left: WildLayout.leftPanelLeft,
          top: WildLayout.sidePanelTop,
          child: panel(WildLayout.leftPagesId, WildLayout.leftPages),
        ),
        Positioned(
          left: WildLayout.rightPanelLeft,
          top: WildLayout.sidePanelTop,
          child: panel(WildLayout.rightPagesId, WildLayout.rightPages),
        ),
        Positioned(left: 92, top: 502, child: kit.classic.resumeProjection()),
        Positioned(
          left: WildLayout.rightPanelLeft,
          width: WildLayout.panelWidth,
          top: 514,
          height: 80,
          child: kit.nav(
            (context, nav) => nav.active
                ? Row(
                    children: [
                      kit.turnArrow(nav.instruction, color: p.brand, size: 45),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          key: const ValueKey('wild-nav'),
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              nav.distance,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: wildText(24, p.bone),
                            ),
                            Text(
                              nav.instruction,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: wildText(20, p.ash),
                            ),
                          ],
                        ),
                      ),
                      kit.navClose(),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ),
        Positioned(
          left: 440,
          top: 158,
          child: kit.modePicker(
            size: const Size(400, 420),
            shape: RowShape.rounded,
          ),
        ),
      ],
    );
  }
}
