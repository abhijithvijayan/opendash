import 'dart:io';

import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/pack/pack_theme.dart';

/// The small layout fixtures, as installed packs. Official gallery themes
/// are already registered by `flutter_test_config.dart`.
const layoutFixtures = ['full.odtheme', 'cases.odtheme', 'strip.odtheme'];

final packFixtureThemes = [for (final f in layoutFixtures) fixtureTheme(f)];

/// The key of the speed a pack draws.
String packSpeedKey(PackTheme t) => packElementKey(
  (t.layout!.dash as PackElements).elements.whereType<PackReadout>().firstWhere(
    (e) => e.bind == 'hero.text',
  ),
);

Pack fixturePack(String file) =>
    parsePack(File('test/theme_pack/fixtures/$file').readAsBytesSync()).pack!;

/// [file] as the registry builds it once installed. Its pictures point at
/// files that are not there: a widget test draws no picture, and the
/// renderer (`test/tools/render_pack_test.dart`) decodes its own.
PackTheme fixtureTheme(
  String file, {
  Map<String, String>? pictures,
  Map<String, double> scrims = const {},
}) {
  final pack = fixturePack(file);
  return PackRegistry.fromPack(
    'pack:local/${pack.id}',
    pack,
    pictures ?? {for (final k in pack.assets.keys) k: '/no-such-file/$k.png'},
    scrims,
  )!;
}

/// Every element of [elements] a rider reads, by its widget key, for the
/// conformance lists: readouts, labels and gauges, on the face and its
/// pages; what a control holds answers to the control's own key.
List<String> packRegionKeys(List<PackElement> elements) => [
  for (final e in elements) ...[
    // A dial is a ring, which a rect cannot stand for: the pack check
    // holds what lies in its opening apart from it.
    // Nor is a path gauge's line: the check holds things apart from the line.
    if (e is PackReadout ||
        e is PackLabel ||
        (e is PackGauge && e.kind != 'arc' && e.kind != 'path'))
      packElementKey(e),
    if (e is PackPages)
      for (final page in e.pages) ...packRegionKeys(page),
  ],
];

/// Core's keys for the controls a pack places, with the floor each is held to.
const controlKeys = <String, List<String>>{
  'modeBadge': ['mode-badge'],
  'trip': ['trip-key', 'trip-reset'],
  'temps': ['temps-key'],
  'appsKey': ['apps-key'],
  'settingsKey': ['settings-key'],
  'trunkKey': ['dash-trunk'],
  'shortcutKey': ['shortcut-key'],
  'mediaTransport': ['np-prev', 'np-play', 'np-next'],
  'navClose': ['nav-close'],
  'volumeKey': ['volume-key'],
  'chargeLimitKey': ['charge-limit-key'],
};

Iterable<PackControl> packControls(List<PackElement> elements) sync* {
  for (final e in elements) {
    if (e is PackControl) yield e;
    if (e is PackPages) {
      for (final page in e.pages) {
        yield* packControls(page);
      }
    }
  }
}

/// The keys of the turn a pack draws itself (`nav: cluster`).
List<String> packNavKeys(PackTheme t) => [
  for (final e in (t.layout!.dash as PackElements).elements)
    if (e is PackReadout && e.bind.startsWith('nav.')) packElementKey(e),
];
