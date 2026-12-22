import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../services/platform_provider.dart';
import '../services/prefs_service.dart';
import 'riding_lockout.dart';
import '../services/analytics_logger.dart';

enum SoundPreset {
  bolt('Bolt', 'Aggressive & digital', 2),
  vintage('Vintage', 'Classic motor feel', 1),
  eclipse('Eclipse', 'Futuristic & smooth', 0);

  const SoundPreset(this.label, this.tagline, this.moodId);
  final String label;
  final String tagline;

  /// Stock `Constants.Moods`, the value of ClientCmd `INT_MODE_UPDATE`.
  final int moodId;

  /// Stock's fourth mood, which OpenDash has no card for.
  static const careMoodId = 3;
}

/// Engine sound preset and volumes. The preset, Motor Sound and Chime Volume
/// go to HHMIS and the two volumes follow the vehicle's stored levels.
class SoundSettings {
  const SoundSettings({
    this.preset = SoundPreset.bolt,
    this.motorVolume = 50,
    this.chimeVolume = 60,
    this.care = false,
    this.chimeStream,
    this.chimeStuck = false,
  });

  final SoundPreset preset;
  final int motorVolume;

  /// The chime level the rider chose, or the one the scooter stores.
  final int chimeVolume;

  /// The scooter reports Care (mood 3): no preset is selected and none is
  /// sent until the rider picks one.
  final bool care;

  /// The notification stream the chimes really play at, in %; null where
  /// Android does not answer. Never saved.
  final int? chimeStream;

  /// Android refused to move the stream to [chimeVolume]. Never saved.
  final bool chimeStuck;

  /// What the chime slider shows: what the rider hears.
  int get chimeShown => chimeStream ?? chimeVolume;

  /// Every HHMIS switches the engine sound off at motor volume 0 and on above
  /// it (`SettingsServerConnection.setMotorVolume`); stock's Motor Sound
  /// slider is the only control, so the slider at 0 is off.
  bool get motorSoundOn => SoundSettingsNotifier.vehicleLevel(motorVolume) > 0;

  SoundSettings copyWith({
    SoundPreset? preset,
    int? motorVolume,
    int? chimeVolume,
    bool? care,
    int? chimeStream,
    bool? chimeStuck,
  }) =>
      SoundSettings(
        preset: preset ?? this.preset,
        motorVolume: motorVolume ?? this.motorVolume,
        chimeVolume: chimeVolume ?? this.chimeVolume,
        care: care ?? this.care,
        chimeStream: chimeStream ?? this.chimeStream,
        chimeStuck: chimeStuck ?? this.chimeStuck,
      );

  @override
  bool operator ==(Object other) =>
      other is SoundSettings &&
      other.preset == preset &&
      other.motorVolume == motorVolume &&
      other.chimeVolume == chimeVolume &&
      other.care == care &&
      other.chimeStream == chimeStream &&
      other.chimeStuck == chimeStuck;

  @override
  int get hashCode => Object.hash(preset, motorVolume, chimeVolume, care, chimeStream, chimeStuck);

  Map<String, Object> toJson() => {
        'preset': preset.name,
        'motorVolume': motorVolume,
        'chimeVolume': chimeVolume,
        'care': care,
      };

  /// Field by field, so one bad value keeps the others.
  factory SoundSettings.fromPrefs() {
    const d = SoundSettings();
    final raw = PrefsService.getString(PrefsKeys.sound, '');
    if (raw.isEmpty) return d;
    Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return d;
    }
    if (json is! Map) return d;
    final map = json;
    int level(String key, int fallback) {
      final v = map[key];
      return v is int ? v.clamp(0, 100) : fallback;
    }
    final preset = SoundPreset.values.cast<SoundPreset?>().firstWhere((p) => p!.name == map['preset'], orElse: () => null);
    return SoundSettings(
      preset: preset ?? d.preset,
      motorVolume: level('motorVolume', d.motorVolume),
      chimeVolume: level('chimeVolume', d.chimeVolume),
      care: map['care'] == true,
    );
  }
}

final soundSettingsProvider =
    NotifierProvider<SoundSettingsNotifier, SoundSettings>(SoundSettingsNotifier.new);

class SoundSettingsNotifier extends Notifier<SoundSettings> {
  @override
  SoundSettings build() {
    ref.onDispose(() => _verify?.cancel());
    return SoundSettings.fromPrefs();
  }

  void _set(SoundSettings next) {
    logSettingsChange('sound', state.toJson().toString(), next.toJson().toString());
    state = next;
    PrefsService.setString(PrefsKeys.sound, jsonEncode(next.toJson()));
  }

  /// What reaches the scooter waits for a standstill, whatever the screen does.
  bool get _refused =>
      refuseUnlessStopped(ref, ref.read(vehicleProvider), 'sound', 'Stop to change the sounds');

  void setPreset(SoundPreset p) {
    if (_refused) return;
    _set(state.copyWith(preset: p, care: false));
    ref.read(vehicleProvider.notifier).setSoundMood(p.moodId);
  }

  /// The mood the scooter stores (`INT_PROFILE_MODE_UPDATE`, stock
  /// `Constants.MoodsType`). The vehicle wins and nothing is sent back; an
  /// id stock does not have changes nothing.
  void mirrorMood(int id) {
    final preset = SoundPreset.values.where((p) => p.moodId == id).firstOrNull;
    final next = id == SoundPreset.careMoodId
        ? state.copyWith(care: true)
        : preset == null
        ? state
        : state.copyWith(preset: preset, care: false);
    if (next != state) _set(next);
  }

  /// Stock's slider scale for `updateMotorVolume` / `updateChimeVolume`;
  /// HHMIS halves it to the 0-7 stream level it stores and reports back.
  static const vehicleSteps = 14;

  static int vehicleLevel(int percent) => (percent.clamp(0, 100) * vehicleSteps / 100).round();
  static int percentOfStored(int level) => (level.clamp(0, 7) * 100 / 7).round();

  /// Stock's System Sounds slider stops here and says "System sounds
  /// cannot be set below 40%" (both builds: `SoundSettings_New`,
  /// `SystemChimeSounds/WarningContainer`). Below it the lock, unlock and
  /// indicator chimes go quiet (seen dragged to 1 on a MoveOS 5 scooter). A lower level the vehicle reports is shown as it is.
  static const chimeFloor = 40;

  /// The chime's real levels: the scooter stores 0-7, and stock's floor
  /// leaves 3 to 7 (43, 57, 71, 86 and 100 %). The slider stops only on
  /// these: a smooth one stopped at 40 % and jumped back to 43 %.
  static final chimeLowestStep = (chimeFloor * 7 / 100).ceil();
  static final chimeLowest = percentOfStored(chimeLowestStep);
  static int chimeStepPercent(double x) => percentOfStored((x.clamp(0, 100) * 7 / 100).round().clamp(chimeLowestStep, 7));

  /// Last level sent or reported per volume, so a drag sends one call per
  /// step of the vehicle's scale rather than one per pixel.
  int? _motorLevel;
  int? _chimeLevel;

  /// The vehicle's stored levels (HHMIS callback TX 10 / 11, 0-7).
  int? _storedMotor;
  int? _storedChime;

  /// The vehicle's stored levels arrived (HHMIS callback TX 10 / 11, 0-7).
  /// Nothing is sent back, except what [_fixChime] sends.
  void mirrorVehicle({int? motorLevel, int? chimeLevel}) {
    if (motorLevel != null) {
      _storedMotor = motorLevel.clamp(0, 7);
      _motorLevel = _storedMotor! * 2;
    }
    if (chimeLevel != null) {
      _storedChime = chimeLevel.clamp(0, 7);
      _chimeLevel = _storedChime! * 2;
    }
    _readStreams('echo', motor: motorLevel == null ? null : percentOfStored(motorLevel));
  }

  /// Settings → Sound is on screen.
  void readStreams() => _readStreams('page');

  /// [why] `bind`: once per bind, at the first batch unlocked.
  void checkChime(String why) => _readStreams(why);

  /// [stream] of [max] on the stored 0-7 scale. HHMIS sets the stream to
  /// the stored level on 4.6.14 and 5.0.x (max 7) and to the 0-15 it was
  /// sent on 7.1.30, so the share of the stream's own max is what compares.
  static int streamSteps(int stream, int max) => (stream.clamp(0, max) * 7 / max).round();

  static int percentOfStream(int stream, int max) => (stream.clamp(0, max) * 100 / max).round();
  static int streamOf(int percent, int max) => (percent.clamp(0, 100) * max / 100).round();

  /// How long HHMIS gets to move the stream after the stock command.
  @visibleForTesting
  static Duration verifyDelay = const Duration(milliseconds: 800);

  /// The level the chimes should play at: the scooter's stored level when
  /// it reported one in this process, else the rider's last choice.
  int get _intended =>
      (_storedChime == null ? state.chimeVolume : percentOfStored(_storedChime!)).clamp(chimeFloor, 100);

  bool _fixing = false;
  Timer? _verify;

  /// The chimes play on Android's notification stream, which HHMIS should
  /// set from the stored level: on a Gen 1 on 5.0.2 (2026-12-06 rider log)
  /// it stayed at full volume with 3 of 7 stored, and a stock command
  /// changed the stored level and not the stream. The slider shows the
  /// stream; when it is more than a step off the intended level, the stock
  /// command goes first and the stream is then set directly if needed.
  /// The motor's alarm stream is only read: HHMIS ducks the engine sound
  /// for calls and media, and 7.1.30 no longer sets it at all.
  void _readStreams(String why, {int? motor}) {
    final streams = ref.read(platformServiceProvider).soundStreams();
    final stored = _storedChime;
    final stream = streams['chime'];
    final max = streams['chime_max'];
    final known = stream != null && max != null && max > 0;
    final shown = known ? percentOfStream(stream, max) : null;
    if (streams.isNotEmpty) {
      logEvent('sound', 'chime_stream', {
        'why': why,
        'stored': stored,
        'stream': stream,
        'stream_max': max,
        'shown': shown ?? (stored == null ? null : percentOfStored(stored)),
        'motor_stored': _storedMotor,
        'motor_stream': streams['motor'],
        'motor_stream_max': streams['motor_max'],
      });
    }
    final next = state.copyWith(motorVolume: motor, chimeVolume: stored == null ? null : percentOfStored(stored));
    if (next != state) _set(next);
    // The rider is moving the slider: [_verifyChime] reads it once it rests.
    if (!known || (_verify?.isActive ?? false)) return;
    final want = streamOf(_intended, max);
    _show(stream, max, stuck: state.chimeStuck && stream != want);
    if ((streamSteps(stream, max) - streamSteps(want, max)).abs() > 1) _fixChime(stream, max);
  }

  void _show(int stream, int max, {bool stuck = false}) {
    final next = state.copyWith(chimeStream: percentOfStream(stream, max), chimeStuck: stuck);
    if (next != state) state = next;
  }

  bool get _asleep {
    final v = ref.read(vehicleProvider);
    return v.locked || v.scooterAsleep || v.touchDisabled;
  }

  void _fixChime(int stream, int max) {
    if (_fixing) return;
    final data = {'stored': _storedChime, 'stream': stream, 'stream_max': max};
    if (_asleep) {
      logEvent('sound', 'chime_resync', {...data, 'sent': false, 'why': 'locked'});
      return;
    }
    final held = ref.read(vehicleProvider.notifier).resyncChimeVolume(vehicleLevel(_intended));
    if (held != 'done') logEvent('sound', 'chime_resync', {...data, 'sent': held == null, 'why': ?held});
    _settleChime(_intended, before: stream, commandSent: held == null);
  }

  /// After the stock command (when [commandSent]) the stream is read again
  /// and, if HHMIS did not move it to [percent], set directly. That set is
  /// an Android setting on the head unit, not a vehicle command, so it
  /// goes even where the command was held (a build nobody has ridden);
  /// never while the scooter is locked or asleep.
  Future<void> _settleChime(int percent, {required int before, required bool commandSent}) async {
    _fixing = true;
    try {
      final platform = ref.read(platformServiceProvider);
      var now = before;
      if (commandSent) {
        await Future<void>.delayed(verifyDelay);
        if (!ref.mounted) return;
        final streams = platform.soundStreams();
        final max = streams['chime_max'];
        if (max == null || max <= 0) return;
        now = streams['chime'] ?? now;
        final want = streamOf(percent, max);
        logEvent('sound', 'chime_set', {'target': want, 'via': 'command', 'before': before, 'after': now, 'ok': now == want});
        _show(now, max);
        if (now == want) return;
      }
      final max = platform.soundStreams()['chime_max'];
      if (max == null || max <= 0 || _asleep) return;
      final want = streamOf(percent, max);
      final r = await platform.setChimeStream(want);
      if (!ref.mounted) return;
      final ok = r.ok && r.level == want;
      logEvent('sound', 'chime_set', {'target': want, 'via': 'stream', 'before': now, 'after': r.level, 'ok': ok});
      _show(r.level ?? now, max, stuck: !ok);
    } finally {
      _fixing = false;
    }
  }

  void setMotorVolume(int v) {
    if (_refused) return;
    final percent = v.clamp(0, 100);
    _set(state.copyWith(motorVolume: percent));
    final level = vehicleLevel(v);
    if (level == _motorLevel) return;
    _motorLevel = level;
    ref.read(vehicleProvider.notifier).setMotorVolume(level);
  }

  void setChimeVolume(int v) {
    if (_refused) return;
    final percent = v.clamp(chimeFloor, 100);
    _chimeBefore ??= ref.read(platformServiceProvider).soundStreams()['chime'];
    _set(state.copyWith(chimeVolume: percent, chimeStream: state.chimeStream == null ? null : percent));
    _verifyChime();
    final level = vehicleLevel(percent);
    if (level == _chimeLevel) return;
    _chimeLevel = level;
    // What HHMIS will store and echo, so a resync before the echo cannot
    // put back the level the rider just left.
    _storedChime = (level / 2).round();
    ref.read(vehicleProvider.notifier).setChimeVolume(level);
  }

  /// The rider's change, once the slider has rested: [_settleChime] reads
  /// the stream after the stock command and sets it if HHMIS did not.
  void _verifyChime() {
    _verify?.cancel();
    _verify = Timer(verifyDelay, () {
      if (!ref.mounted) return;
      final streams = ref.read(platformServiceProvider).soundStreams();
      final stream = streams['chime'];
      final max = streams['chime_max'];
      if (stream == null || max == null || max <= 0) return;
      final want = streamOf(state.chimeVolume, max);
      logEvent('sound', 'chime_set', {'target': want, 'via': 'command', 'before': _chimeBefore, 'after': stream, 'ok': stream == want});
      _chimeBefore = null;
      _show(stream, max);
      if (stream != want) _settleChime(state.chimeVolume, before: stream, commandSent: false);
    });
  }

  int? _chimeBefore;
}
