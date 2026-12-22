import '../models/vehicle_data.dart';
import '../services/fault_catalog.dart';
import '../services/storage_wear.dart';
import 'cell_verdict.dart';
import 'memory_guard.dart';

enum DiagHealth { good, attention, problem, unknown }

enum LinkState { good, attention, problem, mock }

enum DiagCardId { battery, motor, faults, switches, links, headUnit }

/// One card of the Diagnostics overview: a part of the scooter, how it is
/// in a word, and one number.
class DiagCard {
  const DiagCard({required this.id, required this.title, required this.health, required this.state, required this.value, required this.detail, this.heat});
  final DiagCardId id;
  final String title;
  final DiagHealth health;
  final String state;
  final String value;
  final String detail;

  /// How close to its limit, 0 to 1 and past: the motor card's heat scale.
  final double? heat;
}

class DiagOverview {
  const DiagOverview(this.cards);
  final List<DiagCard> cards;

  List<DiagCard> get needLook => [for (final c in cards) if (c.health == DiagHealth.attention || c.health == DiagHealth.problem) c];

  DiagHealth get worst => cards.any((c) => c.health == DiagHealth.problem)
      ? DiagHealth.problem
      : cards.any((c) => c.health == DiagHealth.attention)
          ? DiagHealth.attention
          : DiagHealth.good;

  List<DiagCard> get unread => [for (final c in cards) if (c.health == DiagHealth.unknown) c];

  String get headline => switch (needLook.length) {
        0 => unread.isEmpty ? 'All good' : 'Nothing wrong seen',
        1 => '1 thing to look at',
        final n => '$n things to look at',
      };

  String get subline => needLook.isNotEmpty
      ? [for (final c in needLook) '${c.title}: ${c.state.toLowerCase()}'].join(' · ')
      : unread.isEmpty
          ? 'Nothing needs a look.'
          : '${unread.length} not read yet: ${[for (final c in unread) c.title].join(', ')}.';
}

class OverviewInputs {
  const OverviewInputs({
    required this.cells,
    required this.vehicle,
    required this.canFaults,
    required this.scooterLink,
    required this.busLink,
    required this.availableMb,
    required this.wear,
    this.switchesTried = 0,
  });
  final CellVerdict cells;
  final VehicleData vehicle;

  /// The severities of the bus's live fault bits.
  final List<FaultSeverity> canFaults;
  final LinkState scooterLink;
  final LinkState busLink;
  final int? availableMb;
  final StorageWear? wear;

  /// Switches seen working on Live data since it last opened.
  final int switchesTried;
}

/// What the overview says, from what each page already judges: the cell
/// verdict, the scooter's own thermal limits and faults, the links, and
/// the head unit's memory and storage. Nothing of its own.
DiagOverview diagOverview(OverviewInputs i) {
  final v = i.vehicle;

  final cellHealth = switch (i.cells.kind) {
    CellVerdictKind.balanced => DiagHealth.good,
    CellVerdictKind.slightlyUneven || CellVerdictKind.uneven => DiagHealth.attention,
    CellVerdictKind.weak || CellVerdictKind.over => DiagHealth.problem,
    CellVerdictKind.waiting || CellVerdictKind.notShared => DiagHealth.unknown,
  };
  final battery = DiagCard(
    id: DiagCardId.battery,
    title: 'Battery',
    health: cellHealth,
    state: i.cells.known ? i.cells.title : (i.cells.kind == CellVerdictKind.notShared ? 'Cells not shared' : 'Waiting'),
    value: v.socKnown ? '${v.batterySoc}%' : '–',
    detail: i.cells.spreadMv == null ? 'Charge from the scooter' : 'Cells ${i.cells.spreadMv!.round()} mV apart',
  );

  final tempsKnown = v.motorTempKnown || v.mcuTempKnown;
  // The one nearer the point where the scooter starts holding power back,
  // by the limits it reports.
  final lim = v.thermalLimits;
  final pairs = [
    if (v.motorTempKnown) ('Motor', v.motorTemp, lim.motorWarn),
    if (v.mcuTempKnown) ('Controller', v.mcuTemp, lim.mcuWarn),
  ];
  final nearer = pairs.isEmpty ? null : pairs.reduce((a, b) => b.$2 / b.$3 > a.$2 / a.$3 ? b : a);
  final motor = DiagCard(
    id: DiagCardId.motor,
    title: 'Motor and controller',
    health: !tempsKnown
        ? DiagHealth.unknown
        : v.thermalHot
            ? DiagHealth.problem
            : v.thermalWarm || v.deratingActive
                ? DiagHealth.attention
                : DiagHealth.good,
    state: !tempsKnown
        ? 'Asleep'
        : v.thermalHot
            ? 'Too hot'
            : v.thermalWarm
                ? 'Warm'
                : v.deratingActive
                    ? 'Holding power back'
                    : 'Cool',
    value: [if (v.motorTempKnown) '${v.motorTemp}°', if (v.mcuTempKnown) '${v.mcuTemp}°'].join(' · ').ifEmpty('–'),
    detail: nearer == null ? 'Reads once the scooter is on' : '${nearer.$1} ${nearer.$2}° of ${nearer.$3}°',
    heat: nearer == null ? null : nearer.$2 / nearer.$3,
  );

  final severe = i.canFaults.any((s) => s == FaultSeverity.critical || s == FaultSeverity.error);
  final warned = i.canFaults.any((s) => s == FaultSeverity.warning);
  final faults = DiagCard(
    id: DiagCardId.faults,
    title: 'Faults',
    health: v.faultActive || severe
        ? DiagHealth.problem
        : warned
            ? DiagHealth.attention
            : DiagHealth.good,
    state: v.faultActive || severe ? 'Active' : (warned ? 'A warning' : 'None now'),
    value: v.faultActive ? (v.faultCode.isEmpty ? '1' : v.faultCode) : '${i.canFaults.where((s) => s != FaultSeverity.info).length}',
    detail: v.faultActive ? 'Active now' : (severe || warned ? 'Live from the bus' : 'Nothing active'),
  );

  final heard = v.liveInputs != null;
  final switches = DiagCard(
    id: DiagCardId.switches,
    title: 'Switches',
    health: heard ? DiagHealth.good : DiagHealth.unknown,
    state: heard ? 'Reporting' : 'No signal',
    value: heard ? '${i.switchesTried} of 8 tried' : '–',
    detail: 'Test each on Live data',
  );

  DiagHealth linkHealth(LinkState s) => switch (s) {
        LinkState.good || LinkState.mock => DiagHealth.good,
        LinkState.attention => DiagHealth.attention,
        LinkState.problem => DiagHealth.problem,
      };
  final linkWorst = [linkHealth(i.scooterLink), linkHealth(i.busLink)]
      .reduce((a, b) => a == DiagHealth.problem || b == DiagHealth.problem ? DiagHealth.problem : (a == DiagHealth.attention || b == DiagHealth.attention ? DiagHealth.attention : DiagHealth.good));
  final mock = i.scooterLink == LinkState.mock;
  final links = DiagCard(
    id: DiagCardId.links,
    title: 'Connections',
    health: linkWorst,
    state: mock ? 'Mock data' : (linkWorst == DiagHealth.good ? 'Linked' : (i.scooterLink == LinkState.problem ? 'Scooter not linked' : 'Bus quiet')),
    value: 'Scooter · bus',
    detail: mock ? 'No scooter: the mock provider' : 'Details on System',
  );

  final w = i.wear;
  final worn = w != null && (w.pastRatedLife || w.spareLow);
  final low = i.availableMb != null && i.availableMb! <= MemoryGuard.pressureAvailableMb;
  final headUnit = DiagCard(
    id: DiagCardId.headUnit,
    title: 'Head unit',
    health: i.availableMb == null && w == null
        ? DiagHealth.unknown
        : low || worn
            ? DiagHealth.attention
            : DiagHealth.good,
    state: low ? 'Short of memory' : (worn ? 'Storage worn' : (i.availableMb == null && w == null ? 'Not read yet' : 'Fine')),
    value: i.availableMb == null ? '–' : '${(i.availableMb! / 1000).toStringAsFixed(1)} GB',
    detail: w == null || w.life == null || w.life == 0 ? 'Memory free now' : 'Memory free · storage ${StorageWear.lifeText(w.life).toLowerCase()}',
  );

  return DiagOverview([battery, motor, faults, switches, links, headUnit]);
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
