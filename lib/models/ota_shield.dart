/// One firmware update Ola offered that OTA Shield held back, as its daemon
/// recorded it. [atMs] is the head unit's clock when it came, which may have
/// been the firmware build date if the network had not set it yet.
class OtaShieldOffer {
  const OtaShieldOffer({required this.atMs, required this.reminder, required this.upgrades});
  final int atMs;

  /// A repeat of an offer already made.
  final bool reminder;
  final List<OtaShieldUpgrade> upgrades;

  static OtaShieldOffer fromMap(Map<Object?, Object?> m) => OtaShieldOffer(
        atMs: _int(m['at']) ?? 0,
        reminder: m['reminder'] == true,
        upgrades: [
          for (final u in _list(m['upgrades']))
            if (u is Map) OtaShieldUpgrade.fromMap(u),
        ],
      );
}

class OtaShieldUpgrade {
  const OtaShieldUpgrade({required this.component, required this.from, required this.to, required this.bytes});
  final String component;
  final String from;
  final String to;
  final int bytes;

  static OtaShieldUpgrade fromMap(Map<Object?, Object?> m) => OtaShieldUpgrade(
        component: _str(m['component']) ?? '',
        from: _str(m['from']) ?? '',
        to: _str(m['to']) ?? '',
        bytes: _int(m['size']) ?? 0,
      );
}

/// What OTA Shield's own service says (1.1.0 on, its API version 2).
/// [activated] is OTA Shield's saved intent, not proof its daemon runs:
/// [OtaShieldReport.running] is that.
class OtaShieldService {
  const OtaShieldService({
    required this.activated,
    required this.failsafe,
    this.step,
    this.activation,
    this.activationStep,
    this.activationError,
  });
  final bool activated;

  /// Its boot fail-safe has cut the scooter off from Ola's cloud (port 443
  /// refused, cloud service stopped): no updates, but no Ola app either.
  final bool failsafe;

  /// Its activation step ("IDLE", "STARTING_DAEMON", "ACTIVATED", "FAILED").
  final String? step;

  /// The activation OpenDash started: "running", "done" or "failed".
  final String? activation;
  final String? activationStep;

  /// OTA Shield's own words for a failed activation; shown, never logged.
  final String? activationError;

  /// An activation is under way, OpenDash's or one started in OTA Shield.
  bool get activating => activation == 'running' || !const {null, 'IDLE', 'ACTIVATED', 'FAILED'}.contains(step);

  /// The step to show: OpenDash's own activation's, else OTA Shield's.
  String? get currentStep => activation == 'running' ? activationStep : step;

  static OtaShieldService? fromMap(Object? m) {
    if (m is! Map) return null;
    final a = m['activation'];
    return OtaShieldService(
      activated: m['activated'] == true,
      failsafe: m['failsafe'] == true,
      step: _str(m['step']),
      activation: a is Map ? _str(a['phase']) : null,
      activationStep: a is Map ? _str(a['step']) : null,
      activationError: a is Map ? _str(a['error']) : null,
    );
  }
}

/// What OTA Shield's daemon answered on its local control port. Not
/// [running] when nothing answered: the block is off, or OTA Shield was
/// never activated since the head unit started. [service] is null for an
/// OTA Shield before 1.1.0, whose service OpenDash does not use.
class OtaShieldReport {
  const OtaShieldReport({
    required this.running,
    this.blocked,
    this.inBytes,
    this.outBytes,
    this.offerCount,
    this.offers = const [],
    this.service,
    this.foreign = false,
  });
  final bool running;

  /// The app named OTA Shield on the head unit is not signed by the key the
  /// catalog names: its port and service are not listened to, and nothing
  /// is asked of it.
  final bool foreign;

  /// Firmware messages dropped, as its daemon counts them.
  final int? blocked;

  /// Cloud traffic its daemon let through: the Ola app still works.
  final int? inBytes;
  final int? outBytes;

  /// Offers on its record, of which [offers] holds the newest few.
  final int? offerCount;
  final List<OtaShieldOffer> offers;
  final OtaShieldService? service;

  /// Its fail-safe is up: Ola can send nothing, so nothing gets through.
  bool get failsafe => service?.failsafe ?? false;

  /// Nothing Ola sends can reach the scooter: blocking, or cut off.
  bool get keepsUpdatesOut => running || failsafe;

  /// Why the rider should look: a copy not signed by OTA Shield's
  /// developer ("foreign"), or, only for a block they switched on, its
  /// fail-safe cut the scooter off ("failsafe"), its activation failed at
  /// power-on or in OTA Shield ("failed"), or it was activated and its
  /// blocker is gone ("stopped"). Never activated, or turned off by the
  /// rider, reads IDLE and is not a problem; nor is an OTA Shield whose
  /// service OpenDash does not use.
  String? get problem {
    if (foreign) return 'foreign';
    final s = service;
    if (s == null) return null;
    if (s.failsafe) return 'failsafe';
    if (running) return null;
    if (s.step == 'FAILED') return 'failed';
    if (s.step == 'ACTIVATED') return 'stopped';
    return null;
  }

  static const notRunning = OtaShieldReport(running: false);
  static const foreignCopy = OtaShieldReport(running: false, foreign: true);

  static OtaShieldReport fromMap(Map<Object?, Object?>? m) {
    final service = OtaShieldService.fromMap(m?['service']);
    if (m == null || m['running'] != true) return OtaShieldReport(running: false, service: service);
    return OtaShieldReport(
      running: true,
      blocked: _int(m['blocked']),
      inBytes: _int(m['inBytes']),
      outBytes: _int(m['outBytes']),
      offerCount: _int(m['offerCount']),
      offers: [
        for (final o in _list(m['offers']))
          if (o is Map) OtaShieldOffer.fromMap(o),
      ],
      service: service,
    );
  }
}

// What the daemon and the service send is OTA Shield's, not OpenDash's: a
// field of another type reads as missing.
int? _int(Object? v) => v is num && v.isFinite ? v.toInt() : null;
String? _str(Object? v) => v is String ? v : null;
List<Object?> _list(Object? v) => v is List ? v : const [];
