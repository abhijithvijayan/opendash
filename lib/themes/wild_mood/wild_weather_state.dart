import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/mock_provider.dart';
import '../../services/weather_service.dart';
import '../../state/active_theme.dart';
import '../../state/app_surface.dart';
import '../../state/overlay_state.dart';
import '../../state/screen_state.dart';
import '../../state/weather_area.dart';
import '../../state/widget_panel_state.dart';
import 'wild_parts.dart';

bool _weatherSelected(Map<String, (Object, int)> panels) =>
    panels[WildLayout.leftPagesId]?.$2 ==
        WildLayout.leftPages.indexOf(WildPage.weather) ||
    panels[WildLayout.rightPagesId]?.$2 ==
        WildLayout.rightPages.indexOf(WildPage.weather);

/// The active dashboard, not a theme preview or an adjacent swipe page.
final _weatherVisibleProvider = Provider<bool>((ref) {
  if (!ref.watch(dashboardForegroundProvider) ||
      !ref.watch(dashboardDisplayOnProvider) ||
      ref.watch(activeSkinProvider.select((skin) => skin.id)) != 'wild-mood' ||
      ref.watch(appSurfaceProvider) == AppSurface.overlay ||
      ref.watch(overlayToolbarVisibleProvider)) {
    return false;
  }
  return switch (ref.watch(screenStateProvider)) {
    ScreenState.parked || ScreenState.ready || ScreenState.riding => ref.watch(
      clusterPageShownProvider.select(_weatherSelected),
    ),
    _ => false,
  };
});

final wildWeatherAreaProvider = Provider<WeatherArea?>((ref) {
  if (!ref.watch(vehicleProvider.select((v) => v.gpsFix && v.hhmisKnown))) {
    return null;
  }
  return ref.watch(weatherAreaProvider);
});

final _targetProvider = Provider<WeatherArea?>(
  (ref) => ref.watch(_weatherVisibleProvider)
      ? ref.watch(wildWeatherAreaProvider)
      : null,
);

final fetchWeatherProvider = Provider<FetchWeather>((ref) => fetchWeather);

final weatherClockProvider = Provider<Duration Function()>((ref) {
  final clock = Stopwatch()..start();
  return () => clock.elapsed;
});

typedef WeatherSnapshot = ({WeatherArea area, WeatherReading reading});

final wildWeatherProvider =
    NotifierProvider<WildWeatherNotifier, WeatherSnapshot?>(
      WildWeatherNotifier.new,
    );

class WildWeatherNotifier extends Notifier<WeatherSnapshot?> {
  static const refreshEvery = Duration(minutes: 15);
  static const _failedRetry = Duration(minutes: 5);
  static const _maxAge = Duration(hours: 1);
  static const _minRequestGap = Duration(minutes: 1);
  static const _selectionDelay = Duration(milliseconds: 400);

  late Duration Function() _now;
  var _nextRequest = Duration.zero;
  Duration? _lastSuccess;
  Timer? _timer;
  HttpClient? _client;

  @override
  WeatherSnapshot? build() {
    _now = ref.read(weatherClockProvider);
    ref.listen(_targetProvider, (_, target) {
      _stop();
      if (target != null) {
        _expireOldReading();
        _schedule(target);
      }
    });
    ref.onDispose(_stop);
    if (ref.read(_targetProvider) case final target?) _schedule(target);
    return null;
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _client?.close(force: true);
    _client = null;
  }

  void _expireOldReading() {
    if (_lastSuccess case final saved? when _now() - saved >= _maxAge) {
      _lastSuccess = null;
      state = null;
    }
  }

  void _schedule(WeatherArea target) {
    final wait = _nextRequest - _now();
    _timer = Timer(wait > _selectionDelay ? wait : _selectionDelay, () {
      if (ref.read(_targetProvider) == target) unawaited(_refresh(target));
    });
  }

  Future<void> _refresh(WeatherArea area) async {
    _expireOldReading();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    _client = client;
    _nextRequest = _now() + _minRequestGap;
    var retry = _failedRetry;
    try {
      final reading = await ref.read(fetchWeatherProvider)(client, area);
      if (_client != client) return;
      _lastSuccess = _now();
      state = (area: area, reading: reading);
      retry = refreshEvery;
    } on WeatherRequestException catch (error) {
      if (error.status == HttpStatus.tooManyRequests) retry = refreshEvery;
      if (error.retryAfter case final delay? when delay > retry) retry = delay;
    } on Exception {
      // Keep the previous reading while the connection is unavailable.
    } finally {
      client.close(force: true);
      if (ref.mounted && _client == client) {
        _client = null;
        _nextRequest = _now() + retry;
        if (ref.read(_targetProvider) == area) _schedule(area);
      }
    }
  }
}
