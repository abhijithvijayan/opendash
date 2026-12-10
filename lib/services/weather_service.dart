import 'dart:convert';
import 'dart:io';

import '../state/weather_area.dart' show WeatherArea;

typedef WeatherReading = ({double celsius, int conditions, bool day, int? aqi});
typedef FetchWeather = Future<WeatherReading> Function(
  HttpClient client,
  WeatherArea area,
);

class WeatherRequestException implements Exception {
  const WeatherRequestException(this.status, this.retryAfter);

  final int status;
  final Duration? retryAfter;
}

/// Open-Meteo's free, non-commercial endpoints. No rider or scooter
/// identifiers are sent, just the rounded grid cell and requested fields.
Future<WeatherReading> fetchWeather(HttpClient client, WeatherArea area) async {
  final location = {
    'latitude': (area.latitude / 10).toStringAsFixed(1),
    'longitude': (area.longitude / 10).toStringAsFixed(1),
  };
  final forecast = Uri.https('api.open-meteo.com', '/v1/forecast', {
    ...location,
    'current': 'temperature_2m,weather_code,is_day',
  });
  final air = Uri.https('air-quality-api.open-meteo.com', '/v1/air-quality', {
    ...location,
    'current': 'us_aqi',
  });
  final weather = await _current(client, forecast);
  final airQuality = await _current(client, air);
  if (weather
      case {
        'temperature_2m': final num temp,
        'weather_code': final int conditions,
        'is_day': final int day,
      }
      when temp.isFinite) {
    final index = airQuality['us_aqi'];
    final aqi = index is num && index.isFinite && index >= 0
        ? index.round()
        : null;
    return (
      celsius: temp.toDouble(),
      conditions: conditions,
      day: day == 1,
      aqi: aqi,
    );
  }
  throw const FormatException('Missing current weather or U.S. AQI');
}

Future<Map<String, dynamic>> _current(HttpClient client, Uri uri) async {
  const timeout = Duration(seconds: 8);
  final request = await client.getUrl(uri).timeout(timeout);
  request.followRedirects = false;
  request.headers.set(HttpHeaders.acceptHeader, 'application/json');
  final response = await request.close().timeout(timeout);
  if (response.statusCode != HttpStatus.ok) {
    throw WeatherRequestException(
      response.statusCode,
      _retryAfter(response.headers.value(HttpHeaders.retryAfterHeader)),
    );
  }
  final body = await utf8.decoder.bind(response).join().timeout(timeout);
  if (jsonDecode(body) case {'current': final Map<String, dynamic> current}) {
    return current;
  }
  throw const FormatException('Missing current conditions');
}

Duration? _retryAfter(String? value) {
  if (value == null) return null;
  final seconds = int.tryParse(value);
  if (seconds != null && seconds >= 0) return Duration(seconds: seconds);
  try {
    final delay = HttpDate.parse(value).difference(DateTime.now());
    return delay.isNegative ? null : delay;
  } on HttpException {
    return null;
  }
}
