import 'dart:ui' show Color;

import '../../models/vehicle_data.dart' show DriveMode;
import '../../theme/dash_theme.dart';

/// What a cluster is told, already decided by core: the rider's units, what
/// is stale, what is unknown (null, drawn as a dash, never a false 0), which
/// word a state goes by. A theme only draws these.

enum HeroKind { speed, park, reverse, hold }

/// The state word under or beside the speed.
enum StateWord { reverse, parkAssist, cruise, hillHold, ready, parked, noData }

class HeroView {
  const HeroView({
    required this.kind,
    required this.text,
    required this.unit,
    required this.stale,
    this.word,
    this.wordText,
    this.dial = 0,
    this.dialMax = 120,
    this.speed,
  });
  final HeroKind kind;

  /// The speed in the rider's unit as a number, whatever letter [text]
  /// shows (reverse still moves); null while stale.
  final int? speed;

  /// The speed in the rider's unit, or P, R or H; a dash when stale.
  final String text;
  final String unit;
  final bool stale;
  final StateWord? word;
  final String? wordText;

  /// 0..1 of [dialMax]: where a speed dial's needle sits, whatever letter
  /// [text] shows (reverse still moves). 0 while stale.
  final double dial;

  /// The dial's full scale in the rider's unit, from the fastest this
  /// scooter has gone (never a model's number): label the ticks from it.
  final int dialMax;

  @override
  bool operator ==(Object other) =>
      other is HeroView &&
      other.kind == kind &&
      other.text == text &&
      other.unit == unit &&
      other.stale == stale &&
      other.speed == speed &&
      other.word == word &&
      other.wordText == wordText &&
      other.dial == dial &&
      other.dialMax == dialMax;
  @override
  int get hashCode => Object.hash(
    kind,
    text,
    unit,
    stale,
    speed,
    word,
    wordText,
    dial,
    dialMax,
  );
}

class PowerView {
  const PowerView({
    required this.kw,
    required this.fraction,
    required this.regen,
    this.limited = false,
  });
  final double kw;

  /// -1..1 of what this scooter has reported as its peaks (`VehicleData.peaks`).
  final double fraction;
  final bool regen;

  /// The battery is holding the motor back (`VehicleData.batteryAtLimit`):
  /// a theme says so on its power readout, in a word and not by colour
  /// alone. It comes and goes with the throttle, so it is never a banner:
  /// one on every hard pull drew riders' eyes off the road (2026-12-01).
  final bool limited;

  @override
  bool operator ==(Object other) =>
      other is PowerView &&
      other.kw == kw &&
      other.fraction == fraction &&
      other.regen == regen &&
      other.limited == limited;
  @override
  int get hashCode => Object.hash(kw, fraction, regen, limited);
}

enum ModeKind { drive, custom, reverse, parked, charging }

class ModeView {
  const ModeView({
    required this.kind,
    required this.label,
    this.mode,
    required this.changeable,
  });
  final ModeKind kind;
  final String label;
  final DriveMode? mode;

  /// The mode picker may open now: a stop, motor on, not reverse.
  final bool changeable;

  /// The mode's own colour in [p], not the live accent: cruise turns the
  /// accent green, and NORMAL lit green would read as ECO.
  Color colorIn(DashPalette p) => switch (kind) {
    ModeKind.drive => p.accentFor(mode!),
    ModeKind.custom => p.diy,
    ModeKind.reverse => p.warning,
    ModeKind.parked => p.parked,
    ModeKind.charging => p.charging,
  };

  @override
  bool operator ==(Object other) =>
      other is ModeView &&
      other.kind == kind &&
      other.label == label &&
      other.mode == mode &&
      other.changeable == changeable;
  @override
  int get hashCode => Object.hash(kind, label, mode, changeable);
}

enum Level { normal, warning, critical }

class BatteryView {
  const BatteryView({
    required this.soc,
    required this.level,
    required this.charging,
    this.seen = false,
  });

  /// Null until the scooter reports one, unless an earlier session saw one:
  /// then that, with [seen] set.
  final int? soc;
  final Level level;
  final bool charging;

  /// [soc] is the last one seen, not a reading: draw it dimmed.
  final bool seen;

  @override
  bool operator ==(Object other) =>
      other is BatteryView &&
      other.soc == soc &&
      other.level == level &&
      other.charging == charging &&
      other.seen == seen;
  @override
  int get hashCode => Object.hash(soc, level, charging, seen);
}

class RangeView {
  const RangeView({
    required this.value,
    required this.unit,
    required this.approx,
    required this.limp,
    this.seen = false,
    this.peek = false,
  });
  final int? value;
  final String unit;
  final bool approx;
  final bool limp;

  /// [value] is the last one seen, not a reading: draw it dimmed.
  final bool seen;

  /// [value] is the scooter's own estimate, for a few seconds after a tap
  /// on the range, in place of the range learned from past rides. Core
  /// owns the tap; a theme draws [word] where it says "range".
  final bool peek;

  /// What the figure is, in capitals: the theme's caption word.
  String get word => limp
      ? 'LIMP'
      : peek
      ? 'BY SCOOTER'
      : 'RANGE';

  /// Limp range is critical wherever it is drawn: the scooter's limp mode
  /// is a critical alert ("Pull over when safe"), and the dash and the lock
  /// screen said it in two colours.
  Level get level => limp ? Level.critical : Level.normal;

  @override
  bool operator ==(Object other) =>
      other is RangeView &&
      other.value == value &&
      other.unit == unit &&
      other.approx == approx &&
      other.limp == limp &&
      other.seen == seen &&
      other.peek == peek;
  @override
  int get hashCode => Object.hash(value, unit, approx, limp, seen, peek);
}

/// Battery and range for the trip's row ([ClusterKit.batteryAside]), [shown]
/// while the theme's panel is off its battery page: a panel left on another
/// page would otherwise leave the rider with neither on screen. Never the
/// scooter's own estimate a tap on the range peeks at: here it has no word.
class BatteryAsideView {
  const BatteryAsideView({
    required this.shown,
    required this.battery,
    required this.range,
  });
  final bool shown;
  final BatteryView battery;
  final RangeView range;

  /// '82%', or a dash: never a false 0.
  String get socText => battery.soc == null ? '—' : '${battery.soc}%';

  /// The figure alone ('83'), or a dash; [RangeView.unit] beside it.
  String get rangeText => range.value == null ? '—' : '${range.value}';

  Color socColorIn(DashPalette p) => battery.soc == null || battery.seen
      ? p.ash
      : levelColor(battery.level, p, battery.charging ? p.charging : p.bone);
  Color rangeColorIn(DashPalette p) => range.value == null
      ? p.ash
      : levelColor(range.level, p, range.approx || range.seen ? p.ash : p.bone);

  @override
  bool operator ==(Object other) =>
      other is BatteryAsideView &&
      other.shown == shown &&
      other.battery == battery &&
      other.range == range;
  @override
  int get hashCode => Object.hash(shown, battery, range);
}

/// The odometer. The trip beside it is [TripView].
class RideView {
  const RideView({
    required this.odo,
    this.odoSeen = false,
    required this.distanceUnit,
  });

  /// Null before the first reading (a dash, never a false 0), unless an
  /// earlier session saw one: then that, with [odoSeen] set, dimmed.
  final String? odo;
  final bool odoSeen;
  final String distanceUnit;

  @override
  bool operator ==(Object other) =>
      other is RideView &&
      other.odo == odo &&
      other.odoSeen == odoSeen &&
      other.distanceUnit == distanceUnit;
  @override
  int get hashCode => Object.hash(odo, odoSeen, distanceUnit);
}

/// The trip figure: the trip meter, or with [ride] the distance since this
/// ride began, the rider's choice by a tap on it ([ClusterKit.trip]). The
/// theme labels it by [ride] ("TRIP" or "THIS RIDE") so the two are never
/// mistaken.
class TripView {
  const TripView({
    required this.ride,
    required this.value,
    required this.distanceUnit,
  });
  final bool ride;

  /// Null while this ride's distance has not come: a dash, never a false 0.
  final String? value;
  final String distanceUnit;

  String get text => value ?? '—';

  @override
  bool operator ==(Object other) =>
      other is TripView &&
      other.ride == ride &&
      other.value == value &&
      other.distanceUnit == distanceUnit;
  @override
  int get hashCode => Object.hash(ride, value, distanceUnit);
}

class NavView {
  const NavView({
    required this.active,
    required this.instruction,
    required this.distance,
    required this.time,
    required this.total,
  });
  final bool active;
  final String instruction;

  /// To the next turn.
  final String distance;

  /// How long the rest of the route takes ("23 min"): a duration, not an
  /// arrival time. Empty while the phone has not sent it.
  final String time;

  /// How far the rest of the route is ("7.6 km"); empty while not sent.
  final String total;

  /// The route left as Classic's bar says it: "7.6 km · 23 min".
  String get totals => [total, time].where((s) => s.isNotEmpty).join(' · ');

  @override
  bool operator ==(Object other) =>
      other is NavView &&
      other.active == active &&
      other.instruction == instruction &&
      other.distance == distance &&
      other.time == time &&
      other.total == total;
  @override
  int get hashCode => Object.hash(active, instruction, distance, time, total);
}

class MediaView {
  const MediaView({
    required this.hasTrack,
    required this.title,
    required this.subtitle,
    required this.playing,
    required this.progress,
    this.connected = false,
    this.hasProgress = false,
  });
  final bool hasTrack;
  final String title;

  /// The artist, or what the phone link is doing. Never the phone's name.
  final String subtitle;
  final bool playing;

  /// 0 while the app gives no position ([hasProgress]).
  final double progress;

  /// A phone is connected for media.
  final bool connected;

  /// The app gives a position and a length, so [progress] means something.
  final bool hasProgress;

  @override
  bool operator ==(Object other) =>
      other is MediaView &&
      other.hasTrack == hasTrack &&
      other.title == title &&
      other.subtitle == subtitle &&
      other.playing == playing &&
      other.progress == progress &&
      other.connected == connected &&
      other.hasProgress == hasProgress;
  @override
  int get hashCode => Object.hash(
    hasTrack,
    title,
    subtitle,
    playing,
    progress,
    connected,
    hasProgress,
  );
}

bool _same<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A temperature in the rider's unit, null while unknown (a motor
/// controller asleep reads exactly 0 with the motor off: unknown, not 0).
class TempView {
  const TempView(this.text, this.level);
  final String? text;
  final Level level;

  /// Its level's colour, [normal] while cool, ash while unknown.
  Color colorIn(DashPalette p, Color normal) =>
      text == null ? p.ash : levelColor(level, p, normal);

  @override
  bool operator ==(Object other) =>
      other is TempView && other.text == text && other.level == level;
  @override
  int get hashCode => Object.hash(text, level);
}

/// The four parts whose heat makes the scooter cut power, by the words the
/// heat banner and Classic's page use.
enum TempPart {
  motor('MOTOR'),
  controller('MCU'),
  bms('BMS'),
  pack('PACK');

  const TempPart(this.label);
  final String label;
}

/// The temperatures, as core decides them. A single figure shows [part]: the
/// motor, or while one part is warm or hot ([heat]) the one nearest or
/// furthest past its limit. [all] is the rider's choice to see all four
/// instead, a tap on the figure ([ClusterKit.temps]), kept until the next.
class TempsView {
  const TempsView({
    required this.part,
    required this.heat,
    required this.all,
    required this.motor,
    required this.controller,
    required this.bms,
    required this.pack,
    required this.unit,
  });
  final TempPart part;
  final bool heat;
  final bool all;
  final TempView motor;
  final TempView controller;
  final TempView bms;
  final TempView pack;

  /// °C or °F.
  final String unit;

  TempView of(TempPart p) => switch (p) {
    TempPart.motor => motor,
    TempPart.controller => controller,
    TempPart.bms => bms,
    TempPart.pack => pack,
  };

  /// [part]'s reading.
  TempView get single => of(part);

  /// "52 °C", or a dash while unknown.
  String textOf(TempPart p) => of(p).text == null ? '—' : '${of(p).text} $unit';

  @override
  bool operator ==(Object other) =>
      other is TempsView &&
      other.part == part &&
      other.heat == heat &&
      other.all == all &&
      other.motor == motor &&
      other.controller == controller &&
      other.bms == bms &&
      other.pack == pack &&
      other.unit == unit;
  @override
  int get hashCode =>
      Object.hash(part, heat, all, motor, controller, bms, pack, unit);
}

/// The motor, for a performance page. Power is [PowerView].
class MotorView {
  const MotorView({
    required this.torque,
    required this.torqueFraction,
    required this.rpm,
    required this.motor,
    required this.controller,
    required this.bms,
    required this.pack,
    required this.tempUnit,
  });

  /// Whole Nm.
  final String torque;

  /// 0..1 of the highest torque this scooter has reported (`VehicleData.peaks`).
  final double torqueFraction;

  /// Real rpm, "3,600".
  final String rpm;
  final TempView motor;

  /// The motor controller (MCU).
  final TempView controller;

  /// The battery's power electronics (PDU).
  final TempView bms;
  final TempView pack;
  final String tempUnit;

  @override
  bool operator ==(Object other) =>
      other is MotorView &&
      other.torque == torque &&
      other.torqueFraction == torqueFraction &&
      other.rpm == rpm &&
      other.motor == motor &&
      other.controller == controller &&
      other.bms == bms &&
      other.pack == pack &&
      other.tempUnit == tempUnit;
  @override
  int get hashCode => Object.hash(
    torque,
    torqueFraction,
    rpm,
    motor,
    controller,
    bms,
    pack,
    tempUnit,
  );
}

/// One drive mode's share of today's distance. [mode] is null for the
/// rider's own mode (colour it `custom`).
class ModeShare {
  const ModeShare({
    required this.label,
    required this.mode,
    required this.distance,
    required this.fraction,
  });
  final String label;
  final DriveMode? mode;
  final String distance;

  /// The longest = 1.
  final double fraction;

  Color colorIn(DashPalette p) => mode == null ? p.diy : p.accentFor(mode!);

  @override
  bool operator ==(Object other) =>
      other is ModeShare &&
      other.label == label &&
      other.mode == mode &&
      other.distance == distance &&
      other.fraction == fraction;
  @override
  int get hashCode => Object.hash(label, mode, distance, fraction);
}

/// The ride since the motor came on, and the scooter's own day counters.
class TodayView {
  const TodayView({
    required this.rideDistance,
    required this.distance,
    required this.top,
    required this.average,
    required this.used,
    required this.regen,
    required this.efficiency,
    required this.modes,
    required this.distanceUnit,
    required this.speedUnit,
    required this.efficiencyUnit,
  });

  /// This ride, not today.
  final String rideDistance;

  /// Today's distance, top and average speed.
  final String distance;
  final String top;
  final String average;

  /// kWh drawn from the pack today.
  final String used;

  /// Distance regen gave back today.
  final String regen;

  /// Wh per distance unit; null while core has no figure.
  final String? efficiency;
  final List<ModeShare> modes;
  final String distanceUnit;
  final String speedUnit;
  final String efficiencyUnit;

  @override
  bool operator ==(Object other) =>
      other is TodayView &&
      other.rideDistance == rideDistance &&
      other.distance == distance &&
      other.top == top &&
      other.average == average &&
      other.used == used &&
      other.regen == regen &&
      other.efficiency == efficiency &&
      _same(other.modes, modes) &&
      other.distanceUnit == distanceUnit &&
      other.speedUnit == speedUnit &&
      other.efficiencyUnit == efficiencyUnit;
  @override
  int get hashCode => Object.hash(
    rideDistance,
    distance,
    top,
    average,
    used,
    regen,
    efficiency,
    Object.hashAll(modes),
    distanceUnit,
    speedUnit,
    efficiencyUnit,
  );
}

/// What a full battery is worth in one mode. [mode] is null for the
/// rider's own mode. While the range shown is the learned one, [value] is
/// the scooter's figure corrected by the same factor, so the screen does
/// not say two things; during a peek ([RangeView.peek]) it is the
/// scooter's own again.
class ModeRange {
  const ModeRange({
    required this.label,
    required this.mode,
    required this.value,
    this.approx = false,
  });
  final String label;
  final DriveMode? mode;
  final String value;

  /// A rough learned figure, rounded to 5: draw [value] dimmed, as
  /// [RangeView.approx].
  final bool approx;

  Color colorIn(DashPalette p) => mode == null ? p.diy : p.accentFor(mode!);

  @override
  bool operator ==(Object other) =>
      other is ModeRange &&
      other.label == label &&
      other.mode == mode &&
      other.value == value &&
      other.approx == approx;
  @override
  int get hashCode => Object.hash(label, mode, value, approx);
}

enum ChargerKind { standard, boost, hyper }

/// What `ModeView.label` says while the scooter is on the charger.
const chargingModeLabel = 'CHARGING';

/// The charging screen, as core decides it.
class ChargingView {
  const ChargingView({
    required this.soc,
    this.whole,
    this.tenth,
    required this.status,
    required this.charging,
    required this.complete,
    required this.notCharging,
    required this.balancing,
    required this.charger,
    required this.to80At,
    required this.fullAt,
    required this.rateKw,
    required this.addedKwh,
    required this.started,
    required this.pack,
    required this.tempUnit,
    required this.limit,
    required this.ranges,
    required this.distanceUnit,
    this.stale = false,
    this.connected = true,
  });

  /// The scooter's data stopped arriving: what is shown may no longer be true.
  final bool stale;

  final bool connected;
  bool get hasTelemetry => connected && !stale;

  final int? soc;

  /// The scooter's precise level as the charging screen shows it, 82.4 %
  /// as [whole] 82 and [tenth] ".4". Themes can place the decimal with the
  /// number or style it separately. Both are null unless the rider enabled
  /// charging decimals and the precise level is known: then [soc] is shown.
  /// The scooter's whole number (on the dashboards) can be one higher: it
  /// rounds the same level its own way (2026-12-07 log: never a full
  /// percent apart in 20 312 heartbeats).
  final int? whole;
  final String? tenth;

  /// The big number a charging face draws.
  int? get shownSoc => whole ?? soc;

  /// Core's status line, as on the lock screen ("Hypercharging",
  /// "Charging slowly", "Charged. Safe to unplug").
  final String status;

  /// [status] where it says more than the mode's [chargingModeLabel], for a
  /// face that shows the mode beside it; null for plain charging, which
  /// the mode already says.
  String? get statusBesideMode =>
      status.toUpperCase() == chargingModeLabel ? null : status;

  /// Energy is going in: not complete, not waiting on the charger.
  final bool charging;
  final bool complete;

  /// The charger is connected and nothing goes in: check the connection.
  final bool notCharging;
  final bool balancing;
  final ChargerKind charger;

  /// Clock times, only while [charging] and on a trusted clock; 80 % only
  /// under 80 %.
  final String? to80At;
  final String? fullAt;

  /// kW, only while [charging] and above 0.
  final String? rateKw;

  /// kWh in this session.
  final String addedKwh;

  /// When the session began; "before HH:MM" when OpenDash started mid-charge.
  final String? started;
  final TempView pack;
  final String tempUnit;

  /// The charge limit in %, only on a charger that stops at it
  /// (hypercharging); 100 is none.
  final int? limit;
  final List<ModeRange> ranges;
  final String distanceUnit;

  @override
  bool operator ==(Object other) =>
      other is ChargingView &&
      other.soc == soc &&
      other.whole == whole &&
      other.tenth == tenth &&
      other.stale == stale &&
      other.connected == connected &&
      other.status == status &&
      other.charging == charging &&
      other.complete == complete &&
      other.notCharging == notCharging &&
      other.balancing == balancing &&
      other.charger == charger &&
      other.to80At == to80At &&
      other.fullAt == fullAt &&
      other.rateKw == rateKw &&
      other.addedKwh == addedKwh &&
      other.started == started &&
      other.pack == pack &&
      other.tempUnit == tempUnit &&
      other.limit == limit &&
      _same(other.ranges, ranges) &&
      other.distanceUnit == distanceUnit;
  @override
  int get hashCode => Object.hashAll([
    soc,
    whole,
    tenth,
    stale,
    connected,
    status,
    charging,
    complete,
    notCharging,
    balancing,
    charger,
    to80At,
    fullAt,
    rateKw,
    addedKwh,
    started,
    pack,
    tempUnit,
    limit,
    Object.hashAll(ranges),
    distanceUnit,
  ]);
}

/// One past charging session.
class ChargeRow {
  const ChargeRow({
    required this.date,
    required this.from,
    required this.to,
    required this.kwh,
    required this.minutes,
  });

  /// "Nov 08".
  final String date;
  final int from;
  final int to;
  final String kwh;
  final int minutes;

  @override
  bool operator ==(Object other) =>
      other is ChargeRow &&
      other.date == date &&
      other.from == from &&
      other.to == to &&
      other.kwh == kwh &&
      other.minutes == minutes;
  @override
  int get hashCode => Object.hash(date, from, to, kwh, minutes);
}

/// What the lock screen shows beside the keys. No name, ever: a name on a
/// parked, locked scooter tells a passer-by whose it is.
class LockView {
  const LockView({
    required this.time,
    required this.date,
    required this.soc,
    this.tenth,
    required this.socSeen,
    required this.level,
    required this.range,
    required this.rangeDim,
    required this.limp,
    required this.unit,
    required this.charge,
    required this.notCharging,
  });

  /// `--:--` until the clock is trusted.
  final String time;

  /// "Sat 29 Nov" in the rider's order; null while the clock is not trusted.
  final String? date;

  /// Null until the scooter reports one, unless an earlier session saw one:
  /// then that, with [socSeen] set, to be drawn dimmed.
  final int? soc;

  /// A charging level's opt-in fractional percent, in the form ".4".
  /// Null when the setting is off, the scooter is not charging, or a precise
  /// level is not known.
  final String? tenth;
  final bool socSeen;
  final Level level;

  /// In the rider's unit, null while unknown.
  final int? range;

  /// Approximate or last seen: drawn dimmed.
  final bool rangeDim;
  final bool limp;

  /// As [RangeView.level]: critical in limp mode.
  Level get rangeLevel => limp ? Level.critical : Level.normal;
  final String unit;

  /// The charger's line ("Charging", "Not charging", ...), null off the charger.
  final String? charge;

  /// Plugged in and not charging: the line in the warning colour.
  final bool notCharging;

  @override
  bool operator ==(Object other) =>
      other is LockView &&
      other.time == time &&
      other.date == date &&
      other.soc == soc &&
      other.tenth == tenth &&
      other.socSeen == socSeen &&
      other.level == level &&
      other.range == range &&
      other.rangeDim == rangeDim &&
      other.limp == limp &&
      other.unit == unit &&
      other.charge == charge &&
      other.notCharging == notCharging;
  @override
  int get hashCode => Object.hash(
    time,
    date,
    soc,
    tenth,
    socSeen,
    level,
    range,
    rangeDim,
    limp,
    unit,
    charge,
    notCharging,
  );
}

/// A colour for a [Level] in [p], with [normal] for the calm case.
Color levelColor(Level l, DashPalette p, Color normal) => switch (l) {
  Level.normal => normal,
  Level.warning => p.warning,
  Level.critical => p.critical,
};

/// What a pack's binding reads, as core decides it: the text, and core's
/// state colour by name. A [level] above normal is drawn in the palette's
/// warning or critical, [dim] in ash, and [role] in that colour of the
/// palette (`accent` for the live accent), whatever colour the pack asked
/// for. Held to `packBindings` (widest reading, which bindings core colours,
/// and in what) by `test/theme_pack/pack_bindings_test.dart`.
class Reading {
  const Reading(
    this.text, {
    this.level = Level.normal,
    this.dim = false,
    this.role,
  });
  final String text;
  final Level level;
  final bool dim;

  /// A colour of the palette by name that says the state: `eco` for a
  /// charge that is full, `charging` for regen.
  final String? role;

  /// Not known (a dash) or nothing to say: a unit is not drawn after it.
  bool get unknown => text == _dash || text.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is Reading &&
      other.text == text &&
      other.level == level &&
      other.dim == dim &&
      other.role == role;
  @override
  int get hashCode => Object.hash(text, level, dim, role);
}

Never _unknown(String view, String field) =>
    throw ArgumentError('$view.$field is not a reading');

const _dash = '—';

Reading _temp(TempView t) => t.text == null
    ? const Reading(_dash, dim: true)
    : Reading(t.text!, level: t.level);

/// The state word's colour, as every theme has drawn it: reverse and no
/// data in the warning colour, cruise in ECO's, park assist in NORMAL's,
/// ready and hill hold in the live accent, parked in ash.
Reading _word(HeroView v, String text) => switch (v.word) {
  StateWord.reverse || StateWord.noData => Reading(text, level: Level.warning),
  StateWord.cruise => Reading(text, role: 'eco'),
  StateWord.parkAssist => Reading(text, role: 'normal'),
  StateWord.ready || StateWord.hillHold => Reading(text, role: 'accent'),
  StateWord.parked || null => Reading(text, dim: true),
};

Reading heroReading(HeroView v, String field) => switch (field) {
  'text' => Reading(
    v.text,
    level: v.kind == HeroKind.reverse ? Level.warning : Level.normal,
    dim: v.stale && v.kind != HeroKind.reverse,
  ),
  'speed' =>
    v.speed == null ? const Reading(_dash, dim: true) : Reading('${v.speed}'),
  'unit' => Reading(v.unit),
  'word' => Reading(
    v.wordText ?? '',
    level: v.word == StateWord.reverse || v.word == StateWord.noData
        ? Level.warning
        : Level.normal,
  ),
  // The line under the speed: what the scooter is doing, else the unit.
  'caption' =>
    v.wordText == null ? Reading(v.unit, dim: true) : _word(v, v.wordText!),
  // The state word on two lines, broken at its first space.
  'stacked' =>
    v.wordText == null
        ? const Reading('')
        : _word(v, v.wordText!.replaceFirst(' ', '\n')),
  // The gear: D while it drives, H on a hill hold; nothing parked, in
  // reverse or on a stale reading.
  'gear' => Reading(
    v.stale || v.kind == HeroKind.park || v.kind == HeroKind.reverse
        ? ''
        : (v.kind == HeroKind.hold ? 'H' : 'D'),
  ),
  _ => _unknown('hero', field),
};

Reading _powerWord(PowerView v, String out) => v.regen
    ? const Reading('REGEN', role: 'charging')
    : v.limited
    ? const Reading('LIMIT', level: Level.warning)
    : Reading(out);

Reading powerReading(PowerView v, String field) => switch (field) {
  'kw' => Reading(v.kw.toStringAsFixed(1)),
  'magnitude' => Reading(v.kw.abs().toStringAsFixed(1)),
  'limitedWord' => Reading(
    v.limited ? 'LIMITED' : '',
    level: v.limited ? Level.warning : Level.normal,
  ),
  'word' => _powerWord(v, 'POWER'),
  'shortWord' => _powerWord(v, 'PWR'),
  _ => _unknown('power', field),
};

Reading modeReading(ModeView v, String field) =>
    field == 'label' ? Reading(v.label) : _unknown('mode', field);

Reading batteryReading(BatteryView v, String field) => switch (field) {
  'soc' =>
    v.soc == null
        ? const Reading(_dash, dim: true)
        : Reading('${v.soc}%', level: v.level, dim: v.seen),
  'value' =>
    v.soc == null
        ? const Reading(_dash, dim: true)
        : Reading(
            '${v.soc}',
            level: v.level,
            dim: v.seen,
            role: v.charging ? 'charging' : null,
          ),
  _ => _unknown('battery', field),
};

Reading rangeReading(RangeView v, String field) => switch (field) {
  'value' =>
    v.value == null
        ? const Reading(_dash, dim: true)
        : Reading('${v.value}', level: v.level, dim: v.approx || v.seen),
  'unit' => Reading(v.unit),
  'word' => Reading(v.word, level: v.level),
  'unitWord' => Reading('${v.unit} ${v.word}', level: v.level),
  _ => _unknown('range', field),
};

Reading clockReading(String time) => Reading(time);

Reading rideReading(RideView v, String field) => switch (field) {
  'odo' =>
    v.odo == null
        ? const Reading(_dash, dim: true)
        : Reading(v.odo!, dim: v.odoSeen),
  'unit' => Reading(v.distanceUnit),
  _ => _unknown('ride', field),
};

Reading tripReading(TripView v, String field) => switch (field) {
  'value' => Reading(v.text, dim: v.value == null),
  'unit' => Reading(v.distanceUnit),
  'word' => Reading(v.ride ? 'THIS RIDE' : 'TRIP'),
  _ => _unknown('trip', field),
};

Reading navReading(NavView v, String field) => switch (field) {
  'instruction' => Reading(v.instruction),
  'distance' => Reading(v.distance.isEmpty ? _dash : v.distance),
  'time' => Reading(v.time),
  'total' => Reading(v.total),
  'totals' => Reading(v.totals),
  _ => _unknown('nav', field),
};

Reading mediaReading(MediaView v, String field) => switch (field) {
  'title' => Reading(v.title, dim: !v.hasTrack),
  'subtitle' => Reading(v.subtitle),
  'connected' =>
    v.connected ? const Reading('PHONE') : const Reading('NO PHONE', dim: true),
  _ => _unknown('media', field),
};

Reading tempsReading(TempsView v, String field) => switch (field) {
  'text' => _temp(v.single),
  'unit' => Reading(v.unit),
  'motor' => _temp(v.motor),
  'controller' => _temp(v.controller),
  'bms' => _temp(v.bms),
  'pack' => _temp(v.pack),
  // The part the one figure shows, in its level's colour.
  'label' => Reading(v.part.label, level: v.single.level),
  'motorLabel' => Reading(TempPart.motor.label, level: v.motor.level),
  'controllerLabel' => Reading(
    TempPart.controller.label,
    level: v.controller.level,
  ),
  'bmsLabel' => Reading(TempPart.bms.label, level: v.bms.level),
  'packLabel' => Reading(TempPart.pack.label, level: v.pack.level),
  _ => _unknown('temps', field),
};

Reading motorReading(MotorView v, String field) => switch (field) {
  'torque' => Reading(v.torque),
  'rpm' => Reading(v.rpm),
  'motorTemp' => _temp(v.motor),
  'controllerTemp' => _temp(v.controller),
  'bmsTemp' => _temp(v.bms),
  'packTemp' => _temp(v.pack),
  'tempUnit' => Reading(v.tempUnit),
  // Each part's name, in its level's colour: a hot part reads hot twice.
  'motorLabel' => Reading(TempPart.motor.label, level: v.motor.level),
  'controllerLabel' => Reading(
    TempPart.controller.label,
    level: v.controller.level,
  ),
  'bmsLabel' => Reading(TempPart.bms.label, level: v.bms.level),
  'packLabel' => Reading(TempPart.pack.label, level: v.pack.level),
  _ => _unknown('motor', field),
};

Reading todayReading(TodayView v, String field) => switch (field) {
  'rideDistance' => Reading(v.rideDistance),
  'distance' => Reading(v.distance),
  'top' => Reading(v.top),
  'average' => Reading(v.average),
  'used' => Reading(v.used),
  'regen' => Reading(v.regen),
  'efficiency' => Reading(v.efficiency ?? _dash),
  'distanceUnit' => Reading(v.distanceUnit),
  'speedUnit' => Reading(v.speedUnit),
  'efficiencyUnit' => Reading(v.efficiencyUnit),
  _ => _unknown('today', field),
};

/// The charger's line beside the mode's word, as Apex first drew it: what
/// [ChargingView.status] adds to CHARGING, and what is wrong or going on.
String chargingLine(ChargingView v) => [
  if (v.statusBesideMode case final s?) s.toUpperCase(),
  if (v.notCharging) 'CHECK CHARGER CONNECTION',
  if (v.balancing) 'BALANCING CELLS',
].join(' · ');

Reading chargingReading(ChargingView v, String field) => switch (field) {
  'soc' =>
    v.shownSoc == null
        ? const Reading(_dash, dim: true)
        : Reading('${v.shownSoc}', dim: v.notCharging || v.stale),
  'tenth' => Reading(v.tenth ?? ''),
  // ".4%", or the sign alone at a whole number.
  'tenthSign' => Reading('${v.tenth ?? ''}%'),
  'status' => Reading(v.status, dim: v.notCharging || v.stale),
  'line' => Reading(
    chargingLine(v),
    level: v.notCharging ? Level.warning : Level.normal,
  ),
  'fullWord' =>
    v.complete ? const Reading('FULL', role: 'eco') : const Reading(''),
  'charger' => Reading(switch (v.charger) {
    ChargerKind.hyper => 'HYPER',
    ChargerKind.boost => 'BOOST',
    ChargerKind.standard => 'STANDARD',
  }),
  'stale' =>
    v.stale
        ? const Reading('NO DATA', level: Level.warning)
        : const Reading(''),
  'to80At' => Reading(v.to80At ?? ''),
  'fullAt' => Reading(v.fullAt ?? ''),
  'rateKw' => Reading(v.rateKw ?? ''),
  'addedKwh' => Reading(v.addedKwh),
  'started' => Reading(v.started ?? _dash),
  'packTemp' => _temp(v.pack),
  'limit' => Reading(v.limit == null ? '' : '${v.limit}%'),
  'limitWord' => Reading(
    v.limit == null
        ? ''
        : v.limit! >= 100
        ? 'NONE'
        : '${v.limit}%',
  ),
  'tempUnit' => Reading(v.tempUnit),
  'distanceUnit' => Reading(v.distanceUnit),
  _ => _unknown('charging', field),
};

Reading lockReading(LockView v, String field) => switch (field) {
  'time' => Reading(v.time),
  'date' => Reading(v.date ?? ''),
  'soc' =>
    v.soc == null
        ? const Reading(_dash, dim: true)
        : Reading('${v.soc}${v.tenth ?? ''}%', level: v.level, dim: v.socSeen),
  'value' =>
    v.soc == null
        ? const Reading(_dash, dim: true)
        : Reading('${v.soc}${v.tenth ?? ''}', level: v.level, dim: v.socSeen),
  'range' =>
    v.range == null
        ? const Reading(_dash, dim: true)
        : Reading('${v.range}', level: v.rangeLevel, dim: v.rangeDim),
  'unit' => Reading(v.unit),
  'unitWord' => Reading(
    '${v.unit} ${v.limp ? 'limp' : 'range'}'.toUpperCase(),
    level: v.rangeLevel,
  ),
  'charge' => Reading(
    v.charge ?? '',
    level: v.notCharging ? Level.warning : Level.normal,
  ),
  _ => _unknown('lock', field),
};

double _unit(double x) => x.isNaN ? 0 : x.clamp(0.0, 1.0);

/// What a gauge binding reads: its 0..1, the level `fillByLevel` draws it
/// in, and core's own colour for its state: [dim] (last seen, not a reading)
/// in ash, [role] (on the charger) in that colour, with `fillByLevel`.
class GaugeReading {
  const GaugeReading(
    this.value,
    this.level, {
    this.dim = false,
    this.role,
    this.regen = false,
    this.scaleMax,
  });
  final double value;
  final Level level;
  final bool dim;
  final String? role;

  /// Power going back in: a gauge with `regenFill` draws in that colour.
  final bool regen;

  /// The binding's full scale in the rider's unit, where it has one: what
  /// core labels a gauge's ticks from.
  final int? scaleMax;
}

GaugeReading gaugeReading({
  HeroView? hero,
  PowerView? power,
  BatteryView? battery,
  MediaView? media,
  MotorView? motor,
  ChargingView? charging,
  LockView? lock,
  required String field,
}) {
  if (hero != null)
    return GaugeReading(
      heroGauge(hero, field).$1,
      Level.normal,
      scaleMax: hero.dialMax,
    );
  if (power != null)
    return GaugeReading(
      powerGauge(power, field).$1,
      Level.normal,
      regen: power.fraction < 0,
    );
  if (battery != null)
    return GaugeReading(
      batteryGauge(battery, field).$1,
      battery.level,
      dim: battery.seen,
      role: battery.charging ? 'charging' : null,
      scaleMax: 100,
    );
  if (media != null)
    return GaugeReading(mediaGauge(media, field).$1, Level.normal);
  if (motor != null)
    return GaugeReading(motorGauge(motor, field).$1, Level.normal);
  if (charging != null)
    return GaugeReading(
      chargingGauge(charging, field).$1,
      Level.normal,
      scaleMax: 100,
    );
  return GaugeReading(
    lockGauge(lock!, field).$1,
    lock.level,
    dim: lock.socSeen,
    role: lock.charge != null ? 'charging' : null,
    scaleMax: 100,
  );
}

/// A gauge binding's 0..1, and the level `fillByLevel` draws it in.
(double, Level) heroGauge(HeroView v, String field) =>
    field == 'dial' ? (_unit(v.dial), Level.normal) : _unknown('hero', field);
(double, Level) powerGauge(PowerView v, String field) => field == 'fraction'
    ? (_unit(v.fraction.abs()), Level.normal)
    : _unknown('power', field);
(double, Level) batteryGauge(BatteryView v, String field) => field == 'level'
    ? (_unit((v.soc ?? 0) / 100), v.level)
    : _unknown('battery', field);
(double, Level) mediaGauge(MediaView v, String field) => field == 'progress'
    ? (v.hasProgress ? _unit(v.progress) : 0.0, Level.normal)
    : _unknown('media', field);
(double, Level) motorGauge(MotorView v, String field) =>
    field == 'torqueFraction'
    ? (_unit(v.torqueFraction), Level.normal)
    : _unknown('motor', field);
(double, Level) chargingGauge(ChargingView v, String field) => field == 'level'
    ? (_unit((v.shownSoc ?? 0) / 100), Level.normal)
    : _unknown('charging', field);
(double, Level) lockGauge(LockView v, String field) => field == 'level'
    ? (_unit((v.soc ?? 0) / 100), v.level)
    : _unknown('lock', field);

typedef ChargingPowerView = ({double? kw, double ratingW, bool? balancing});

typedef WeatherView = ({
  bool gps,
  double? celsius,
  int? conditions,
  bool? day,
  int? aqi,
  bool useF,
});
