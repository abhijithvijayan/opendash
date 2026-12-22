import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../models/app_catalog.dart';
import '../models/scooter_model.dart';
import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../providers/stock_profile.dart';
import '../services/analytics_logger.dart';
import '../services/build_info.dart';
import '../services/platform_provider.dart';
import 'catalog_state.dart' show companionPageProvider, issuesPageProvider, shownAddress;
import 'riding_lockout.dart';
import 'scooter_capabilities.dart';
import 'usage_ping.dart';

/// A web address shown as a QR code for the rider's phone (`QrCardDialog`):
/// a link is not something anyone can follow from a scooter.
class QrCard {
  const QrCard({required this.id, required this.title, required this.caption, required this.url, required this.shown});

  /// For the log.
  final String id;
  final String title;
  final String caption;

  /// What the code holds.
  final String url;

  /// The address as printed under the caption.
  final String shown;
}

/// The QR card on screen, or null. Closed when riding starts and at a lock.
/// It opens from the error and start-up screens, which stand over the lock
/// screen themselves, so a locked scooter does not refuse it.
final qrCardProvider = NotifierProvider<QrCardNotifier, QrCard?>(QrCardNotifier.new);

const _companionCaption =
    'Scan with your phone to get the latest companion app. It installs and updates OpenDash, sends themes and your own photos, and sends updates when the scooter can\'t reach GitHub. Already have it? Update it from here.';

class QrCardNotifier extends Notifier<QrCard?> {
  @override
  QrCard? build() {
    onRidingLockout(ref, close);
    onLock(ref, close);
    return null;
  }

  void show(QrCard card, {required String from}) {
    uiTap('qr-card', {'card': card.id, 'from': from});
    state = card;
  }

  String _reportIssueUrlNow() {
    final device = ref.read(platformServiceProvider).deviceInfo();
    return reportAt(
      reportIssueUrlFor(
        ref.read(vehicleProvider),
        ref.read(scooterCapabilitiesProvider).software,
        android: device['release'] ?? '',
        screen: hardwareFacts(device)['screen'] ?? '',
      ),
      ref.read(issuesPageProvider),
    );
  }

  /// A new issue, with the scooter as it is now filled in.
  void reportIssue({required String from}) {
    final page = ref.read(issuesPageProvider);
    show(
      QrCard(
        id: 'report-issue',
        title: 'Report an issue',
        caption:
            'Scan with your phone to report it${page == null ? ' as a new issue on GitHub' : ''}. The OpenDash and MoveOS versions and the scooter model are filled in; nothing that identifies you or your scooter is.',
        url: _reportIssueUrlNow(),
        shown: page == null ? issuesUrl : shownAddress(page),
      ),
      from: from,
    );
  }

  /// The companion phone app's download page.
  void companionApp({required String from}) {
    final page = ref.read(companionPageProvider);
    show(
      QrCard(
        id: 'companion',
        title: 'OpenDash Companion',
        caption: _companionCaption,
        url: page,
        shown: shownAddress(page),
      ),
      from: from,
    );
  }

  /// How to get [app], an outside app, onto the scooter
  /// ([CatalogApp.howTo]): a guide the rider follows on the phone.
  void howTo(CatalogApp app, {required String from}) {
    final u = Uri.parse(app.howTo);
    show(
      QrCard(
        id: 'how-to-${app.id}',
        title: '${app.name}: how to install it',
        caption:
            'Scan with your phone for the riders\' step-by-step guide in the OpenDash community. ${app.name} is its maker\'s own app: OpenDash does not include it.',
        url: app.howTo,
        shown: '${u.host}${u.path}',
      ),
      from: from,
    );
  }

  void close() => state = null;
}

/// A new issue with what is needed to read it filled in: the OpenDash build,
/// the scooter's model and generation, MoveOS and the stock service build.
/// Nothing that identifies the rider or the vehicle (no VIN, name, phone,
/// place); the rider adds what they choose on the phone.
String reportIssueUrl({String model = '', String generation = '', String moveOs = '', String osLabel = 'MoveOS', String stockService = ''}) {
  final lines = [
    'OpenDash: ${BuildInfo.label}',
    if (model.isNotEmpty) 'Scooter: $model',
    if (generation.isNotEmpty) 'Generation: $generation',
    if (moveOs.isNotEmpty) '$osLabel: $moveOs',
    if (stockService.isNotEmpty) 'Stock service: $stockService',
  ];
  return 'https://$issuesUrl/new?body=${Uri.encodeComponent('${lines.join('\n')}\n\nWhat happened:\n')}';
}

/// "Gen 1" from a recorded build's name (`gen1-moveos4-hhmis-4.6.14`), or
/// empty for a build nobody has recorded.
/// [githubReport] ([reportIssueUrl]) taken to [page] when the catalogue
/// names one: the same details, as its `?body=`.
String reportAt(String githubReport, String? page) {
  if (page == null) return githubReport;
  final body = Uri.parse(githubReport).queryParameters['body'] ?? '';
  return '$page${page.contains('?') ? '&' : '?'}body=${Uri.encodeComponent(body)}';
}

String generationOf(String recordedName) {
  final m = RegExp(r'^gen(\d+)-').firstMatch(recordedName);
  return m == null ? '' : 'Gen ${m[1]}';
}

/// [reportIssueUrl] for the scooter OpenDash is on now; on the mock, the
/// OpenDash build alone. The generation is the head unit's ([android],
/// [screen]), as in the usage ping ([generationFor]).
String reportIssueUrlFor(VehicleData v, StockIdentity? software, {String android = '', String screen = ''}) {
  if (!v.hhmisBacked) return reportIssueUrl();
  return reportIssueUrl(
    model: v.vehicleType == null ? '' : ScooterModel.nameFor(v.vehicleType) ?? 'type ${v.vehicleType}',
    generation: switch (generationFor(software, android: android, screen: screen, vehicleType: v.vehicleType)) {
      '' => '',
      final g => 'Gen $g',
    },
    moveOs: v.moveOsVersion,
    // On a Gen 3 the version file says 7.1.x on a scooter sold as MoveOS 5,
    // as in Settings.
    osLabel: StockProfile.of(software).osVersionLabel,
    stockService: software == null ? '' : [software.version, if (software.name.isNotEmpty) '(${software.name})'].join(' '),
  );
}
