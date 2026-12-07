import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../engine/theme_api.dart';
import 'wild_parts.dart';
import 'wild_music.dart';

class WildCluster extends StatelessWidget {
  const WildCluster(this.kit, {super.key});

  static const pagesId = 'wild-mood-data';
  static const leftPagesId = 'wild-mood-left';
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    return Stack(
      key: const ValueKey('wild-cluster'),
      children: [
        Positioned(
          left: 493,
          top: 174,
          width: 294,
          height: 294,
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
          rect: WildLayout.artwork,
          child: const WildArtwork('ride', key: ValueKey('wild-ride-art')),
        ),
        Positioned.fromRect(
          rect: WildLayout.hero,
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
                      style: wildText(148, color),
                    ),
                  ),
                ),
                Text(
                  sub,
                  key: const ValueKey('wild-speed-unit'),
                  maxLines: 1,
                  style: wildText(24, unavailable ? p.bone : p.ash),
                ),
                if (hero.kind == HeroKind.speed &&
                    !unavailable &&
                    hero.wordText != null)
                  Text(
                    hero.wordText!,
                    maxLines: 1,
                    style: wildText(20, p.bone),
                  ),
              ],
            );
          }),
        ),
        Positioned(
          left: 93,
          top: WildLayout.sidePanelTop,
          child: kit.pages(
            id: leftPagesId,
            size: const Size(256, WildMusic.height),
            children: [
              Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 232,
                  child: kit.temps(
                    (context, v, _) => WildMetricPair(
                      first: WildMetric(
                        label: 'MOTOR',
                        value: wildTemp(v.motor.text, v.unit),
                        palette: p,
                        icon: Icons.memory_outlined,
                        level: v.motor.level,
                      ),
                      second: WildMetric(
                        label: 'BATTERY',
                        value: wildTemp(v.pack.text, v.unit),
                        palette: p,
                        battery: true,
                        level: v.pack.level,
                      ),
                    ),
                  ),
                ),
              ),
              WildMusic(kit),
              Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  height: WildLayout.sidePanelHeight,
                  child: kit.hero(
                    (context, hero) => kit.power(
                      (context, power) => Center(
                        child: WildMetric(
                          label: power.limited ? 'POWER LIMITED' : 'POWER',
                          value: hero.speed == null
                              ? '—'
                              : '${power.kw.toStringAsFixed(1)} kW',
                          palette: p,
                          icon: Icons.bolt_outlined,
                          level: power.limited ? Level.warning : Level.normal,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Positioned(
          left: WildLayout.performanceLeft,
          top: WildLayout.sidePanelTop,
          child: kit.pages(
            id: pagesId,
            size: const Size(
              WildLayout.performanceWidth,
              WildLayout.sidePanelHeight,
            ),
            children: [
              kit.hero(
                (context, h) => kit.motor(
                  (context, v) => Center(
                    child: WildMetric(
                      label: 'TORQUE',
                      value: h.speed == null ? '—' : '${v.torque} Nm',
                      palette: p,
                      icon: Icons.bolt_outlined,
                    ),
                  ),
                ),
              ),
              kit.ride(
                (context, v) => Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    kit.trip(
                      (context, trip, tap, reset) => Row(
                        children: [
                          Expanded(
                            child: tap(
                              WildMetric(
                                label: trip.ride ? 'THIS RIDE' : 'TRIP',
                                value: trip.value == null
                                    ? '—'
                                    : '${trip.value} ${trip.distanceUnit}',
                                palette: p,
                              ),
                            ),
                          ),
                          if (reset != null)
                            reset(Icon(Icons.refresh, color: p.ash)),
                        ],
                      ),
                    ),
                    WildMetric(
                      label: 'ODOMETER',
                      value: v.odo == null ? '—' : '${v.odo} ${v.distanceUnit}',
                      palette: p,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Positioned(left: 92, top: 502, child: kit.classic.resumeProjection()),
        Positioned(
          left: 930,
          width: 266,
          top: 468,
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
