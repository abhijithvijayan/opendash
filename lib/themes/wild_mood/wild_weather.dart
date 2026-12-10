import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../../state/format_settings.dart';
import '../../state/qr_card.dart';
import '../../state/riding_lockout.dart';
import '../../theme/tokens.dart' show DashTouch;
import '../engine/theme_api.dart';
import 'wild_parts.dart';
import 'wild_progress.dart';
import 'wild_weather_state.dart';

class WildWeather extends ConsumerWidget {
  const WildWeather(this.palette, {super.key});

  final DashPalette palette;

  static const _weatherSource = QrCard(
    id: 'weather-sources',
    title: 'Weather data sources',
    caption:
        'Weather data by Open-Meteo and air quality data by CAMS ENSEMBLE. '
        'The display rounds the values and uses the U.S. AQI scale. '
        'Scan for source and CC BY 4.0 licence details.',
    url: 'https://open-meteo.com/en/licence',
    shown: 'open-meteo.com/en/licence',
  );

  static const _aqiGradient = LinearGradient(
    colors: [
      Color(0xFF398A53),
      Color(0xFF81BA53),
      Color(0xFFE8C248),
      Color(0xFFF28546),
      Color(0xFFD74E52),
      Color(0xFF9C579F),
      Color(0xFF8C3C55),
    ],
    stops: [0, 0.1, 0.2, 0.3, 0.4, 0.6, 1],
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final area = ref.watch(wildWeatherAreaProvider);
    final snapshot = ref.watch(wildWeatherProvider);
    final weather = area != null && snapshot?.area == area
        ? snapshot?.reading
        : null;
    final useF = ref.watch(useFahrenheitProvider);
    final riding = ref.watch(ridingLockoutProvider);
    final (condition, icon, color) = switch (weather?.conditions) {
      0 when weather?.day == false => (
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
        area == null ? 'WAITING FOR GPS' : 'WEATHER UNAVAILABLE',
        Icons.cloud_outlined,
        palette.ash,
      ),
    };
    final aqi = weather?.aqi;
    final temp = weather?.celsius;
    return SizedBox(
      width: double.infinity,
      child: Stack(
        key: const ValueKey('wild-weather'),
        alignment: Alignment.topCenter,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (weather?.conditions == 1 || weather?.conditions == 2)
                SizedBox(
                  width: 68,
                  height: 55,
                  child: Stack(
                    children: [
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Icon(
                          weather?.day == false
                              ? Icons.nightlight_round
                              : Icons.wb_sunny_rounded,
                          size: 37,
                          color: weather?.day == false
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
                gradient: aqi == null ? null : _aqiGradient,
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
          if (weather != null)
            Positioned(
              right: 0,
              top: 0,
              child: Semantics(
                link: true,
                label: _weatherSource.title,
                child: GestureDetector(
                  key: const ValueKey('wild-weather-sources'),
                  behavior: HitTestBehavior.opaque,
                  onTap: riding
                      ? null
                      : () {
                          if (ref.read(ridingLockoutProvider)) return;
                          ref
                              .read(qrCardProvider.notifier)
                              .show(_weatherSource, from: 'weather');
                        },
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
