import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A theme draws; it does not read the scooter or command it. It gets that
/// from what it can import: Flutter, its own folder and the theme API,
/// which names no provider and no notifier.
final _import = RegExp(
  r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

List<String> importsOf(File f) => [
  for (final m in _import.allMatches(f.readAsStringSync())) m.group(1)!,
];

void main() {
  final themeDirectories = Directory('lib/themes')
      .listSync()
      .whereType<Directory>()
      .where((d) => !d.path.endsWith('/engine') && !d.path.endsWith('/pack'))
      .toList();
  final packRenderer = Directory('lib/themes/pack');

  test('selectable themes use the shared pack renderer', () {
    expect(packRenderer.existsSync(), isTrue);
    expect(themeDirectories, isEmpty);
  });

  for (final dir in [packRenderer, ...themeDirectories]) {
    final id = dir.uri.pathSegments.where((s) => s.isNotEmpty).last;
    test('$id imports only Flutter, its own folder and the theme API', () {
      final bad = <String>[];
      for (final f
          in dir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        for (final uri in importsOf(f)) {
          final ok =
              uri.startsWith('dart:') ||
              uri.startsWith('package:flutter/') ||
              uri.startsWith('package:material_ui/') ||
              uri == '../engine/theme_api.dart' ||
              uri == '../engine/pack_preview.dart' ||
              uri == '../../engine/theme_api.dart' ||
              (!uri.contains(':') && !uri.startsWith('../'));
          if (!ok) bad.add('${f.path}: $uri');
        }
      }
      expect(bad, isEmpty);
    });
  }

  test('the theme API names nothing but data and drawing', () {
    // A theme can name only what these directives expose: a `show` keeps
    // the rest of a file (vehicle_data reaches the HHMIS mapping) out of
    // reach.
    List<String> directives(String path) => [
      for (final m in RegExp(
        r'''^\s*(?:import|export)\s+['"][^'"]+['"][^;]*;''',
        multiLine: true,
      ).allMatches(File(path).readAsStringSync()))
        m.group(0)!.trim(),
    ];
    String canonical(String directive) =>
        directive.replaceAll(RegExp(r'\s+'), ' ');
    expect(
      directives('lib/themes/engine/theme_api.dart').map(canonical).toList(),
      [
        "import 'dart:typed_data';",
        "import 'package:flutter/foundation.dart' show setEquals;",
        "import 'package:flutter/widgets.dart';",
        "import '../../theme/dash_theme.dart';",
        "import '../../theme_pack/core_data.dart' show CoreRegion, CoreRing;",
        "export '../../models/vehicle_data.dart' show DriveMode;",
        "export '../../theme/dash_theme.dart' show DashTheme, DashPalette;",
        "export 'readouts.dart';",
        "export 'wallpaper_glass.dart' show FigureRoom, FittedGlass, WallpaperGlass;",
        "export '../../theme_pack/pack_check.dart' show painterMeasure, widestDigits;",
        "export '../../theme_pack/pack_format.dart' show Pack, PackPalette, PackElements, PackElement, PackReadout, PackLabel, PackGauge, PackShape, PackImageElement, PackControl, PackPages, PackArt, PackFace, PackClassic, packBindings, PackCore, PackSuffix, PackGlyph, PackBlock, PackGroup, PackTicks, PackFade, packRedline;",
        "export '../../theme_pack/pack_scenes.dart' show PackWhen;",
        "export '../../theme_pack/core_data.dart' show CoreRing;",
        "export 'shapes.dart';",
        "import 'readouts.dart';",
      ],
    );
    expect(directives('lib/themes/engine/readouts.dart'), [
      "import 'dart:ui' show Color;",
      "import '../../models/vehicle_data.dart' show DriveMode;",
      "import '../../theme/dash_theme.dart';",
    ]);
    expect(directives('lib/theme/dash_theme.dart'), [
      "import 'dart:ui';",
      "import '../models/vehicle_data.dart';",
    ]);
  });
}
