import 'dart:math' as math;

import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';

import '../engine/theme_api.dart';
import 'pack_theme.dart';

/// The widget key of an element a pack placed: `pack-` and where it is in
/// the file (`pack-dash.elements[3]`). Conformance lists these.
String packElementKey(PackElement e) {
  final cut = e.path.indexOf(' (');
  var at = cut < 0 ? e.path : e.path.substring(0, cut);
  // A nested element's path names each holder: keep only the indices.
  at = at.replaceAll(RegExp(r' \([^)]*\)'), '');
  return 'pack-$at';
}

/// The colours an element is drawn in now: the live palette, the accent the
/// dash wears, and the mode's own colour.
class _Look {
  _Look(this.theme, this.p, this.accent, this.mode, [this.charge]);
  final PackTheme theme;
  final DashPalette p;
  final Color accent;
  final ModeView? mode;

  /// The charge's colour on the charging face: ECO's once full.
  final Color? charge;

  Color of(String name) => switch (name) {
    'accent' => accent,
    'charge' => charge ?? p.charging,
    packRedline => p.critical,
    'mode' => mode?.colorIn(p) ?? accent,
    'brand' => p.brand ?? accent,
    'diy' => p.diy,
    _ =>
      PaletteRole.values.asNameMap()[name]?.of(p, live: accent) ??
          theme.extraIn(p, name) ??
          p.bone,
  };

  /// [own], unless core's state for the reading says otherwise.
  Color reading(Reading r, Color own, {required bool stateColoured}) {
    if (!stateColoured) return own;
    return switch (r.level) {
      Level.critical => p.critical,
      Level.warning => p.warning,
      Level.normal =>
        r.dim
            ? p.ash
            : r.role != null
            ? of(r.role!)
            : own,
    };
  }
}

/// What an element is drawn inside: the face, and what a wrapping control
/// handed down.
class _Scope {
  const _Scope({
    required this.face,
    this.trip,
    this.temps,
    this.badge,
    this.offset = Offset.zero,
  });
  final PackFace face;
  final TripView? trip;
  final TempsView? temps;
  final ModeView? badge;

  /// Where the holder lies on the face: rects inside a control or pages are
  /// relative to it.
  final Offset offset;

  _Scope inside(
    Offset at, {
    TripView? trip,
    TempsView? temps,
    ModeView? badge,
  }) => _Scope(
    face: face,
    trip: trip ?? this.trip,
    temps: temps ?? this.temps,
    badge: badge ?? this.badge,
    offset: offset + at,
  );
}

/// Draws one face of a layout pack from its element list, in order, each in
/// its rect. Everything shown is read through the kit, so each readout keeps
/// its own rebuild and core's rules; the pack only places and colours.
class PackFaceView extends StatelessWidget {
  const PackFaceView({
    super.key,
    required this.theme,
    required this.elements,
    required this.face,
    this.kit,
    this.lock,
    this.slot = false,
  });
  final PackTheme theme;
  final List<PackElement> elements;
  final PackFace face;
  final ClusterKit? kit;
  final LockKit? lock;

  /// A slot of the status strip: below the banner's reach, never faded.
  final bool slot;

  @override
  Widget build(BuildContext context) {
    final i = _Interpreter(theme, kit, lock, face, elements, slot: slot);
    // A bundled pack's face is found as its theme's was: `apex-charging`.
    return Stack(
      key: theme.galleryTheme && !slot
          ? ValueKey('${theme.id}-${face.name}')
          : null,
      clipBehavior: Clip.none,
      children: [for (final e in elements) i.placed(e, _Scope(face: face))],
    );
  }
}

class _Interpreter {
  _Interpreter(
    this.theme,
    this.kit,
    this.lock,
    this.face,
    this.elements, {
    this.slot = false,
  });
  final bool slot;
  final PackTheme theme;
  final ClusterKit? kit;
  final LockKit? lock;
  final PackFace face;
  final List<PackElement> elements;

  static const _alertFade = Duration(milliseconds: 150);
  static const _gaugeEase = Duration(milliseconds: 180);

  bool get _dash => face == PackFace.dash;

  /// The colours now, rebuilt with the palette and the accent.
  Widget look(
    Widget Function(_Look) build, {
    bool mode = false,
    ModeView? badge,
    bool charge = false,
  }) {
    final k = kit;
    if (k == null) {
      final p = lock!.palette;
      return build(_Look(theme, p, p.parked, null));
    }
    if (charge && face == PackFace.charging) {
      return k.look(
        (context, p, accent) => k.charging(
          (context, c) => build(
            _Look(theme, p, accent, badge, c.complete ? p.eco : p.charging),
          ),
        ),
      );
    }
    if (mode && badge == null) {
      return k.look(
        (context, p, accent) =>
            k.mode((context, m) => build(_Look(theme, p, accent, m))),
      );
    }
    return k.look(
      (context, p, accent) => build(_Look(theme, p, accent, badge)),
    );
  }

  static bool _usesMode(List<String?> colours) => colours.contains('mode');
  static bool _usesCharge(List<String?> colours) => colours.contains('charge');

  /// What a pack must always show is never faded under core's banner: a
  /// bundled pack's speed may start in its reach, as its theme's did.
  static bool _mustHave(PackElement e) => switch (e) {
    PackReadout(:final bind) => const {
      'hero.text',
      'hero.unit',
      'hero.caption',
      'mode.label',
      'battery.soc',
      'battery.value',
    }.contains(bind),
    PackControl(:final name) => name == 'modeBadge',
    _ => false,
  };

  /// [e] in its rect, shown when its `when` holds, faded under an alert,
  /// with its entrance and the scrim the check found under it.
  Widget placed(PackElement e, _Scope s) {
    final rect = e.rect;
    if (e is PackClassic) return classic(e);
    if (e is PackArt) return Positioned.fill(child: art(e));
    Widget child = SizedBox.fromSize(
      key: _key(e),
      size: rect.size,
      child: draw(e, s),
    );
    child = _entrance(e, child);
    child = _glassed(e, s, child);
    child = _when(e, child);
    final absolute = rect.shift(s.offset);
    // The charging face too: core's banner comes down over it as over the dash.
    // What lies in the banner's reach gives way to it. A bundled pack let
    // off that reach keeps what its theme kept: only what lies wholly there
    // fades.
    final reach = PackCore.alertReach(
      stripAtBottom: theme.host.statusStrip == StripEdge.bottom,
    );
    final under = theme.keepsUnderBanner
        ? reach.inflate(0.5).contains(absolute.topLeft) &&
              reach.inflate(0.5).contains(absolute.bottomRight)
        : absolute.deflate(0.5).overlaps(reach);
    if (face != PackFace.lock &&
        !slot &&
        s.offset == Offset.zero &&
        !_mustHave(e) &&
        under) {
      final inner = child;
      child = kit!.alertShift(
        (context, shift) => AnimatedOpacity(
          opacity: shift > 0 ? 0 : 1,
          duration: _alertFade,
          child: inner,
        ),
      );
    }
    return Positioned.fromRect(rect: rect, child: child);
  }

  /// The least glass any reading of this face needs over its picture; 0
  /// when none needs any.
  late final double _lightestGlass = () {
    var least = 0.0;
    void walk(List<PackElement> list) {
      for (final x in list) {
        if (x is PackReadout || x is PackLabel) {
          final v = theme.scrims[x.path] ?? 0;
          if (v > 0 && (least == 0 || v < least)) least = v;
        }
        switch (x) {
          case PackGroup(:final children):
            walk(children);
          case PackControl():
            walk(x.child);
            walk(x.childOpen);
            walk(x.figure);
            walk(x.reset);
          case PackPages(:final pages):
            pages.forEach(walk);
          default:
        }
      }
    }

    walk(elements);
    return least;
  }();

  /// [child] over the glass the check found [e] needs over a picture.
  Widget _glassed(PackElement e, _Scope s, Widget child) {
    var scrim = theme.scrims[e.path] ?? 0;
    // A reading that holds over the picture by its halo, among readings on
    // glass, read as one the glass was forgotten under: on the dash every
    // reading gets a plate once one needs it, at the lightest any needs.
    if (scrim <= 0 && _dash && !slot && (e is PackReadout || e is PackLabel)) {
      scrim = _lightestGlass;
    }
    if (scrim <= 0 || !_scrimShows(e, s)) return child;
    // Around what the element draws, not its whole slot: a short reading
    // in a slot sized for the longest kept a long plate.
    return look(
      (l) => FittedGlass(
        plateKey: ValueKey('wallpaper-glass-${packElementKey(e)}'),
        tint: l.p.ink,
        strength: scrim,
        child: child,
      ),
    );
  }

  /// A bundled pack's element is found by its own name, as its theme's
  /// widgets were; any other by where it is in the file.
  /// Its text carries the name itself ([_named]), so the key measures what
  /// is drawn, not the room it was given.
  Key? _key(PackElement e) => theme.galleryTheme && e.tag != null
      // A list's name is what its rows' keys start with, not a key of its own.
      ? (e is PackReadout || e is PackLabel || e is PackBlock || e is PackPages
            ? null
            : ValueKey(e.tag!))
      : _keyed(e)
      ? ValueKey(packElementKey(e))
      : null;

  Key? _named(PackElement e) =>
      theme.galleryTheme && e.tag != null ? ValueKey(e.tag!) : null;

  static bool _keyed(PackElement e) =>
      e is PackGroup ||
      e is PackReadout ||
      e is PackLabel ||
      e is PackGauge ||
      e is PackGlyph ||
      e is PackBlock;

  /// A scrim found over a picture is drawn where a picture is: over a
  /// picture ground, or over a picture element listed before it.
  bool _scrimShows(PackElement e, _Scope s) {
    if (face == PackFace.lock || kit?.ground is ImageBackground) return true;
    final at = e.rect.shift(s.offset);
    for (final below in elements) {
      if (identical(below, e)) break;
      if (below is PackImageElement && below.rect.overlaps(at)) return true;
    }
    return false;
  }

  Widget _entrance(PackElement e, Widget child) {
    final k = kit;
    if (k == null || e.entrance == 'none' || !_dash) return child;
    if (e.entrance == 'sweep' && e is PackGauge) return child;
    return k.entrance(
      (context, t) =>
          t >= 1 ? child : Opacity(opacity: t.clamp(0.0, 1.0), child: child),
    );
  }

  Widget _when(PackElement e, Widget child) {
    for (final w in e.whens.reversed) {
      child = _one(w, child);
    }
    return child;
  }

  Widget _one(PackWhen w, Widget child) {
    const none = SizedBox.shrink();
    if (face == PackFace.lock) {
      return w.kind == 'lockCharging'
          ? lock!.view((context, v) => v.charge != null ? child : none)
          : none;
    }
    final k = kit!;
    if (face == PackFace.charging) {
      Widget charge(bool Function(ChargingView) on) =>
          k.charging((context, c) => on(c) ? child : none);
      return switch (w.kind) {
        'charging' => child,
        'chargeBelow80' => charge((c) => c.to80At != null),
        'chargeTimed' => charge((c) => c.to80At == null && c.fullAt != null),
        'chargeFull' => charge(
          (c) => c.to80At == null && c.fullAt == null && c.complete,
        ),
        'chargeIdle' => charge(
          (c) => c.to80At == null && c.fullAt == null && !c.complete,
        ),
        'shortcutSet' => k.shortcutKey(
          (context, key) => key != null ? child : none,
        ),
        'shortcutNone' => k.shortcutKey(
          (context, key) => key == null ? child : none,
        ),
        _ => none,
      };
    }
    return switch (w.kind) {
      'parked' => k.moving((context, moving) => moving ? none : child),
      'riding' => k.moving((context, moving) => moving ? child : none),
      'navActive' => k.nav((context, n) => n.active ? child : none),
      'navIdle' => k.nav((context, n) => n.active ? none : child),
      'mediaHasTrack' => k.media((context, m) => m.hasTrack ? child : none),
      'mediaNone' => k.media((context, m) => m.hasTrack ? none : child),
      'mode' => k.mode((context, m) => _inMode(m, w.mode!) ? child : none),
      'batteryAside' => k.batteryAside((context, a) => a.shown ? child : none),
      'batteryAsideOff' => k.batteryAside(
        (context, a) => a.shown ? none : child,
      ),
      'tempsAll' => k.tempsAll((context, all) => all ? child : none),
      'tempsOne' => k.tempsAll((context, all) => all ? none : child),
      'tempsHeat' => k.temps((context, t, _) => t.heat ? child : none),
      'tempsCalm' => k.temps((context, t, _) => t.heat ? none : child),
      'heroSpeed' => k.hero(
        (context, h) => h.kind == HeroKind.speed ? child : none,
      ),
      'heroLetter' => k.hero(
        (context, h) => h.kind == HeroKind.speed ? none : child,
      ),
      'todayRated' => k.today(
        (context, t) => t.efficiency != null ? child : none,
      ),
      'todayUnrated' => k.today(
        (context, t) => t.efficiency == null ? child : none,
      ),
      'shortcutSet' => k.shortcutKey(
        (context, key) => key != null ? child : none,
      ),
      'shortcutNone' => k.shortcutKey(
        (context, key) => key == null ? child : none,
      ),
      _ => none,
    };
  }

  /// A mode's element shows only while that mode drives: never parked, in
  /// reverse or on the charger.
  static bool _inMode(ModeView m, String mode) => switch (m.kind) {
    ModeKind.drive => m.mode?.label == mode,
    ModeKind.custom => mode == 'DIY',
    _ => false,
  };

  Widget draw(PackElement e, _Scope s) => switch (e) {
    PackClassic() => classic(e),
    PackReadout() => readout(e, s),
    PackLabel() => label(e, s),
    PackGauge() => gauge(e, s),
    PackShape() => shape(e, s),
    PackImageElement() => image(e),
    PackControl() => control(e, s),
    PackPages() => pages(e, s),
    PackGlyph() => glyph(e, s),
    // Found where it stands, as one thing, without taking a touch.
    PackGroup() => MetaData(
      behavior: HitTestBehavior.translucent,
      child: _inner(e.children, s.inside(e.rect.topLeft)),
    ),
    PackBlock() => block(e),
    PackArt() => const SizedBox.shrink(),
  };

  /// Classic's widgets retain their established intrinsic sizing and anchor
  /// semantics; the system pack supplies the positions and the gaps.
  Widget classic(PackClassic e) {
    final k = kit;
    if (k == null) return const SizedBox.shrink();
    final r = e.rect;
    final parts = k.classic;
    return switch (e.name) {
      'speedDial' => Positioned(
        left: r.left,
        top: r.top,
        child: parts.speedDial(),
      ),
      'powerBar' => Positioned(
        left: r.left,
        top: r.top,
        width: r.width,
        child: parts.powerBar(),
      ),
      'stateWordmark' => Positioned(
        left: r.left,
        top: r.top,
        width: r.width,
        child: parts.stateWordmark(),
      ),
      'modeLadder' => Positioned(
        left: r.left,
        bottom: PackCore.canvas.height - r.bottom,
        child: parts.modeLadder(),
      ),
      'leftKeys' => Positioned(
        left: r.left,
        top: r.top,
        child: parts.leftKeys(gap: e.gap),
      ),
      'resumeProjection' => Positioned(
        left: r.left,
        top: r.top,
        child: parts.resumeProjection(at: Offset(r.left, r.top)),
      ),
      'widgetPages' => Positioned(
        left: r.left,
        top: r.top,
        child: parts.widgetPages(),
      ),
      'tripStrip' => Positioned(
        left: r.left,
        right: PackCore.canvas.width - r.right,
        bottom: PackCore.canvas.height - r.bottom,
        child: parts.tripStrip(),
      ),
      _ => const SizedBox.shrink(),
    };
  }

  // ------------------------------------------------------------ readouts

  /// What [binding] reads now, rebuilt on its own view only.
  Widget reading(String binding, _Scope s, Widget Function(Reading) build) {
    final dot = binding.indexOf('.');
    final view = dot < 0 ? binding : binding.substring(0, dot);
    final field = dot < 0 ? '' : binding.substring(dot + 1);
    final k = kit;
    if (view == 'lock') {
      return lock!.view((context, v) => build(lockReading(v, field)));
    }
    if (view == 'trip') {
      return s.trip == null
          ? const SizedBox.shrink()
          : build(tripReading(s.trip!, field));
    }
    if (view == 'temps') {
      return s.temps == null
          ? const SizedBox.shrink()
          : build(tempsReading(s.temps!, field));
    }
    if (k == null) return const SizedBox.shrink();
    return switch (view) {
      'hero' => k.hero((context, v) => build(heroReading(v, field))),
      'power' => k.power((context, v) => build(powerReading(v, field))),
      'mode' =>
        s.badge != null
            ? build(modeReading(s.badge!, field))
            : k.mode((context, v) => build(modeReading(v, field))),
      'battery' => k.battery((context, v) => build(batteryReading(v, field))),
      'range' => k.range((context, v) => build(rangeReading(v, field))),
      'clock' => k.clock((context, v) => build(clockReading(v))),
      'ride' => k.ride((context, v) => build(rideReading(v, field))),
      'nav' => k.nav((context, v) => build(navReading(v, field))),
      'media' => k.media((context, v) => build(mediaReading(v, field))),
      'motor' => k.motor((context, v) => build(motorReading(v, field))),
      'today' => k.today((context, v) => build(todayReading(v, field))),
      'charging' => k.charging(
        (context, v) => build(chargingReading(v, field)),
      ),
      _ => const SizedBox.shrink(),
    };
  }

  /// What a gauge binding reads now.
  Widget fraction(String binding, Widget Function(GaugeReading) build) {
    final dot = binding.indexOf('.');
    final view = binding.substring(0, dot), field = binding.substring(dot + 1);
    final k = kit;
    if (view == 'lock') {
      return lock!.view(
        (context, v) => build(gaugeReading(lock: v, field: field)),
      );
    }
    if (k == null) return const SizedBox.shrink();
    return switch (view) {
      'hero' => k.hero(
        (context, v) => build(gaugeReading(hero: v, field: field)),
      ),
      'power' => k.power(
        (context, v) => build(gaugeReading(power: v, field: field)),
      ),
      'battery' => k.battery(
        (context, v) => build(gaugeReading(battery: v, field: field)),
      ),
      'media' => k.media(
        (context, v) => build(gaugeReading(media: v, field: field)),
      ),
      'motor' => k.motor(
        (context, v) => build(gaugeReading(motor: v, field: field)),
      ),
      'charging' => k.charging(
        (context, v) => build(gaugeReading(charging: v, field: field)),
      ),
      _ => const SizedBox.shrink(),
    };
  }

  static TextStyle _style(
    String family,
    double size,
    int weight,
    Color color, {
    bool tabular = false,
    double spacing = 0,
    double? height,
  }) => TextStyle(
    fontFamily: family,
    fontSize: size,
    letterSpacing: spacing,
    height: height,
    fontWeight: FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)],
    fontVariations: [FontVariation('wght', weight.toDouble())],
    fontFeatures: [if (tabular) const FontFeature.tabularFigures()],
    color: color,
  );

  static final _digit = RegExp('[0-9]');
  static final _rooms = <(String, double, int, bool, double, String), double>{};

  /// The least width a figure is drawn in: its digits as the face's widest
  /// (`widestDigits`, as the check fits it), so it is one width for each
  /// count of digits. Null for text with no digit in it.
  static double? _room(
    String text,
    String family,
    double size,
    int weight,
    bool tabular,
    double spacing,
  ) => !text.contains(_digit)
      ? null
      : _rooms[(family, size, weight, tabular, spacing, text.replaceAll(_digit, '0'))] ??=
            painterMeasure(
              widestDigits(
                text,
                painterMeasure,
                family: family,
                size: size,
                weight: weight,
                tabular: tabular,
                spacing: spacing,
              ),
              family: family,
              size: size,
              weight: weight,
              tabular: tabular,
              spacing: spacing,
            ).width;

  static Widget _roomed(double? room, Widget text) =>
      room == null ? text : FigureRoom(minWidth: room, child: text);

  /// A soft light in [c] round text or a glyph, [w] wide.
  static List<Shadow> _glow(Color c, double w) => [
    Shadow(color: c.withValues(alpha: 0.72), blurRadius: w),
    Shadow(color: c.withValues(alpha: 0.40), blurRadius: w * 2),
  ];

  static Alignment _align(String a, [String v = 'center']) => Alignment(
    switch (a) {
      'center' => 0,
      'right' => 1,
      _ => -1,
    },
    switch (v) {
      'top' => -1,
      'bottom' => 1,
      _ => 0,
    },
  );

  static TextAlign _textAlign(String a) => switch (a) {
    'center' => TextAlign.center,
    'right' => TextAlign.right,
    _ => TextAlign.left,
  };

  /// The text in its rect: a figure is never cut (shrunk if it ever outgrew
  /// the widest reading the check measured), free text ends in an ellipsis,
  /// on [lines] lines. [after] flows behind it on its baseline.
  static Widget _line(
    String text,
    TextStyle style,
    String align, {
    required bool free,
    int lines = 1,
    List<Widget> after = const [],
    String valign = 'center',
    Key? key,
    double? room,
  }) {
    if (after.isNotEmpty) {
      return Align(
        alignment: _align(align, valign),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: _align(align, valign),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              _roomed(
                room,
                Text(
                  text,
                  key: key,
                  maxLines: 1,
                  softWrap: false,
                  textAlign: _textAlign(align),
                  style: style,
                ),
              ),
              ...after,
            ],
          ),
        ),
      );
    }
    final stacked = '\n'.allMatches(text).length + 1;
    return Align(
      alignment: _align(align, valign),
      child: free
          ? Text(
              text,
              key: key,
              maxLines: lines,
              softWrap: lines > 1,
              overflow: TextOverflow.ellipsis,
              textAlign: _textAlign(align),
              style: style,
            )
          : FittedBox(
              fit: BoxFit.scaleDown,
              alignment: _align(align, valign),
              child: _roomed(
                room,
                Text(
                  text,
                  key: key,
                  maxLines: stacked,
                  softWrap: false,
                  textAlign: _textAlign(align),
                  style: style,
                ),
              ),
            ),
    );
  }

  /// What flows after a value: nothing while the value is unknown.
  ///
  /// One in its value's own colour ([own]) follows the value's state ([now]):
  /// a figure last seen is ash with its unit.
  List<Widget> _suffix(
    List<PackSuffix> all,
    String family,
    bool tabular,
    double? height,
    _Scope s,
    _Look l, {
    bool unknown = false,
    String? own,
    Color? now,
    String align = 'left',
  }) {
    return [
      for (final x in all)
        if (!unknown || x.keep) ...[
          SizedBox(width: x.gap),
          () {
            TextStyle style(Color c) => _style(
              family,
              x.size,
              x.weight,
              c,
              tabular: tabular,
              spacing: x.spacing,
              height: height,
            );
            final plain = x.color == own && now != null ? now : l.of(x.color);
            final key = theme.galleryTheme && x.tag != null
                ? ValueKey(x.tag!)
                : null;
            final lead = x.space ? ' ' : '';
            if (x.text case final t?) {
              return Text(
                '$lead$t',
                key: key,
                maxLines: 1,
                softWrap: false,
                style: style(plain),
              );
            }
            if (!packBindings[x.bind]!.figure) {
              return reading(
                x.bind!,
                s,
                (r) => Text(
                  '$lead${r.text.toUpperCase()}',
                  key: key,
                  maxLines: 1,
                  softWrap: false,
                  style: style(
                    r.level == Level.normal
                        ? plain
                        : l.reading(r, plain, stateColoured: true),
                  ),
                ),
              );
            }
            final binding = packBindings[x.bind]!;
            return reading(
              x.bind!,
              s,
              (r) => _roomed(
                _room(
                  '$lead${r.text.toUpperCase()}',
                  family,
                  x.size,
                  x.weight,
                  tabular,
                  x.spacing,
                ),
                Text(
                '$lead${r.text.toUpperCase()}',
                key: key,
                maxLines: 1,
                softWrap: false,
                textAlign: _textAlign(align),
                style: style(
                  l.reading(
                    r,
                    l.of(x.color),
                    stateColoured:
                        binding.stateColoured || binding.roles.isNotEmpty,
                  ),
                ),
                ),
              ),
            );
          }(),
        ],
    ];
  }

  /// A first suffix in the value's own type, a space on: one text with it
  /// ("128.4 KM"), as a theme writes it.
  static bool _joins(
    PackSuffix x,
    String color,
    double size,
    int weight,
    double spacing,
  ) =>
      x.space &&
      x.gap == 0 &&
      x.color == color &&
      x.size == size &&
      x.weight == weight &&
      x.spacing == spacing &&
      (x.bind == null || !packBindings[x.bind]!.figure);

  /// [build] with the text a joined suffix adds: its word now, or nothing.
  Widget _joined(PackSuffix? x, _Scope s, Widget Function(String) build) =>
      x == null
      ? build('')
      : x.text != null
      ? build(' ${x.text}')
      : reading(x.bind!, s, (u) => build(' ${u.text.toUpperCase()}'));

  Widget readout(PackReadout e, _Scope s) {
    final binding = packBindings[e.bind]!;
    final colours = [e.color, for (final x in e.suffix) x.color, e.colorParked];
    final joined =
        e.suffix.isNotEmpty &&
            _joins(e.suffix.first, e.color, e.size, e.weight, e.spacing)
        ? e.suffix.first
        : null;
    final rest = joined == null ? e.suffix : e.suffix.sublist(1);
    Widget draw(_Look l, Color own) => reading(
      e.bind,
      s,
      (r) => _joined(joined, s, (tail) {
        final color = l.reading(
          r,
          own,
          stateColoured: binding.stateColoured || binding.roles.isNotEmpty,
        );
        final after = _suffix(
          rest,
          e.family,
          e.tabular,
          e.lineHeight,
          s,
          l,
          unknown: r.unknown,
          own: e.color,
          now: color,
          align: e.align,
        );
        final text =
            '${e.upperCase ? r.text.toUpperCase() : r.text}${joined != null && (!r.unknown || joined.keep) ? tail : ''}';
        final style = _style(
          e.family,
          e.size,
          e.weight,
          color,
          tabular: e.tabular,
          spacing: e.spacing,
          height: e.lineHeight,
        );
        return _line(
          text,
          e.glow > 0 && !l.p.isLight
              ? style.copyWith(shadows: _glow(color, e.glow))
              : style,
          e.align,
          free: binding.widest == null && !e.shrink,
          lines: e.lines,
          after: after,
          valign: e.valign,
          key: _named(e),
          room: binding.widest == null
              ? null
              : _room(text, e.family, e.size, e.weight, e.tabular, e.spacing),
        );
      }),
    );
    return look(
      mode: _usesMode(colours),
      charge: _usesCharge(colours),
      badge: s.badge,
      (l) => e.colorParked == null || kit == null
          ? draw(l, l.of(e.color))
          : kit!.hero(
              (context, h) => draw(
                l,
                l.of(h.kind == HeroKind.park ? e.colorParked! : e.color),
              ),
            ),
    );
  }

  Widget label(PackLabel e, _Scope s) {
    final joined =
        e.suffix.isNotEmpty &&
            _joins(e.suffix.first, e.color, e.size, e.weight, e.spacing)
        ? e.suffix.first
        : null;
    final rest = joined == null ? e.suffix : e.suffix.sublist(1);
    return look(
      mode: _usesMode([e.color, for (final x in e.suffix) x.color]),
      charge: _usesCharge([e.color, for (final x in e.suffix) x.color]),
      badge: s.badge,
      (l) => _joined(
        joined,
        s,
        (tail) => _line(
          '${e.text}$tail',
          _style(
            e.family,
            e.size,
            e.weight,
            l.of(e.color),
            spacing: e.spacing,
            height: e.lineHeight,
          ),
          e.align,
          free: false,
          after: _suffix(rest, e.family, true, e.lineHeight, s, l),
          valign: e.valign,
          key: _named(e),
        ),
      ),
    );
  }

  /// One of core's glyphs: with `follows`, only while that reads something,
  /// in its state's colour.
  Widget glyph(PackGlyph e, _Scope s) {
    final size = math.min(e.rect.width, e.rect.height);
    Widget plain(Color c) => Center(
      child:
          kit?.glyph(e.name, size: size, color: c) ??
          lock!.glyph(e.name, size: size, color: c),
    );
    Widget draw(Color c) => e.glow <= 0
        ? plain(c)
        : look(
            (l) => l.p.isLight
                ? plain(c)
                : Stack(
                    alignment: Alignment.center,
                    children: [
                      ImageFiltered(
                        imageFilter: ImageFilter.blur(
                          sigmaX: e.glow / 2,
                          sigmaY: e.glow / 2,
                        ),
                        child: Opacity(opacity: 0.6, child: plain(c)),
                      ),
                      plain(c),
                    ],
                  ),
          );
    return look(
      mode: _usesMode([e.color]),
      charge: _usesCharge([e.color]),
      badge: s.badge,
      (l) => e.follows == null
          ? draw(l.of(e.color))
          : reading(
              e.follows!,
              s,
              (r) => r.text.isEmpty
                  ? const SizedBox.shrink()
                  : draw(
                      l.reading(
                        r,
                        l.of(e.color),
                        stateColoured: packBindings[e.follows]!.stateColoured,
                      ),
                    ),
            ),
    );
  }

  Widget block(PackBlock e) {
    final k = kit;
    if (k == null) return const SizedBox.shrink();
    return look(
      (l) => k.block(
        e.name,
        size: e.rect.size,
        style: BlockStyle(
          fontFamily: e.family,
          slanted: e.slanted,
          accent: l.of(e.accent),
          keys: theme.galleryTheme ? e.tag : null,
        ),
      ),
    );
  }

  // -------------------------------------------------------------- gauges

  Widget gauge(PackGauge e, _Scope s) {
    final k = kit;
    final sweep = e.entrance == 'sweep' && k != null && _dash;
    final colours = [
      e.fill,
      e.track,
      e.regenFill,
      e.head,
      e.rail,
      e.ticks?.color,
      for (final z in e.zones) z.fill,
    ];
    Widget paintFlowing(double reveal, double flow) => look(
      mode: _usesMode(colours),
      charge: _usesCharge(colours),
      badge: s.badge,
      (l) => fraction(e.bind, (g) {
        final regen = g.regen && e.regenFill != null;
        final fill = regen
            ? l.of(e.regenFill!)
            : !e.fillByLevel
            ? l.of(e.fill)
            : switch (g.level) {
                Level.critical => l.p.critical,
                Level.warning => l.p.warning,
                Level.normal =>
                  g.dim
                      ? l.p.ash
                      : g.role != null
                      ? l.of(g.role!)
                      : l.of(e.fill),
              };
        final ticks = e.ticks;
        return TweenAnimationBuilder<double>(
          tween: Tween(end: g.value),
          duration: _gaugeEase,
          curve: Curves.easeOutCubic,
          builder: (context, v, _) => CustomPaint(
            size: e.rect.size,
            painter: _GaugePainter(
              kind: e.kind,
              value: v,
              track: e.track == null ? null : l.of(e.track!),
              fill: fill,
              zones: e.fillByLevel || regen
                  ? const []
                  : [for (final z in e.zones) (z.from, l.of(z.fill))],
              gap: e.gap,
              lean: e.lean,
              points: e.points,
              thickness: e.thickness,
              start: e.start,
              sweep: e.sweep,
              vertical: e.axis == 'vertical',
              count: e.count,
              reveal: reveal,
              roundUp: e.roundUp,
              radius: e.radius,
              ticks: ticks == null
                  ? null
                  : _Ticks(
                      ticks,
                      l.of(ticks.color),
                      _style(
                        ticks.family,
                        ticks.size,
                        ticks.weight,
                        l.of(ticks.numeralColor),
                        tabular: true,
                        height: 1.0,
                      ),
                      g.scaleMax ?? 0,
                    ),
              inner: e.inner,
              fade: e.fade,
              head: e.head == null ? null : l.of(e.head!),
              glow: l.p.isLight ? 0 : e.glow,
              rail: e.rail == null ? null : l.of(e.rail!),
              flow: flow,
            ),
          ),
        );
      }),
    );
    Widget paint(double reveal) => paintFlowing(reveal, 0);
    if (e.flow && k != null) {
      return k.charging(
        (context, c) => _Flow(
          running: c.charging,
          builder: (flow) => paintFlowing(1, flow),
        ),
      );
    }
    return sweep
        ? k.entrance((context, t) => paint(t.clamp(0.0, 1.0)))
        : paint(1);
  }

  // -------------------------------------------------------------- shapes

  Widget shape(PackShape e, _Scope s) => IgnorePointer(
    child: look(
      mode: _usesMode([e.fill, e.stroke, e.edge]),
      charge: _usesCharge([e.fill, e.stroke, e.edge]),
      badge: s.badge,
      (l) => e.appearance != null && (e.appearance == 'light') != l.p.isLight
          ? const SizedBox.shrink()
          : CustomPaint(
              size: e.rect.size,
              painter: _ShapePainter(
                opacity: e.opacity,
                blur: e.blur,
                fade: e.fade,
                edge: e.edge == null ? null : l.of(e.edge!),
                shape: e.shape,
                fill: e.fill == null ? null : l.of(e.fill!),
                stroke: e.stroke == null ? null : l.of(e.stroke!),
                strokeWidth: e.strokeWidth,
                radius: e.radius,
                points: e.points,
              ),
            ),
    ),
  );

  Widget image(PackImageElement e) {
    final path = theme.pictures[e.asset];
    final bytes = theme.pictureBytes[e.asset];
    if (path == null && bytes == null) return const SizedBox.shrink();
    final fit = e.fit == 'contain' ? BoxFit.contain : BoxFit.fill;
    return IgnorePointer(
      child: bytes != null
          ? kit?.pictureBytes(bytes, fit: fit, opacity: e.opacity) ??
                lock!.pictureBytes(bytes, fit: fit, opacity: e.opacity)
          : kit?.picture(path!, fit: fit, opacity: e.opacity) ??
                lock!.picture(path!, fit: fit, opacity: e.opacity),
    );
  }

  Widget art(PackArt e) {
    final k = kit;
    if (k == null) return const SizedBox.shrink();
    if (e.ownFields) return k.art(e.name);
    final veil = <Rect>[], clear = <Rect>[];
    void collect(List<PackElement> list, Offset at) {
      for (final x in list) {
        final r = x.rect.shift(at);
        switch (x) {
          case PackReadout() ||
              PackLabel() ||
              PackGauge() ||
              PackGlyph() ||
              PackBlock():
            veil.add(r);
          case PackControl(name: 'modeBadge'):
            clear.add(r);
          case PackGroup(:final children):
            collect(children, r.topLeft);
          case PackPages(:final pages):
            for (final p in pages) {
              collect(p, r.topLeft);
            }
          default:
        }
      }
    }

    collect(elements, Offset.zero);
    if (e.colors.isEmpty) return k.art(e.name, veil: veil, clear: clear);
    return look(
      mode: _usesMode(e.colors),
      (l) =>
          k.art(e.name, veil: veil, clear: clear, accent: l.of(e.colors.first)),
    );
  }

  // ------------------------------------------------------------ controls

  ControlStyle _controlStyle(Map<String, Object> style, _Look l) =>
      ControlStyle(
        fill: style['fill'] is String ? l.of(style['fill']! as String) : null,
        foreground: style['foreground'] is String
            ? l.of(style['foreground']! as String)
            : null,
        border: style['border'] is String
            ? l.of(style['border']! as String)
            : null,
        radius: style['radius'] as double? ?? 16,
        fontFamily: style['fontFamily'] as String?,
        labelSize: style['labelSize'] as double? ?? 24,
        upperCase: style['upperCase'] as bool? ?? true,
        onGround: style['onGround'] as bool? ?? false,
      );

  static List<String?> _styleColours(Map<String, Object> style) => [
    for (final k in const ['fill', 'foreground', 'border']) style[k] as String?,
  ];

  static Map<String, Object> _primary(Map<String, Object> style) =>
      (style['primary'] as Map<String, Object>?) ?? const {};

  /// [list], in a room of its own: their rects are relative to it.
  Widget _inner(List<PackElement> list, _Scope s) => Stack(
    clipBehavior: Clip.none,
    children: [for (final x in list) placed(x, s)],
  );

  /// The pack's own fill and edge behind what a control holds.
  Widget _backing(PackControl e, _Look l, Widget child) {
    final st = e.style;
    final fill = st['fill'] is String ? l.of(st['fill']! as String) : null;
    final border = st['border'] is String
        ? l.of(st['border']! as String)
        : null;
    if (fill == null && border == null) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(st['radius'] as double? ?? 16),
        border: border == null ? null : Border.all(color: border, width: 2),
      ),
      child: child,
    );
  }

  /// A part of a control, in the room its elements take: they keep their
  /// rects in the control's.
  Widget _part(List<PackElement> list, Size control, _Scope at) {
    final b = _bounds(list);
    return SizedBox.fromSize(
      size: b.size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: -b.left,
            top: -b.top,
            width: control.width,
            height: control.height,
            child: _inner(list, at),
          ),
        ],
      ),
    );
  }

  static Rect _bounds(List<PackElement> list) =>
      list.map((x) => x.rect).reduce((a, b) => a.expandToInclude(b));

  static double _width(String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final w = painter.width;
    painter.dispose();
    return w;
  }

  /// How wide a figure's text reads now, with what flows after it.
  static double _natural(PackElement x, TripView t) {
    double suffix(
      List<PackSuffix> all,
      String family,
      bool unknown, [
      bool tabular = false,
    ]) {
      var w = 0.0;
      for (final s in all) {
        if (unknown && !s.keep) continue;
        final text =
            '${s.space ? ' ' : ''}${s.text ?? (s.bind!.startsWith('trip.') ? tripReading(t, s.bind!.substring(5)).text.toUpperCase() : s.widest.trim())}';
        w +=
            s.gap +
            math.max(
              s.bind == null
                  ? 0
                  : _room(text, family, s.size, s.weight, tabular, s.spacing) ?? 0,
              _width(
                text,
                _style(
                  family,
                  s.size,
                  s.weight,
                  const Color(0xFF000000),
                  spacing: s.spacing,
                  tabular: true,
                ),
              ),
            );
      }
      return w;
    }

    return switch (x) {
      PackReadout() when x.bind.startsWith('trip.') => () {
        final r = tripReading(t, x.bind.substring(5));
        final text = x.upperCase ? r.text.toUpperCase() : r.text;
        return math.min(
              x.rect.width,
              math.max(
                _room(text, x.family, x.size, x.weight, x.tabular, x.spacing) ?? 0,
                _width(
                  text,
                  _style(
                    x.family,
                    x.size,
                    x.weight,
                    const Color(0xFF000000),
                    spacing: x.spacing,
                    tabular: x.tabular,
                  ),
                ),
              ),
            ) +
            suffix(x.suffix, x.family, r.unknown, x.tabular);
      }(),
      PackLabel() =>
        _width(
              x.text,
              _style(
                x.family,
                x.size,
                x.weight,
                const Color(0xFF000000),
                spacing: x.spacing,
              ),
            ) +
            suffix(x.suffix, x.family, false),
      _ => x.rect.width,
    };
  }

  Widget control(PackControl e, _Scope s) {
    final size = e.rect.size;
    final inner = s.inside(e.rect.topLeft);
    final k = kit;
    if (k == null) return const SizedBox.shrink();
    Widget styled(Widget Function(ControlStyle) build) => look(
      mode: _usesMode(_styleColours(e.style)),
      (l) => build(_controlStyle(e.style, l)),
    );
    Widget held(List<PackElement> list, _Scope at) => look(
      mode: _usesMode(_styleColours(e.style)),
      badge: at.badge,
      (l) => _backing(
        e,
        l,
        SizedBox.fromSize(size: size, child: _inner(list, at)),
      ),
    );
    switch (e.name) {
      case 'modeBadge':
        return k.modeBadge((context, m, open) {
          final at = inner.inside(Offset.zero, badge: m);
          return held(
            open && e.childOpen.isNotEmpty ? e.childOpen : e.child,
            at,
          );
        });
      case 'modePicker':
        return OverflowBox(
          alignment: Alignment.topLeft,
          minHeight: 0,
          maxHeight: double.infinity,
          child: styled(
            (st) => k.modePicker(
              size: size,
              style: st,
              shape: e.style['rowShape'] == 'slanted'
                  ? RowShape.slanted
                  : RowShape.rounded,
            ),
          ),
        );
      case 'trip':
        return k.trip((context, t, tap, reset) {
          final at = inner.inside(Offset.zero, trip: t);
          if (e.style['flow'] case final String flow when e.figure.isNotEmpty) {
            // The figure at the width it reads, the reset mark right after
            // it, as a row the control's rect holds.
            final b = _bounds(e.figure);
            final width = e.figure
                .map((x) => _natural(x, t))
                .fold(0.0, math.max);
            final figure = SizedBox(
              width: width,
              height: b.height,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final x in e.figure)
                    Positioned(
                      left: 0,
                      top: x.rect.top - b.top,
                      width: width,
                      height: x.rect.height,
                      // A trip in a row keeps its glass over a picture.
                      child: _glassed(x, at, SizedBox(key: _key(x), child: draw(x, at))),
                    ),
                ],
              ),
            );
            final centre = flow == 'center';
            return SizedBox.fromSize(
              size: size,
              child: Align(
                alignment: centre ? Alignment.center : Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: tap(
                        Align(
                          alignment: centre
                              ? Alignment.center
                              : Alignment.centerLeft,
                          widthFactor: 1,
                          child: figure,
                        ),
                      ),
                    ),
                    if (reset != null && e.reset.isNotEmpty)
                      reset(_part(e.reset, size, at)),
                  ],
                ),
              ),
            );
          }
          return SizedBox.fromSize(
            size: size,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (e.figure.isNotEmpty)
                  Positioned.fromRect(
                    rect: _bounds(e.figure),
                    child: tap(_part(e.figure, size, at)),
                  ),
                if (reset != null && e.reset.isNotEmpty)
                  Positioned.fromRect(
                    rect: _bounds(e.reset),
                    child: reset(_part(e.reset, size, at)),
                  ),
              ],
            ),
          );
        });
      case 'temps':
        return k.temps(
          (context, t, tap) =>
              tap(held(e.child, inner.inside(Offset.zero, temps: t))),
        );
      case 'appsKey':
        return styled((st) => k.appsKey(size: size, style: st));
      case 'settingsKey':
        return styled((st) => k.settingsKey(size: size, style: st));
      case 'trunkKey':
        return styled((st) => k.trunkKey(size: size, style: st));
      case 'shortcutKey':
        return styled(
          (st) => k.shortcutKey(size: size, style: st, (context, key) {
            if (key == null) return const SizedBox.shrink();
            if (e.child.isEmpty) return key;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(child: _inner(e.child, inner)),
                key,
              ],
            );
          }),
        );
      case 'mediaTransport':
        return Align(
          alignment: Alignment.centerLeft,
          child: look(
            mode: _usesMode([
              ..._styleColours(e.style),
              ..._styleColours(_primary(e.style)),
            ]),
            (l) => k.mediaTransport(
              keySize: math.max(
                PackCore.touchMin,
                math.min(size.height, (size.width - 16) / 3),
              ),
              style: _controlStyle(e.style, l),
              primary: e.style['primary'] == null
                  ? null
                  : _controlStyle({..._primary(e.style), 'labelSize': 24.0}, l),
            ),
          ),
        );
      case 'navClose':
        return styled((st) => k.navClose(size: size, style: st));
      case 'turnArrow':
        return look(
          mode: _usesMode(_styleColours(e.style)),
          (l) => k.nav(
            (context, n) => n.active
                ? Center(
                    child: k.turnArrow(
                      n.instruction,
                      size: math.min(size.width, size.height),
                      color: e.style['foreground'] is String
                          ? l.of(e.style['foreground']! as String)
                          : l.accent,
                      hole: e.style['fill'] is String
                          ? l.of(e.style['fill']! as String)
                          : l.p.ink,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        );
      case 'volumeKey':
        return k.volumeKey(held(e.child, inner));
      case 'chargeLimitKey':
        return k.charging(
          (context, c) => c.limit == null
              ? const SizedBox.shrink()
              : k.chargeLimitKey(held(e.child, inner)),
        );
    }
    return const SizedBox.shrink();
  }

  // --------------------------------------------------------------- pages

  Widget pages(PackPages e, _Scope s) {
    final k = kit;
    if (k == null) return const SizedBox.shrink();
    final inner = s.inside(e.rect.topLeft);
    return look(
      (l) => k.pages(
        id: theme.pagesId(e),
        size: e.rect.size,
        children: [for (final page in e.pages) _inner(page, inner)],
        dot: (context, active) => e.dotShape == 'dash'
            ? AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutCubic,
                width: active ? 40 : 18,
                height: 10,
                child: CustomPaint(
                  painter: SlantPainter(l.of(active ? e.dotActive : e.dotIdle)),
                ),
              )
            // On any ground the check allows: an edge of ink round each dot.
            : Container(
                width: active ? 16 : 12,
                height: active ? 16 : 12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: l.of(active ? e.dotActive : e.dotIdle),
                  border: Border.all(color: l.p.ink, width: 2),
                ),
              ),
      ),
    );
  }
}

/// A band's light running up its fill while [running], every 2.2 s, and
/// nothing animating otherwise.
class _Flow extends StatefulWidget {
  const _Flow({required this.running, required this.builder});
  final bool running;
  final Widget Function(double flow) builder;

  @override
  State<_Flow> createState() => _FlowState();
}

class _FlowState extends State<_Flow> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );

  @override
  void initState() {
    super.initState();
    if (widget.running) _c.repeat();
  }

  @override
  void didUpdateWidget(_Flow old) {
    super.didUpdateWidget(old);
    if (widget.running && !_c.isAnimating) _c.repeat();
    if (!widget.running && _c.isAnimating) {
      _c
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) => widget.builder(widget.running ? _c.value : 0),
  );
}

/// An arc's scale as it is drawn now.
class _Ticks {
  const _Ticks(this.t, this.color, this.style, this.max);
  final PackTicks t;
  final Color color;
  final TextStyle style;
  final int max;
}

class _GaugePainter extends CustomPainter {
  _GaugePainter({
    required this.kind,
    required this.value,
    required this.track,
    required this.fill,
    this.zones = const [],
    this.gap = 4,
    this.lean = 0,
    this.points = const [],
    required this.thickness,
    required this.start,
    required this.sweep,
    required this.vertical,
    required this.count,
    required this.reveal,
    this.roundUp = false,
    this.radius = 0,
    this.ticks,
    this.inner = const [],
    this.fade = const [1, 1],
    this.head,
    this.glow = 0,
    this.rail,
    this.flow = 0,
  });
  final double flow;
  final List<Offset> inner;
  final List<double> fade;
  final Color? head, rail;
  final double glow;
  final bool roundUp;
  final double radius;
  final _Ticks? ticks;
  final String kind;
  final double value, thickness, start, sweep, reveal;
  final Color? track;
  final Color fill;
  final bool vertical;
  final int count;

  /// From where along the gauge the fill is another colour.
  final List<(double, Color)> zones;
  final double gap, lean;
  final List<Offset> points;

  Color _fillAt(double at) {
    var c = fill;
    for (final (from, z) in zones) {
      if (at + 1e-9 >= from) c = z;
    }
    return c;
  }

  /// [fill] over the stretch [a]..[b] of the gauge, split where a zone starts.
  void _zoned(
    double a,
    double b,
    void Function(double from, double to, Color c) paint,
  ) {
    final cuts = [
      a,
      for (final (from, _) in zones)
        if (from > a && from < b) from,
      b,
    ];
    for (var i = 0; i + 1 < cuts.length; i++) {
      paint(cuts[i], cuts[i + 1], _fillAt(cuts[i]));
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final v = value.clamp(0.0, 1.0);
    switch (kind) {
      case 'arc':
        final r = math.max(
          0.0,
          math.min(size.width, size.height) / 2 - thickness / 2,
        );
        final oval = Rect.fromCircle(
          center: size.center(Offset.zero),
          radius: r,
        );
        final paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = thickness
          ..strokeCap = StrokeCap.round;
        final a0 = start * math.pi / 180, full = sweep * math.pi / 180 * reveal;
        if (track case final t?) {
          canvas.drawArc(oval, a0, full, false, paint..color = t);
        }
        if (v > 0) {
          _zoned(
            0,
            v,
            (from, to, c) => canvas.drawArc(
              oval,
              a0 + full * from,
              full * (to - from),
              false,
              paint..color = c,
            ),
          );
        }
        if (ticks case final k?) {
          // Major ticks from 0 to the scale's top, minor ones between, and
          // the numerals core reads from the scale itself.
          final outer = r - thickness / 2 - k.t.inset,
              steps = k.t.count * (k.t.minor + 1);
          final line = Paint()
            ..color = k.color
            ..strokeWidth = 2;
          for (var i = 0; i <= steps; i++) {
            final major = i % (k.t.minor + 1) == 0;
            final a = a0 + sweep * math.pi / 180 * i / steps;
            final dir = Offset(math.cos(a), math.sin(a)),
                c0 = size.center(Offset.zero);
            canvas.drawLine(
              c0 + dir * outer,
              c0 + dir * (outer - (major ? k.t.length : k.t.length / 2)),
              line..strokeWidth = major ? 3 : 1.5,
            );
            if (major && k.t.numerals && k.max > 0) {
              final tp = TextPainter(
                text: TextSpan(
                  text: '${(k.max * i / steps).round()}',
                  style: k.style,
                ),
                textDirection: TextDirection.ltr,
              )..layout();
              tp.paint(
                canvas,
                c0 +
                    dir * (outer - k.t.length - 6 - tp.height * .7) -
                    Offset(tp.width / 2, tp.height / 2),
              );
              tp.dispose();
            }
          }
        }
      case 'bar':
        final cross = math.min(thickness, vertical ? size.width : size.height);
        final along = (vertical ? size.height : size.width) * reveal;
        final radius = Radius.circular(cross / 2);
        Rect part(double f) => vertical
            ? Rect.fromLTWH(
                (size.width - cross) / 2,
                size.height - along * f,
                cross,
                along * f,
              )
            : Rect.fromLTWH(0, (size.height - cross) / 2, along * f, cross);
        if (track case final t?) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(part(1), radius),
            Paint()..color = t,
          );
        }
        if (v > 0 && zones.isEmpty) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(part(v), radius),
            Paint()..color = fill,
          );
        }
        if (v > 0 && zones.isNotEmpty) {
          canvas.save();
          canvas.clipRRect(RRect.fromRectAndRadius(part(v), radius));
          _zoned(0, v, (from, to, c) {
            final r = vertical
                ? Rect.fromLTRB(
                    0,
                    size.height - along * to,
                    size.width,
                    size.height - along * from,
                  )
                : Rect.fromLTRB(along * from, 0, along * to, size.height);
            canvas.drawRect(r, Paint()..color = c);
          });
          canvas.restore();
        }
      case 'band':
        _band(canvas, v);
      case 'path':
        if (points.length < 2) return;
        final path = Path()..addPolygon(points, false);
        final paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = thickness
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        final metrics = path.computeMetrics().toList();
        final length = metrics.fold<double>(0, (a, m) => a + m.length);
        void along(double from, double to, Color c) {
          var at = 0.0;
          for (final m in metrics) {
            final s = (from * length - at).clamp(0.0, m.length),
                e = (to * length - at).clamp(0.0, m.length);
            if (e > s) canvas.drawPath(m.extractPath(s, e), paint..color = c);
            at += m.length;
          }
        }
        if (track case final t?) along(0, reveal, t);
        if (v > 0) _zoned(0, v * reveal, along);
      default:
        final cross = math.min(thickness, vertical ? size.width : size.height);
        final along = vertical ? size.height : size.width;
        final each = (along - gap * (count - 1)) / count;
        final lit = roundUp
            ? (v * count - 1e-6).ceil().clamp(0, count)
            : (v * count).round();
        final shown = (count * reveal).ceil();
        for (var i = 0; i < shown; i++) {
          final o = i * (each + gap);
          final r = vertical
              ? Rect.fromLTWH(
                  (size.width - cross) / 2,
                  size.height - o - each,
                  cross,
                  each,
                )
              : Rect.fromLTWH(o, (size.height - cross) / 2, each, cross);
          final c = i < lit ? _fillAt(i / count) : track;
          if (c == null) continue;
          if (lean > 0 && !vertical) {
            // A slanted cut: the top edge set right of the foot by [lean] of the height.
            final l = math.min(r.height * lean, r.width * 0.45);
            final corners = [
              Offset(r.left + l, r.top),
              Offset(r.right, r.top),
              Offset(r.right - l, r.bottom),
              Offset(r.left, r.bottom),
            ];
            canvas.drawPath(
              radius > 0
                  ? smoothPolygon(corners, radius)
                  : (Path()..addPolygon(corners, true)),
              Paint()..color = c,
            );
          } else {
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                r,
                Radius.circular(radius > 0 ? radius : 2),
              ),
              Paint()..color = c,
            );
          }
        }
    }
  }

  /// The point [t] of the way along [line], by its length.
  static Offset _at(List<Offset> line, double t) {
    final lengths = [
      for (var i = 0; i + 1 < line.length; i++)
        (line[i + 1] - line[i]).distance,
    ];
    final total = lengths.fold(0.0, (a, b) => a + b);
    var left = t.clamp(0.0, 1.0) * total;
    for (var i = 0; i < lengths.length; i++) {
      if (left <= lengths[i] || i == lengths.length - 1) {
        return Offset.lerp(
          line[i],
          line[i + 1],
          lengths[i] == 0 ? 0 : (left / lengths[i]).clamp(0.0, 1.0),
        )!;
      }
      left -= lengths[i];
    }
    return line.last;
  }

  /// A band between [points] (outer) and [inner]: its ground fading in
  /// from the outer edge, the fill from the foot to [v] fading up to the
  /// value, the bar across at the value over its glow, the edges, then the
  /// scale along the outer edge with its numerals outside.
  void _band(Canvas canvas, double v) {
    if (points.length < 2 || inner.length != points.length) return;
    final outline = Path()..addPolygon([...points, ...inner.reversed], true);
    if (track case final t?) {
      canvas.drawPath(outline, Paint()..shader = _across(t));
    }
    final f = v * reveal;
    if (f > 0.005) {
      canvas.save();
      canvas.clipPath(outline);
      // The outer edge to the value, back down the inner edge.
      List<Offset> upTo(List<Offset> line) {
        final out = [line.first];
        final lengths = [
          for (var i = 0; i + 1 < line.length; i++)
            (line[i + 1] - line[i]).distance,
        ];
        final total = lengths.fold(0.0, (a, b) => a + b);
        var at = 0.0;
        for (var i = 0; i < lengths.length; i++) {
          at += lengths[i];
          if (at / total < f) out.add(line[i + 1]);
        }
        out.add(_at(line, f));
        return out;
      }

      final a = upTo(points), b = upTo(inner);
      final block = Path()..addPolygon([...a, ...b.reversed], true);
      final c = _fillAt(0);
      final bounds = block.getBounds();
      canvas.drawPath(
        block,
        Paint()
          ..shader =
              LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [
                  c.withValues(alpha: fade[0]),
                  c.withValues(alpha: fade[1]),
                ],
              ).createShader(
                Rect.fromPoints(
                  Offset(bounds.left, points.first.dy),
                  Offset(bounds.right, _at(inner, f).dy),
                ),
              ),
      );
      if (flow > 0) {
        // A light running up the fill, fading in and out at its ends.
        final fade =
            (flow < 0.15
                    ? flow / 0.15
                    : (flow > 0.85 ? (1 - flow) / 0.15 : 1.0))
                .clamp(0.0, 1.0);
        final light = Color.lerp(c, head ?? c, 0.45)!;
        canvas.drawPath(
          block,
          Paint()
            ..shader =
                LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    light.withValues(alpha: 0),
                    light.withValues(alpha: 0.48 * fade),
                    light.withValues(alpha: 0),
                  ],
                  stops: [
                    (flow - 0.22).clamp(0.0, 1.0),
                    flow,
                    (flow + 0.22).clamp(0.0, 1.0),
                  ],
                ).createShader(
                  Rect.fromPoints(
                    Offset(bounds.left, points.first.dy),
                    Offset(bounds.right, _at(inner, f).dy),
                  ),
                ),
        );
      }
      final hOut = _at(points, f), hIn = _at(inner, f);
      if (glow > 0) {
        canvas.drawLine(
          hOut,
          hIn,
          Paint()
            ..color = c.withValues(alpha: 0.75)
            ..strokeWidth = glow
            ..strokeCap = StrokeCap.round
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, glow),
        );
      }
      if (head case final h?) {
        canvas.drawLine(
          hOut,
          hIn,
          Paint()
            ..color = h
            ..strokeWidth = 3.5
            ..strokeCap = StrokeCap.round,
        );
      }
      canvas.restore();
    }
    if (rail case final r?) {
      final edge = Paint()..style = PaintingStyle.stroke;
      canvas.drawPath(
        Path()..addPolygon(points, false),
        edge
          ..color = r
          ..strokeWidth = 2.6,
      );
      canvas.drawPath(
        Path()..addPolygon(inner, false),
        edge
          ..color = r.withValues(alpha: 0.22)
          ..strokeWidth = 1.2,
      );
    }
    if (ticks case final k?) {
      final marks = <(double, bool, int?)>[];
      if (k.t.step case final step?) {
        if (k.max > 0) {
          for (var n = 0, i = 0; n <= k.max; n += step, i++) {
            final major = i % k.t.every == 0;
            marks.add((n / k.max, major, major ? n : null));
          }
        }
      } else {
        final steps = k.t.count * (k.t.minor + 1);
        for (var i = 0; i <= steps; i++) {
          final major = i % (k.t.minor + 1) == 0;
          marks.add((
            i / steps,
            major,
            major && k.max > 0 ? (k.max * i / steps).round() : null,
          ));
        }
      }
      for (final (t, major, n) in marks) {
        final o = _at(points, t), i = _at(inner, t);
        final dir = (i - o) / math.max(1e-6, (i - o).distance);
        final len = major ? k.t.length : k.t.length / 2;
        canvas.drawLine(
          o,
          o + dir * len,
          Paint()
            ..color = major
                ? k.color
                : k.color.withValues(alpha: k.color.a * 0.5)
            ..strokeWidth = major ? k.t.width : k.t.width * 0.55,
        );
        if (n != null && k.t.numerals) {
          final tp = TextPainter(
            text: TextSpan(text: '$n', style: k.style),
            textDirection: TextDirection.ltr,
          )..layout();
          // Outside the band: away from the inner edge.
          final left = dir.dx > 0;
          final x = left ? o.dx - k.t.inset - tp.width : o.dx + k.t.inset;
          tp.paint(canvas, Offset(x, o.dy - tp.height / 2));
          tp.dispose();
        }
      }
    }
  }

  /// The band's ground: [t] faint at the outer edge, gone at the inner.
  Shader _across(Color t) {
    final mid = points.length ~/ 2;
    final outerLeft = points[mid].dx < inner[mid].dx;
    return LinearGradient(
      begin: outerLeft ? Alignment.centerLeft : Alignment.centerRight,
      end: outerLeft ? Alignment.centerRight : Alignment.centerLeft,
      colors: [
        t.withValues(alpha: 0.16),
        t.withValues(alpha: 0.08),
        t.withValues(alpha: 0),
      ],
      stops: const [0, 0.45, 1],
    ).createShader(Rect.fromPoints(points[mid], inner[mid]));
  }

  @override
  bool shouldRepaint(_GaugePainter o) =>
      o.value != value ||
      o.flow != flow ||
      o.fill != fill ||
      o.track != track ||
      o.head != head ||
      o.rail != rail ||
      o.glow != glow ||
      o.reveal != reveal ||
      o.kind != kind ||
      o.thickness != thickness ||
      o.zones.length != zones.length ||
      o.ticks?.max != ticks?.max ||
      o.ticks?.color != ticks?.color ||
      [for (var i = 0; i < zones.length; i++) zones[i] != o.zones[i]]
          .any((x) => x);
}

class _ShapePainter extends CustomPainter {
  _ShapePainter({
    required this.shape,
    required this.fill,
    required this.stroke,
    required this.strokeWidth,
    required this.radius,
    required this.points,
    this.edge,
    this.opacity = 1,
    this.blur = 0,
    this.fade,
  });
  final double opacity, blur;
  final PackFade? fade;

  /// [c] as the shape paints it: its opacity, its fade across the rect, its soft edge.
  Paint _paint(Color c, Size size) {
    final p = Paint()..color = c.withValues(alpha: c.a * opacity);
    if (fade case final f?) {
      final (begin, end) = switch (f.to) {
        'top' => (Alignment.bottomCenter, Alignment.topCenter),
        'bottom' => (Alignment.topCenter, Alignment.bottomCenter),
        'left' => (Alignment.centerRight, Alignment.centerLeft),
        _ => (Alignment.centerLeft, Alignment.centerRight),
      };
      p.shader = LinearGradient(
        begin: begin,
        end: end,
        colors: [
          for (final o in f.opacity) c.withValues(alpha: c.a * o * opacity),
        ],
        stops: f.stops,
      ).createShader(Offset.zero & size);
    }
    if (blur > 0) p.maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
    return p;
  }

  final String shape;
  final Color? fill, stroke, edge;
  final double strokeWidth, radius;
  final List<Offset> points;

  Path _path(Size size) {
    final r = Offset.zero & size;
    return switch (shape) {
      'rrect' =>
        Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(radius))),
      'circle' => Path()..addOval(r),
      'poly' =>
        radius > 0
            ? smoothPolygon(points, radius)
            : (Path()..addPolygon(points, true)),
      // Along the rect's longer side, through its middle.
      'line' =>
        size.width >= size.height
            ? (Path()
                ..moveTo(0, size.height / 2)
                ..lineTo(size.width, size.height / 2))
            : (Path()
                ..moveTo(size.width / 2, 0)
                ..lineTo(size.width / 2, size.height)),
      _ => Path()..addRect(r),
    };
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _path(size);
    if (fill case final f? when shape != 'line') {
      canvas.drawPath(path, _paint(f, size));
    }
    if (edge case final c?) {
      // The left 4 px, inside the shape's own corners.
      canvas.save();
      canvas.clipPath(path);
      canvas.drawRect(Rect.fromLTWH(0, 0, 4, size.height), Paint()..color = c);
      canvas.restore();
    }
    final s = stroke ?? (shape == 'line' ? fill : null);
    if (s != null && (strokeWidth > 0 || shape == 'line')) {
      // An outline lies inside its rect, as a border does.
      final w = strokeWidth > 0 ? strokeWidth : 2.0;
      final inner = (Offset.zero & size).deflate(w / 2);
      final outline = switch (shape) {
        'rect' => Path()..addRect(inner),
        'rrect' =>
          Path()..addRRect(
            RRect.fromRectAndRadius(
              inner,
              Radius.circular(math.max(0, radius - w / 2)),
            ),
          ),
        'circle' => Path()..addOval(inner),
        _ => path,
      };
      canvas.drawPath(
        outline,
        _paint(s, size)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth > 0 ? strokeWidth : 2,
      );
    }
  }

  @override
  bool shouldRepaint(_ShapePainter o) =>
      o.opacity != opacity ||
      o.blur != blur ||
      o.fade != fade ||
      o.edge != edge ||
      o.fill != fill ||
      o.stroke != stroke ||
      o.shape != shape ||
      o.radius != radius ||
      o.strokeWidth != strokeWidth;
}
