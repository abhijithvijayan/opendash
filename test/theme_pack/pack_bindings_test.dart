import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme_pack/pack_bindings.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/extremes_test.dart' as extremes;
import '../conformance/support.dart';

/// Every field a theme gets from the kit: the binding that carries it, or
/// why a pack is not given it.
const fields = <String, String>{
  'HeroView.kind': 'drives hero.text (P, R, H) and hero.gear (D, H)',
  'HeroView.text': 'hero.text',
  'HeroView.unit': 'hero.unit, and hero.caption where no state word takes its place',
  'HeroView.stale': 'core colours the readout',
  'HeroView.backward': 'core colours the readout, and hero.word says REVERSE',
  'HeroView.word': 'drives hero.word',
  'HeroView.wordText': 'hero.word, hero.caption and hero.stacked (on two lines)',
  'HeroView.dial': 'hero.dial',
  'HeroView.speed': 'hero.speed',
  'HeroView.dialMax': 'a dial\'s ticks are core\'s, phase 3',
  'PowerView.kw': 'power.kw, and power.magnitude without its sign',
  'PowerView.fraction': 'power.fraction',
  'PowerView.regen': 'power.word and power.shortWord say it; regenFill colours the gauge',
  'PowerView.limited': 'power.limitedWord',
  'ModeView.kind': 'drives mode.label and its colour',
  'ModeView.label': 'mode.label',
  'ModeView.mode': 'drives the mode colour',
  'ModeView.changeable': 'core\'s mode badge decides',
  'BatteryView.soc': 'battery.soc, and battery.value without its sign',
  'BatteryView.level': 'core colours the readout, and fillByLevel',
  'BatteryView.charging': 'core colours the readout',
  'BatteryView.seen': 'core colours the readout',
  'BatteryView.tenth': 'battery.soc and battery.value, with tenths on',
  'BatteryView.figure': 'battery.soc and battery.value, with tenths on',
  'RangeView.value': 'range.value',
  'RangeView.unit': 'range.unit',
  'RangeView.approx': 'core colours the readout',
  'RangeView.limp': 'core colours the readout',
  'RangeView.seen': 'core colours the readout',
  'RangeView.peek': 'drives range.word',
  'RangeView.word': 'range.word, and range.unitWord after the unit',
  'RangeView.level': 'core colours the readout',
  'BatteryAsideView.shown': 'when: batteryAside',
  'BatteryAsideView.battery': 'as BatteryView',
  'BatteryAsideView.range': 'as RangeView',
  'BatteryAsideView.socText': 'battery.soc',
  'BatteryAsideView.rangeText': 'range.value',
  'RideView.odo': 'ride.odo',
  'RideView.odoSeen': 'core colours the readout',
  'RideView.distanceUnit': 'ride.unit',
  'TripView.ride': 'trip.word',
  'TripView.value': 'trip.value',
  'TripView.distanceUnit': 'trip.unit',
  'TripView.text': 'trip.value',
  'NavView.active': 'when: navActive',
  'NavView.instruction': 'nav.instruction',
  'NavView.distance': 'nav.distance',
  'NavView.time': 'nav.time',
  'NavView.total': 'nav.total',
  'NavView.totals': 'nav.totals',
  'MediaView.hasTrack': 'when: mediaHasTrack',
  'MediaView.title': 'media.title',
  'MediaView.subtitle': 'media.subtitle',
  'MediaView.playing': 'core\'s transport draws it',
  'MediaView.progress': 'media.progress',
  'MediaView.connected': 'media.connected',
  'MediaView.hasProgress': 'media.progress reads 0 without it',
  'TempView.text': 'temps.text',
  'TempView.level': 'core colours the readout',
  'TempsView.part': 'temps.label',
  'TempsView.heat': 'core colours the readout',
  'TempsView.all': 'when: tempsAll',
  'TempsView.motor': 'temps.motor, named by temps.motorLabel',
  'TempsView.controller': 'temps.controller, named by temps.controllerLabel',
  'TempsView.bms': 'temps.bms, named by temps.bmsLabel',
  'TempsView.pack': 'temps.pack, named by temps.packLabel',
  'TempsView.unit': 'temps.unit',
  'TempsView.single': 'temps.text',
  'MotorView.torque': 'motor.torque',
  'MotorView.torqueFraction': 'motor.torqueFraction',
  'MotorView.rpm': 'motor.rpm',
  'MotorView.motor': 'motor.motorTemp, named by motor.motorLabel',
  'MotorView.controller': 'motor.controllerTemp, named by motor.controllerLabel',
  'MotorView.bms': 'motor.bmsTemp, named by motor.bmsLabel',
  'MotorView.pack': 'motor.packTemp, named by motor.packLabel',
  'MotorView.tempUnit': 'motor.tempUnit',
  'TodayView.rideDistance': 'today.rideDistance',
  'TodayView.distance': 'today.distance',
  'TodayView.top': 'today.top',
  'TodayView.average': 'today.average',
  'TodayView.used': 'today.used',
  'TodayView.regen': 'today.regen',
  'TodayView.efficiency': 'today.efficiency',
  'TodayView.modes': 'a list: a later binding',
  'TodayView.distanceUnit': 'today.distanceUnit',
  'TodayView.speedUnit': 'today.speedUnit',
  'TodayView.efficiencyUnit': 'today.efficiencyUnit',
  'ChargingView.soc': 'charging.soc',
  'ChargingView.whole': 'charging.soc',
  'ChargingView.tenth': 'charging.tenth, and charging.tenthSign with the percent sign',
  'ChargingView.shownSoc': 'charging.soc',
  'ChargingView.status': 'charging.status',
  'ChargingView.statusBesideMode': 'charging.line',
  'ChargingView.charging': 'core colours the readout',
  'ChargingView.complete': 'charging.fullWord, and the colour charge',
  'ChargingView.notCharging': 'core colours the readout',
  'ChargingView.balancing': 'charging.status says it',
  'ChargingView.charger': 'charging.charger',
  'ChargingView.to80At': 'charging.to80At',
  'ChargingView.fullAt': 'charging.fullAt',
  'ChargingView.rateKw': 'charging.rateKw',
  'ChargingView.addedKwh': 'charging.addedKwh',
  'ChargingView.started': 'charging.started',
  'ChargingView.pack': 'charging.packTemp',
  'ChargingView.tempUnit': 'charging.tempUnit',
  'ChargingView.limit': 'charging.limit, and charging.limitWord (NONE at 100)',
  'ChargingView.ranges': 'a list: a later binding',
  'ChargingView.distanceUnit': 'charging.distanceUnit',
  'ChargingView.stale': 'charging.stale',
  'LockView.time': 'lock.time',
  'LockView.date': 'lock.date',
  'LockView.soc': 'lock.soc, and lock.value without its sign',
  'LockView.tenth': 'lock.soc, and lock.value without its sign',
  'LockView.socSeen': 'core colours the readout',
  'LockView.level': 'core colours the readout, and lock.level',
  'LockView.range': 'lock.range',
  'LockView.rangeDim': 'core colours the readout',
  'LockView.limp': 'core colours the readout',
  'LockView.rangeLevel': 'core colours the readout',
  'LockView.unit': 'lock.unit, and lock.unitWord with the range\'s word',
  'LockView.charge': 'lock.charge',
  'LockView.notCharging': 'core colours the readout',
};

/// Bindings no single field carries: made from one.
const derived = {'battery.level', 'charging.level', 'lock.level', 'clock'};

Map<String, List<String>> viewFields() {
  final s = File('lib/themes/engine/readouts.dart').readAsStringSync();
  return {
    for (final m in RegExp(r'^class (\w+View) \{(.*?)^\}', multiLine: true, dotAll: true).allMatches(s))
      m.group(1)!: [
        for (final f in RegExp(r'^  final [\w<>?, ]+ (\w+);', multiLine: true).allMatches(m.group(2)!)) f.group(1)!,
        for (final g in RegExp(r'^  [\w<>?]+ get (\w+)\b', multiLine: true).allMatches(m.group(2)!))
          if (g.group(1) != 'hashCode') g.group(1)!,
      ],
  };
}

/// What the kit handed the probe, latest last.
class _Seen {
  HeroView? hero;
  PowerView? power;
  ModeView? mode;
  BatteryView? battery;
  RangeView? range;
  String? clock;
  RideView? ride;
  TripView? trip;
  NavView? nav;
  MediaView? media;
  TempsView? temps;
  MotorView? motor;
  TodayView? today;
  ChargingView? charging;
  LockView? lock;
}

var _seen = _Seen();

class _Probe extends DashSkin {
  const _Probe();
  @override
  String get id => 'probe';
  @override
  String get name => 'Probe';
  @override
  List<PaletteSpec> get palettes => classicTheme.palettes;
  @override
  List<ProtectedRegion> get protectedRegions => const [];

  static Widget _none() => const SizedBox.shrink();

  @override
  Widget buildCluster(ClusterKit kit) => Stack(children: [
        kit.hero((_, v) => (_seen.hero = v, _none()).$2),
        kit.power((_, v) => (_seen.power = v, _none()).$2),
        kit.mode((_, v) => (_seen.mode = v, _none()).$2),
        kit.battery((_, v) => (_seen.battery = v, _none()).$2),
        kit.range((_, v) => (_seen.range = v, _none()).$2),
        kit.clock((_, v) => (_seen.clock = v, _none()).$2),
        kit.ride((_, v) => (_seen.ride = v, _none()).$2),
        kit.nav((_, v) => (_seen.nav = v, _none()).$2),
        kit.media((_, v) => (_seen.media = v, _none()).$2),
        kit.motor((_, v) => (_seen.motor = v, _none()).$2),
        kit.today((_, v) => (_seen.today = v, _none()).$2),
        kit.trip((_, v, tap, reset) => (_seen.trip = v, _none()).$2),
        kit.temps((_, v, tap) => (_seen.temps = v, _none()).$2),
      ]);

  @override
  Widget? buildChargingFace(ClusterKit kit) => kit.charging((_, v) => (_seen.charging = v, _none()).$2);

  @override
  Widget? buildLockFace(LockKit kit) => kit.view((_, v) => (_seen.lock = v, _none()).$2);
}

/// Each text binding's live reading, through core's own reading functions:
/// what the interpreter draws.
Map<String, Reading> _readings(_Seen s) {
  Reading? read(String binding) {
    final dot = binding.indexOf('.');
    final (view, field) = dot < 0 ? (binding, '') : (binding.substring(0, dot), binding.substring(dot + 1));
    return switch (view) {
      'hero' => s.hero == null ? null : heroReading(s.hero!, field),
      'power' => s.power == null ? null : powerReading(s.power!, field),
      'mode' => s.mode == null ? null : modeReading(s.mode!, field),
      'battery' => s.battery == null ? null : batteryReading(s.battery!, field),
      'range' => s.range == null ? null : rangeReading(s.range!, field),
      'clock' => s.clock == null ? null : clockReading(s.clock!),
      'ride' => s.ride == null ? null : rideReading(s.ride!, field),
      'trip' => s.trip == null ? null : tripReading(s.trip!, field),
      'nav' => s.nav == null ? null : navReading(s.nav!, field),
      'media' => s.media == null ? null : mediaReading(s.media!, field),
      'temps' => s.temps == null ? null : tempsReading(s.temps!, field),
      'motor' => s.motor == null ? null : motorReading(s.motor!, field),
      'today' => s.today == null ? null : todayReading(s.today!, field),
      'charging' => s.charging == null ? null : chargingReading(s.charging!, field),
      'lock' => s.lock == null ? null : lockReading(s.lock!, field),
      _ => throw StateError('no reading for $binding'),
    };
  }

  return {
    for (final MapEntry(:key, :value) in packBindings.entries)
      if (value.kind == BindKind.text) key: ?read(key),
  };
}

/// Each gauge binding's live fraction.
Map<String, (double, Level)> _fractions(_Seen s) => {
      if (s.hero case final v?) 'hero.dial': heroGauge(v, 'dial'),
      if (s.power case final v?) 'power.fraction': powerGauge(v, 'fraction'),
      if (s.battery case final v?) 'battery.level': batteryGauge(v, 'level'),
      if (s.media case final v?) 'media.progress': mediaGauge(v, 'progress'),
      if (s.motor case final v?) 'motor.torqueFraction': motorGauge(v, 'torqueFraction'),
      if (s.charging case final v?) 'charging.level': chargingGauge(v, 'level'),
      if (s.lock case final v?) 'lock.level': lockGauge(v, 'level'),
    };

double _width(String s) => (TextPainter(
      text: TextSpan(text: s, style: const TextStyle(fontFamily: 'Archivo', fontSize: 40)),
      textDirection: TextDirection.ltr,
    )..layout())
        .width;

void main() {
  test('every field a theme gets is a binding, or left out for a reason', () {
    final parsed = {for (final MapEntry(:key, :value) in viewFields().entries) for (final f in value) '$key.$f'};
    expect(parsed, fields.keys.toSet());
    final named = {for (final v in fields.values) for (final w in RegExp(r'[a-z]+\.[a-zA-Z0-9]+').allMatches(v)) w.group(0)!};
    final bound = {...named.where(packBindings.containsKey), ...derived};
    expect(packBindings.keys.toSet().difference(bound), isEmpty, reason: 'a binding no field carries');
    for (final v in fields.values) {
      if (RegExp(r'^[a-z]+\.[a-zA-Z0-9]+$').hasMatch(v)) expect(packBindings, contains(v));
    }
  });

  test('the names the spec gives are there', () {
    for (final n in const [
      'hero.text', 'hero.unit', 'hero.word', 'hero.dial', 'power.kw', 'power.fraction', 'power.limitedWord', 'mode.label', //
      'battery.soc', 'battery.level', 'range.value', 'range.unit', 'clock', 'trip.value', 'ride.odo', 'media.title', //
      'media.subtitle', 'media.progress',
    ]) {
      expect(packBindings, contains(n));
    }
  });

  test('the trip and the temperatures are bound only inside their controls; nothing on the lock names', () {
    for (final MapEntry(:key, :value) in packBindings.entries) {
      if (key.startsWith('trip.')) expect(value.onlyInside, 'trip', reason: key);
      if (key.startsWith('temps.')) expect(value.onlyInside, 'temps', reason: key);
      if (!key.startsWith('trip.') && !key.startsWith('temps.')) expect(value.onlyInside, isNull, reason: key);
    }
    expect(packBindings.keys.where((k) => k.startsWith('lock.') && k.contains('name')), isEmpty);
  });

  test('a gauge binds a fraction, text has its widest reading unless it is free text', () {
    const free = {'nav.instruction', 'nav.distance', 'nav.time', 'nav.total', 'nav.totals', 'charging.line', 'media.title', 'media.subtitle', 'charging.status', 'lock.date', 'lock.charge'};
    for (final MapEntry(:key, :value) in packBindings.entries) {
      if (value.kind == BindKind.text) expect(value.widest == null, free.contains(key), reason: key);
    }
  });

  group('the widest reading is the widest', () {
    setUp(() => _seen = _Seen());
    setUpAll(loadDashFonts);
    for (final (where, scenes) in [('dash', extremes.dashboard), ('lock', extremes.lock), ('charging', extremes.charging)]) {
      for (final MapEntry(key: name, value: extreme) in scenes.entries) {
        for (final palette in [classicTheme.defaultNight, classicTheme.defaultDay!]) {
          testWidgets('$where: $name, ${palette.id}', (tester) async {
            final d = await Dash.boot(tester, profiles.first, theme: const _Probe());
            d.container.read(themeProvider.notifier).setTheme(palette.palette);
            if (where == 'lock') d.vehicle.setLocked(true);
            if (where == 'charging') d.vehicle.setCharging(true);
            await d.settle();
            extreme(d);
            await d.settle();
            await tester.pump(const Duration(seconds: 2));
            await d.settle();
            final wider = <String>[], coloured = <String>[];
            final readings = _readings(_seen);
            for (final MapEntry(:key, :value) in readings.entries) {
              final widest = packBindings[key]!.widest;
              if (widest != null && _width(value.text) > _width(widest) + 0.5) wider.add('$key: "${value.text}" is wider than "$widest"');
              if (!packBindings[key]!.stateColoured && (value.level != Level.normal || value.dim)) coloured.add(key);
            }
            expect(wider, isEmpty);
            expect(coloured, isEmpty, reason: 'core colours only what the check holds in its state colours');
            for (final MapEntry(:key, value: (f, _)) in _fractions(_seen).entries) {
              expect(f, inInclusiveRange(0, 1), reason: key);
            }
            final read = {...readings.keys, ..._fractions(_seen).keys};
            final expected = {
              for (final MapEntry(:key, :value) in packBindings.entries)
                if (switch (where) {
                  'lock' => value.faces.contains(PackFace.lock),
                  'charging' => key.startsWith('charging.'),
                  _ => value.faces.contains(PackFace.dash),
                })
                  key,
            };
            expect(expected.difference(read), isEmpty, reason: 'every binding of the face is read');
          });
        }
      }
    }
  });
}
