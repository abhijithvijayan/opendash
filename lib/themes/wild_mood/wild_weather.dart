import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../engine/theme_api.dart';
import 'wild_parts.dart';
import 'wild_progress.dart';

class WildWeather extends StatelessWidget {
  const WildWeather(this.kit, {super.key});

  final ClusterKit kit;
  DashPalette get palette => kit.palette;

  @override
  Widget build(BuildContext context) => kit.weather(_buildWeather);

  Widget _buildWeather(
    BuildContext context,
    WeatherView weather,
    VoidCallback? showSources,
  ) {
    final useF = weather.useF;
    final (condition, icon, color) = switch (weather.conditions) {
      0 when weather.day == false => (
        'CLEAR',
        Icons.nightlight_round,
        palette.normal,
      ),
      0 => ('SUNNY', Icons.wb_sunny_rounded, palette.warning),
      1 || 2 => ('PARTLY CLOUDY', Icons.wb_cloudy_outlined, palette.warning),
      3 => ('CLOUDY', Icons.cloud_rounded, palette.ash),
      45 || 48 => ('FOG', Icons.blur_on_rounded, palette.ash),
      71 ||
      73 ||
      75 ||
      77 ||
      85 ||
      86 => ('SNOW', Icons.ac_unit_rounded, palette.bone),
      95 ||
      96 ||
      99 => ('THUNDERSTORMS', Icons.thunderstorm_rounded, palette.normal),
      final int code when code >= 51 && code <= 82 => (
        'RAIN',
        Icons.water_drop_rounded,
        palette.normal,
      ),
      _ => (
        !weather.gps ? 'WAITING FOR GPS' : 'WEATHER UNAVAILABLE',
        Icons.cloud_outlined,
        palette.ash,
      ),
    };
    final aqi = weather.aqi;
    final temp = weather.celsius;
    return SizedBox(
      width: double.infinity,
      child: Stack(
        key: const ValueKey('wild-weather'),
        alignment: Alignment.topCenter,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (weather.conditions == 1 || weather.conditions == 2)
                SizedBox(
                  width: 68,
                  height: 55,
                  child: Stack(
                    children: [
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Icon(
                          weather.day == false
                              ? Icons.nightlight_round
                              : Icons.wb_sunny_rounded,
                          size: 37,
                          color: weather.day == false
                              ? palette.normal
                              : palette.warning,
                        ),
                      ),
                      Positioned(
                        bottom: 0,
                        left: 0,
                        child: Icon(
                          Icons.cloud_rounded,
                          size: 48,
                          color: palette.ash,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Icon(icon, size: 55, color: color),
              Text(
                temp == null
                    ? '—'
                    : '${(useF ? temp * 9 / 5 + 32 : temp).round()}°${useF ? 'F' : 'C'}',
                key: const ValueKey('wild-weather-temperature'),
                style: wildText(39, palette.bone, weight: FontWeight.w800),
              ),
              Text(condition, style: wildText(20, palette.ash)),
              const SizedBox(height: 8),
              WildProgress(
                key: const ValueKey('wild-weather-aqi-bar'),
                fraction: aqi == null ? null : aqi.clamp(0, 500) / 500,
                fill: palette.bone,
                track: palette.slate,
                gradient: aqi == null ? null : wildSpectrum,
                label: 'Air Quality Index',
                value: aqi == null ? 'Unavailable' : '$aqi',
              ),
              Text(
                'AQI - ${aqi ?? '—'}',
                key: const ValueKey('wild-weather-aqi'),
                style: wildText(21, palette.bone),
              ),
            ],
          ),
          if (weather.celsius != null)
            Positioned(
              right: 0,
              top: 0,
              child: Semantics(
                link: true,
                label: 'Weather data sources',
                child: GestureDetector(
                  key: const ValueKey('wild-weather-sources'),
                  behavior: HitTestBehavior.opaque,
                  onTap: showSources,
                  child: SizedBox(
                    width: DashTouch.min,
                    height: DashTouch.control,
                    child: Icon(
                      Icons.info_outline_rounded,
                      size: 22,
                      color: palette.ash,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
