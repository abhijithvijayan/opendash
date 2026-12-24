import 'dart:convert';

import '../constants.dart';
import 'catalog_bundled.g.dart';
import 'catalog_format.dart';

/// Where a tile is on Apps, in words a rider without Android knowledge can
/// follow: what may stay open on the move, what waits for a stop, and what
/// is for people who know Android (behind the passcode).
///
/// [warned] and [other] hold no catalogue entry: the apps on the scooter
/// that the catalogue warns about, and those it does not list at all
/// (`lib/state/outside_apps.dart`). Their rail rows show only when there is
/// one.
enum AppSection {
  warned('Warnings', 'These apps can change how your scooter works, out of OpenDash\'s sight. Remove them unless you rely on them.'),
  ride('For the ride', 'These stay open while you ride, with your speed at the top of the screen.'),
  parked('When parked', 'These open when the scooter is stopped, and close when you ride off.'),
  advanced('Advanced', 'For people who know Android. Each one asks for your passcode.'),
  other('Other apps', 'Apps on this scooter that OpenDash does not list. Not checked by OpenDash. They open when stopped.');

  const AppSection(this.label, this.explainer);
  final String label;
  final String explainer;
}

enum AppStatus {
  notInstalled,

  /// Waiting its turn: downloads run one at a time.
  queued,
  downloading,

  /// Downloaded and checked; Android's installer has not been opened for
  /// it yet (the scooter was moving or locked, or the rider backed out).
  ready,
  installing,
  installed,
  updateAvailable;

  /// On the head unit and able to be opened.
  bool get present => this == installed || this == updateAvailable;
}

class CatalogApp {
  const CatalogApp({
    required this.id,
    required this.name,
    required this.package,
    required this.description,
    required this.releaseUrl,
    required this.license,
    this.signer = '',
    this.requiresPhone,
    this.comingSoon = false,
    this.systemApp = false,
    this.projection = false,
    bool usableWhileRiding = false,
    this.passcode = false,
    this.asset = '',
    this.appName = '',
    this.abiAssets = const {},
    this.shortName = '',
    this.hidden = false,
    this.revoked = false,
    this.minOpenDash = 0,
    this.beforeOpenDash = 0,
    this.icon = '',
    this.previews = false,
    this.releaseTitle = '',
    this.releasesToSearch = 15,
    this.recommended = false,
    this.channel = 'stable',
    this.skipVersions = const [],
    this.maxVersion = '',
    this.group = '',
    this.howTo = '',
    this.replacedBy = '',
  }) : usableWhileRiding = usableWhileRiding || projection;

  /// An entry of the catalogue file (`catalog/catalog.json`). A field left out
  /// takes the constructor's default, and one this build does not know is
  /// ignored. Throws on a field of the wrong type, a pattern that does
  /// not compile or a channel this build does not know, here rather than
  /// at its first use, so the entry is dropped on its own.
  factory CatalogApp.fromJson(Map<String, Object?> j) {
    if (!channelOk(j)) throw FormatException('unknown channel', j['channel']);
    final app = CatalogApp._fromJson(j);
    // Listed by its developer's key alone: without one, any APK under the
    // name would be taken for it.
    if (app.outside && !app.pinned) throw FormatException('an outside app needs its signer', j['id']);
    for (final pattern in [app.asset, ...app.abiAssets.values, app.releaseTitle]) {
      RegExp(pattern);
    }
    return app;
  }

  factory CatalogApp._fromJson(Map<String, Object?> j) => CatalogApp(
        id: j['id']! as String,
        name: j['name']! as String,
        package: j['package']! as String,
        description: j['description']! as String,
        // Left out for an outside app ([outside]). A build before those
        // drops such an entry on its own, as it reads both as required.
        releaseUrl: j['releaseUrl'] as String? ?? '',
        license: j['license'] as String? ?? '',
        signer: j['signer'] as String? ?? '',
        requiresPhone: j['requiresPhone'] as String?,
        comingSoon: j['comingSoon'] as bool? ?? false,
        systemApp: j['systemApp'] as bool? ?? false,
        projection: j['projection'] as bool? ?? false,
        usableWhileRiding: j['usableWhileRiding'] as bool? ?? false,
        passcode: j['passcode'] as bool? ?? false,
        asset: j['asset'] as String? ?? '',
        appName: j['appName'] as String? ?? '',
        abiAssets: Map<String, String>.unmodifiable(Map<String, String>.from(j['abiAssets'] as Map? ?? const {})),
        shortName: j['shortName'] as String? ?? '',
        hidden: j['hidden'] as bool? ?? false,
        revoked: j['revoked'] as bool? ?? false,
        minOpenDash: j['minOpenDash'] as int? ?? 0,
        beforeOpenDash: j['beforeOpenDash'] as int? ?? 0,
        icon: j['icon'] as String? ?? '',
        previews: j['previews'] as bool? ?? false,
        releaseTitle: j['releaseTitle'] as String? ?? '',
        releasesToSearch: j['releasesToSearch'] as int? ?? 15,
        recommended: j['recommended'] as bool? ?? false,
        channel: j['channel'] as String? ?? 'stable',
        skipVersions: List<String>.unmodifiable(j['skipVersions'] as List? ?? const <String>[]),
        maxVersion: j['maxVersion'] as String? ?? '',
        group: j['group'] as String? ?? '',
        howTo: switch (j['howTo'] as String?) {
          final String url when Uri.tryParse(url)?.scheme == 'https' && Uri.parse(url).host.isNotEmpty => url,
          _ => '',
        },
        replacedBy: j['replacedBy'] as String? ?? '',
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'shortName': shortName,
        'appName': appName,
        'package': package,
        'description': description,
        'releaseUrl': releaseUrl,
        'signer': signer,
        'license': license,
        'asset': asset,
        'abiAssets': abiAssets,
        'releaseTitle': releaseTitle,
        'releasesToSearch': releasesToSearch,
        'previews': previews,
        'recommended': recommended,
        'requiresPhone': requiresPhone,
        'usableWhileRiding': usableWhileRiding,
        'passcode': passcode,
        'projection': projection,
        'comingSoon': comingSoon,
        'systemApp': systemApp,
        'hidden': hidden,
        'revoked': revoked,
        'minOpenDash': minOpenDash,
        if (beforeOpenDash > 0) 'beforeOpenDash': beforeOpenDash,
        'icon': icon,
        'channel': channel,
        'skipVersions': skipVersions,
        'maxVersion': maxVersion,
        'group': group,
        if (howTo.isNotEmpty) 'howTo': howTo,
        if (replacedBy.isNotEmpty) 'replacedBy': replacedBy,
      };

  /// The one to pick where two tiles do the same thing (Brave over
  /// DuckDuckGo, whose engine a head unit may not have).
  final bool recommended;

  /// Which part of Apps the tile is in, from what the app may do: for the
  /// ride if it may stay open on the move, advanced if it needs the
  /// passcode, otherwise for a stop. The stock dashboard has a link of its
  /// own and is in none.
  AppSection? get section => id == stockDashboardId
      ? null
      : usableWhileRiding
          ? AppSection.ride
          : passcode
              ? AppSection.advanced
              : AppSection.parked;

  /// The project publishes nothing but pre-releases (DiPlay's "public
  /// preview"), so one is what it offers. Everywhere else a pre-release is
  /// never installed: not one GitHub flags, and not one whose tag says so
  /// (`v.4.10-beta2`, which Headunit Revived does not flag).
  final bool previews;

  /// A pattern the release title must match, for a project whose channels
  /// share one release list and one signing key and differ only in name:
  /// Brave's `Release v1.100.59`, among its `Nightly` and `Beta` builds
  /// (a different package each, so the wrong one is refused only after the
  /// download).
  final String releaseTitle;

  /// How many recent releases are looked through: Brave publishes about
  /// five nightly and beta builds a day and a release every few days.
  final int releasesToSearch;

  /// The newest of [releases] (newest first) that this app is installed
  /// from: on its channel, carrying its APK, and not held ([holds]).
  Release? offered(List<Release> releases) {
    for (final r in releases) {
      if (r.asset == null) continue;
      if (releaseTitle.isNotEmpty && !RegExp(releaseTitle).hasMatch(r.title)) continue;
      if (!previews && (r.prerelease || versionParts(r.version).pre.isNotEmpty)) continue;
      if (holds(r.version)) continue;
      return r;
    }
    return null;
  }

  /// Versions found bad in testing: never offered, and a rider on one is
  /// offered the way back from it.
  final List<String> skipVersions;

  /// Nothing newer than this is offered; empty for no limit.
  final String maxVersion;

  /// The Apps sheet group this app goes in ("ride", "music", "tools"), when
  /// Android's own category would put it elsewhere: a music player that does
  /// not call itself one, or one that may stay up while riding. Empty: by
  /// [usableWhileRiding] and Android's category.
  final String group;

  /// For an [outside] app: a page for the rider's phone on how to get it
  /// onto the scooter (a community guide). While it is not on the head unit
  /// its tile is on Apps and shows this as a QR code ([offersHowTo]). Read
  /// only as an https address; anything else reads as none.
  final String howTo;

  /// The id of the entry that took this one's place (OpenAuto for Headunit
  /// Revived, 2026-12-24); empty for none. Such an entry is also hidden, so
  /// a build before this field offers it to nobody and keeps it for a rider
  /// who has it; this one marks its tile Replaced and asks before opening
  /// it ([replacementOf]).
  final String replacedBy;

  /// Whether Apps shows the how-to tile, for a rider who does not have it:
  /// an [outside] app with a [howTo], as [visibleOn] allows.
  bool offersHowTo({required int build, required bool beta}) =>
      outside && howTo.isNotEmpty && !comingSoon && visibleOn(toJson(), beta: beta, build: build);

  /// Whether [version] is one riders are held off ([versionHeld]).
  bool holds(String version) => versionHeld({'skipVersions': skipVersions, 'maxVersion': maxVersion}, version);

  /// Not offered: left off Apps unless it is already on the head unit or on its way, so a rider who
  /// has it keeps it.
  final bool hidden;

  /// Withdrawn: no longer trusted, offered to nobody, and not updated.
  final bool revoked;

  /// The lowest OpenDash build code that may show it; 0 for any.
  final int minOpenDash;

  /// Offered only to builds below this one (an app a newer OpenDash
  /// replaces); 0 for no limit. Until 2026-12-21 the field was read from
  /// the catalogue's own text and lost here, so Store went on offering
  /// Brave beside Firefox Focus on every build.
  final int beforeOpenDash;

  /// `stable`, or `beta` for riders on the beta channel only.
  final String channel;

  /// Which glyph of `app_icons.dart` its tile draws, where that is not the
  /// one named by [id]. Empty: the glyph for [id], or the first letter of
  /// [name] if there is none.
  final String icon;

  /// Whether its tile is on Apps. One that is on the head unit (or on its
  /// way) always is, so a rider who has it can still find it; otherwise
  /// [visibleOn] decides: not when it is [hidden], [revoked], beta for a
  /// rider not on [beta], or needs a newer OpenDash than [build].
  /// An [outside] app has nothing to offer, so it is on Apps only while it
  /// is on the head unit.
  bool shownWith(AppStatus? status, {required int build, required bool beta}) =>
      (status != null && status != AppStatus.notInstalled) || (!outside && visibleOn(toJson(), beta: beta, build: build));

  /// For a button no wider than the boot button, where the full name was
  /// shrunk to fit: "Android Settings" came out about 11 px high on the
  /// dashboard's way back, too small to read.
  final String shortName;

  /// The name for a narrow button: at most [chipNameMax] characters.
  String get chipName => shortName.isEmpty ? name : shortName;
  static const chipNameMax = 8;

  static const stockDashboardId = 'stock-dashboard';
  static const androidSettingsId = 'android-settings';

  final String id;
  final String name;
  final String package;
  final String description;
  final String releaseUrl;

  /// Lower-case SHA-256 of the certificate the app's releases are signed
  /// with. This is what an install is held to: the newest release of
  /// [releaseUrl] is downloaded, and installed only if it is [package] and
  /// signed with this certificate. No version and no file is named here, so
  /// a new release needs no new OpenDash; what is trusted is the developer's
  /// key. An entry without one is not installable at all. To read a
  /// certificate, run `apksigner verify --print-certs` on a release APK.
  final String signer;
  final String license;
  final String? requiresPhone;
  final bool comingSoon;

  /// Part of the system image: always installed, nothing to download.
  final bool systemApp;

  /// Phone projection (Android Auto, CarPlay): the phone's own screen, with
  /// its music and its wireless link. Always [usableWhileRiding]; ask this
  /// only for what is true of a phone and not of navigation on the head
  /// unit (the music access, a Bluetooth link let go for Wi-Fi).
  final bool projection;

  /// An app for the ride (navigation: phone projection, Maps): it may be
  /// opened and stays in front on the move, with the island over it as the
  /// speedometer and as the surface for prompts. Everything else waits for
  /// a stop. A lock, a red alert the island cannot show and the emergency
  /// screens still take the display from it.
  final bool usableWhileRiding;

  /// Opens only after the passcode (Android Settings can change the home
  /// app, disable apps, or reset the head unit).
  final bool passcode;

  /// The release asset to download, as a pattern its whole file name must
  /// match, for projects that publish several APKs in one release (a
  /// pattern, because the name carries the version). Empty: the first one
  /// that is not a debug build.
  final String asset;

  /// A smaller build for one processor type, by ABI name, for projects that
  /// publish one. [asset] is the build that runs anywhere and is what a head
  /// unit not listed here gets: OpenDash is installed on scooters of more
  /// than one generation.
  final Map<String, String> abiAssets;

  /// The asset pattern for a head unit that supports [abis], most preferred
  /// first.
  String assetFor(List<String> abis) {
    for (final abi in abis) {
      final pattern = abiAssets[abi];
      if (pattern != null) return pattern;
    }
    return asset;
  }

  /// What the app itself is called, shown under [name] when the tile is
  /// named for what it does ("Browser", by DuckDuckGo).
  final String appName;

  /// Where its releases are published, as the rider is told before an
  /// install.
  String get source => releaseUrl.startsWith('https://codeberg.org/')
      ? 'Codeberg'
      : releaseUrl.startsWith('https://archive.mozilla.org/')
          ? 'Mozilla'
          : 'GitHub';

  /// Fetched and installed by OpenDash, as opposed to part of the image or
  /// [outside].
  bool get downloadable => !systemApp && !comingSoon && !outside;

  /// Listed, never installed, by OpenDash: an entry without a [releaseUrl],
  /// for an app riders get elsewhere (their own build of a navigation app).
  /// It counts as installed only when [signer] signed the copy on the head
  /// unit, and then takes its riding rules ([usableWhileRiding]) from here;
  /// any other copy is one of the other apps on the scooter.
  bool get outside => !systemApp && releaseUrl.isEmpty;

  /// Has a signing certificate to hold a download to.
  bool get pinned => signer.length == 64;
}

/// The entry of [catalog] that replaces [old] ([CatalogApp.replacedBy]):
/// one OpenDash installs and has not withdrawn. Null for none, so a
/// replacement the catalogue drops or revokes leaves the old tile as it was.
CatalogApp? replacementOf(CatalogApp old, Iterable<CatalogApp> catalog) {
  if (old.replacedBy.isEmpty || old.replacedBy == old.id) return null;
  return catalog.where((a) => a.id == old.replacedBy && a.downloadable && !a.revoked).firstOrNull;
}

class Release {
  const Release({required this.version, required this.title, required this.prerelease, this.asset, this.size});

  /// The tag without its `v` / `v.`.
  final String version;
  final String title;
  final bool prerelease;

  /// The APK this app would be downloaded as; null when the release has none.
  final String? asset;

  /// That APK's size in bytes, where GitHub says.
  final int? size;
}

/// The apps OpenDash offers, in display order, with the two system apps
/// last. Which ones, from where and signed by whom is `catalog/catalog.json`.
List<CatalogApp> get appCatalog => CatalogStore.apps;

/// Where [appCatalog] comes from: the copy the build carries until
/// `catalogProvider` sets the one it fetched or kept. [apps] is the same
/// list between sets, so an entry can be found in it by identity.
abstract final class CatalogStore {
  /// The catalogue the build carries: [kBundledCatalogJson], or the frozen
  /// copy tests set ([debugUseBundled]).
  static String get bundledJson => _bundledJson;
  static String _bundledJson = kBundledCatalogJson;

  static List<CatalogApp> _apps = _bundledApps();

  static List<CatalogApp> get apps => _apps;

  /// Tests run against a copy of their own, so that editing
  /// `catalog/catalog.json` turns no test red (test/flutter_test_config.dart).
  static void debugUseBundled(String json) {
    _bundledJson = json;
    _apps = _bundledApps();
  }

  static List<CatalogApp> _bundledApps() =>
      _withSystemApps([...parseCatalog(_bundledJson)!.apps.map(CatalogApp.fromJson)]);

  /// An entry that has not changed stays the same object, so an app opened
  /// before the catalogue was fetched again still has its way back.
  static void set(List<CatalogApp> downloadable) {
    final kept = {for (final a in _apps) _same(a): a};
    _apps = _withSystemApps([for (final a in downloadable) kept[_same(a)] ?? a]);
  }

  static String _same(CatalogApp a) => jsonEncode(a.toJson());

  static List<CatalogApp> _withSystemApps(List<CatalogApp> downloadable) =>
      List.unmodifiable([...downloadable, androidSettingsApp, stockDashboardApp]);
}

// Part of the system image, so never in the catalogue file: nothing can
// download them, and nothing should be able to take them away.
const androidSettingsApp = CatalogApp(
  id: CatalogApp.androidSettingsId,
  name: 'Android Settings',
  shortName: 'Settings',
  package: 'com.android.settings',
  description: 'Wi-Fi, apps, permissions and other system settings',
  releaseUrl: '',
  license: '',
  systemApp: true,
  passcode: true,
);

const stockDashboardApp = CatalogApp(
  id: CatalogApp.stockDashboardId,
  name: 'Stock Dashboard',
  shortName: 'Stock',
  package: stockDashboardPackage,
  description: 'Return to the original stock dashboard',
  releaseUrl: '',
  license: '',
  systemApp: true,
);
