import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/screens/dashboard/dashboard_screen.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/widgets/controls/control_panel.dart';
import 'package:opendash/widgets/controls/edge_handle.dart';
import 'package:opendash/widgets/overlays/nav_bar.dart';
import 'package:opendash/widgets/status_bar/status_bar.dart';

/// The two panels in the install reports: Gen 1 at 1280×768 and density 236,
/// Gen 2 and 3 at 800×480 and density 165. Both are 7 inch and 5:3.
const profiles = [
  DisplayProfile('1280x768', Size(1280, 768), 236),
  DisplayProfile('800x480', Size(800, 480), 165),
];

class DisplayProfile {
  const DisplayProfile(this.name, this.pixels, this.dpi);
  final String name;
  final Size pixels;
  final int dpi;
}

/// The real typeface: the test font draws every glyph as a square, and no
/// layout measured with it says anything about the scooter.
Future<void> loadDashFonts() async {
  for (final (family, files) in const [
    ('Archivo', ['Archivo-Variable.ttf']),
    ('Inter', ['Inter-SemiBold.ttf']),
    ('Barlow Condensed', ['BarlowCondensed-Regular.ttf', 'BarlowCondensed-SemiBold.ttf']),
    ('Chakra Petch', ['ChakraPetch-Bold.ttf']),
  ]) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(Future.value(ByteData.view(Uint8List.fromList(File('assets/fonts/$f').readAsBytesSync()).buffer)));
    }
    await loader.load();
  }
}

class Dash {
  Dash(this.tester, this.profile, this.container);
  final WidgetTester tester;
  final DisplayProfile profile;
  final ProviderContainer container;

  VehicleNotifier get vehicle => container.read(vehicleProvider.notifier);

  static Future<Dash> boot(WidgetTester tester, DisplayProfile profile, {DashSkin? theme, List overrides = const []}) async {
    tester.view.physicalSize = profile.pixels;
    tester.view.devicePixelRatio = profile.dpi / 160;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [if (theme != null) chosenSkinProvider.overrideWithValue(theme), ...overrides],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    final container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 3));
    final dash = Dash(tester, profile, container);
    dash.vehicle.setLocked(false);
    await tester.pump(const Duration(seconds: 6));
    await dash.settle();
    return dash;
  }

  Future<void> settle() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// Design pixels per logical pixel: the canvas is 1280 wide whatever the
  /// panel is.
  double get _scale => 1280 / (profile.pixels.width / (profile.dpi / 160));

  /// Where a keyed widget is, in design pixels; null when it is not shown.
  Rect? rect(String id) {
    final found = find.byKey(ValueKey(id)).evaluate();
    if (found.isEmpty) return null;
    final box = found.first.renderObject;
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty || _hidden(box)) return null;
    final a = box.localToGlobal(Offset.zero) * _scale;
    final b = box.localToGlobal(box.size.bottomRight(Offset.zero)) * _scale;
    return Rect.fromPoints(a, b);
  }

  static bool _hidden(RenderObject box) {
    for (RenderObject? o = box; o != null; o = o.parent) {
      if (o is RenderOpacity && o.opacity == 0) return true;
      if (o is RenderAnimatedOpacity && o.opacity.value == 0) return true;
      if (o is RenderOffstage && o.offstage) return true;
    }
    return false;
  }

  /// The text and the painted boxes under [of], in design pixels: what a
  /// page draws, rather than the slots its layout gave it.
  List<Rect> drawnUnder(Finder of, {Finder? except}) {
    final skip = except == null ? const <RenderObject>{} : {for (final e in except.evaluate()) e.renderObject!};
    bool skipped(RenderObject o) {
      for (RenderObject? p = o; p != null; p = p.parent) {
        if (skip.contains(p)) return true;
      }
      return false;
    }

    return [
      for (final e in find.descendant(of: of, matching: find.byWidgetPredicate((w) => w is RichText || w is CustomPaint)).evaluate())
        if (e.renderObject case final RenderBox box when box.hasSize && !box.size.isEmpty && !_hidden(box) && !skipped(box))
          Rect.fromPoints(box.localToGlobal(Offset.zero) * _scale, box.localToGlobal(box.size.bottomRight(Offset.zero)) * _scale),
    ];
  }

  /// The theme's own text that one of core's standing layers lies over: the
  /// status strip, the tell-tales, the quick controls at rest, the turn
  /// signals, the nav bar and the edge handles. Found from what is drawn, so a theme's author
  /// lists nothing for it. Meant for a dash with no panel pulled out.
  List<String> themeTextUnderCore() {
    final text = [
      for (final e in find.descendant(of: find.byKey(const ValueKey('theme-cluster')), matching: find.byType(RichText)).evaluate())
        if (e.renderObject case final RenderParagraph p when p.hasSize && !p.size.isEmpty && !_hidden(p) && p.text.toPlainText().trim().isNotEmpty)
          (p.text.toPlainText(), Rect.fromPoints(p.localToGlobal(Offset.zero) * _scale, p.localToGlobal(p.size.bottomRight(Offset.zero)) * _scale)),
    ];
    return [
      for (final layer in [StatusBar, HostTelltales, ControlPanel, TurnCorners, NavBar, EdgeHandle])
        for (final c in drawnUnder(find.byType(layer)))
          for (final (s, r) in text)
            // A line box carries room above and below its glyphs: a pixel and
            // a half of it touching is not text covered.
            if (r.deflate(1.5).overlaps(c.deflate(1.5))) '"$s" ${_fmt(r)} under $layer ${_fmt(c)}',
    ];
  }

  /// Marks that take no touch (core's edge handles, `EdgeHandle`): held
  /// apart from what the others draw, not from their touch boxes. The pull
  /// handle lies in the strip, whose clock takes its long press across the
  /// strip's whole height.
  static const marks = {'apps-handle', 'pull-handle'};

  /// Every pair of [ids] on screen that share glass.
  List<String> overlaps(Iterable<String> ids) {
    final shown = {
      for (final id in ids)
        if (rect(id) case final r?) id: r.deflate(0.5),
    };
    final keys = shown.keys.toList();
    bool apart(String a, String b) {
      if (marks.contains(a) == marks.contains(b)) return !shown[a]!.overlaps(shown[b]!);
      final (mark, other) = marks.contains(a) ? (a, b) : (b, a);
      // A line box carries room above and below its glyphs, as in
      // [themeTextUnderCore].
      return !drawnUnder(find.byKey(ValueKey(other))).any((c) => c.deflate(1.5).overlaps(shown[mark]!));
    }

    return [
      for (var i = 0; i < keys.length; i++)
        for (var j = i + 1; j < keys.length; j++)
          if (!apart(keys[i], keys[j]))
            '${keys[i]} ${_fmt(shown[keys[i]]!)} over ${keys[j]} ${_fmt(shown[keys[j]]!)}',
    ];
  }

  /// Keyed widgets that reach past the canvas.
  List<String> offCanvas(Iterable<String> ids) => [
        for (final id in ids)
          if (rect(id) case final r?)
            if (r.left < -0.5 || r.top < -0.5 || r.right > 1280.5 || r.bottom > 768.5) '$id ${_fmt(r)}',
      ];

  /// Shown text drawn smaller than [floor] design pixels.
  List<String> textUnder(double floor) {
    final small = <String>{};
    for (final p in tester.allRenderObjects.whereType<RenderParagraph>()) {
      if (!p.hasSize || p.size.isEmpty || _hidden(p)) continue;
      p.text.visitChildren((span) {
        final size = span.style?.fontSize ?? p.text.style?.fontSize;
        // An icon is a glyph too, and is not read.
        if ((span.style?.fontFamily ?? '').contains('Icons')) return true;
        if (span is TextSpan && (span.text ?? '').trim().isNotEmpty && size != null && size < floor) {
          small.add('"${span.text}" at $size');
        }
        return true;
      });
    }
    return small.toList();
  }

  static String _fmt(Rect r) => '(${r.left.round()},${r.top.round()} ${r.width.round()}x${r.height.round()})';
}

/// How strongly a core key under [key] is drawn: its fade, or, for a key a
/// theme stands on a solid ground, the level its colours blend to.
double keyStrength(WidgetTester tester, Finder key) {
  final fades = find.descendant(of: key, matching: find.byType(AnimatedOpacity));
  if (fades.evaluate().isNotEmpty) return tester.widget<AnimatedOpacity>(fades.first).opacity;
  final blends = find.descendant(of: key, matching: find.byWidgetPredicate((w) => w is TweenAnimationBuilder<double>));
  return tester.widget<TweenAnimationBuilder<double>>(blends.first).tween.end!;
}
