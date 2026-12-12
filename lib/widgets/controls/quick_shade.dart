import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/mock_provider.dart';
import '../../services/analytics_logger.dart';
import '../../services/trusted_clock.dart';
import '../../state/active_theme.dart';
import '../../state/apps_state.dart';
import '../../state/hotspot_state.dart';
import '../../state/auto_brightness.dart';
import '../../state/hints.dart';
import '../../state/firmware_state.dart';
import '../../state/format_settings.dart';
import '../../state/media_state.dart';
import '../../state/ota_state.dart';
import '../../state/riding_lockout.dart';
import '../../state/riding_settings.dart';
import '../../state/settings_state.dart';
import '../../state/theme_state.dart';
import '../../state/toast_state.dart';
import '../../theme/colors.dart';
import '../../theme/dash_theme.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../themes/engine/theme_api.dart' show ShadeStyle;
import '../status_bar/status_bar.dart';
import '../status_bar/status_icons.dart';
import 'control_panel.dart';
import 'edge_swipe.dart';
import '../../themes/engine/core_kit.dart' show shownSocProvider, shownSocTenthProvider, socFigure;

/// Core's quick controls as a shade pulled down from the status strip, for a
/// theme that asks for one (`HostChoices.shade`). Ported from
/// hrishiuttekar's Apex theme (MIT): its shade re-built its own hazard and
/// beam keys; here every key is core's [QuickKey] and every card opens
/// core's screen through core's gate, so a rule changed for the edge panel
/// changes here too.
///
/// At a stop: the time and date, the quick keys (hazard, beam, restart),
/// cards into Wi-Fi, the hotspot, Bluetooth, appearance and Updates (Apps
/// and Settings have their own keys on every theme), and brightness
/// with Auto, over a scrim (never a blur: it costs a full-screen pass on
/// this GPU). On the move: a strip of the keys the ride allows (hazard,
/// beam, a brightness step) under the status strip and above the middle of
/// the screen. Nothing is built while it is shut.
class QuickShade extends ConsumerWidget {
  const QuickShade({super.key, required this.open, required this.shift, this.band = 0, required this.keys, required this.style, required this.onClose});
  final bool open;

  /// How far an alert banner reaches below the strip: the shade drops under it.
  final double shift;

  /// The tell-tale row under the strip (`telltaleBandProvider`): the
  /// shade's surface reaches up behind it, its content starts below it.
  final double band;
  final List<QuickKey> keys;
  final ShadeStyle style;
  final VoidCallback onClose;

  static const top = StatusBar.height;
  static const side = 40.0;
  static const gap = 16.0;
  static const keyWidth = 224.0;
  static const keyHeight = DashTouch.primary;
  static const cardHeight = 104.0;
  static const rowHeight = DashTouch.primary;
  static const fullHeight = gap + 64 + gap + keyHeight + gap + cardHeight + gap + rowHeight + 30;

  /// The strip on the move: the band's place, clear of the turn-signal
  /// corners and as low as one row of keys.
  static const stripInset = 120.0;
  static const stripPadding = 12.0;

  /// On the move under an alert banner a strip under the banner would reach
  /// the middle of the screen: the keys hang in a column at the right
  /// instead, as the edge panel's do, and the speed stays clear.
  static const columnRight = 40.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final riding = ref.watch(ridingLockoutProvider);
    final p = ref.watch(uiThemeProvider);
    final compact = shift > 0;
    final size = compact ? DashTouch.min : keyHeight;
    final column = riding && compact;
    final height = band +
        (column
            ? keys.length * size + (keys.length - 1) * stripPadding + 2 * stripPadding
            : riding
                ? size + 2 * stripPadding
                : fullHeight);
    final (double? left, double right, double? width) = column
        ? (null, columnRight, keyWidth + 2 * stripPadding)
        : riding
            ? (stripInset, stripInset, null)
            : (0.0, 0.0, null);
    // A swipe up puts it away, by distance or a flick, as the pull opens it.
    Widget closeOnSwipeUp(Widget child) => EdgeSwipe(target: 'ctl-swipe-close', down: false, claim: true, onSwipe: () => swipeClose(onClose), child: child);

    return TweenAnimationBuilder<double>(
      tween: Tween(end: open ? 1 : 0),
      duration: DashMotion.normal,
      curve: Curves.easeOutCubic,
      builder: (context, t, child) {
        if (t == 0) return const SizedBox.shrink();
        return Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !open,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onClose,
                  child: closeOnSwipeUp(ColoredBox(key: const ValueKey('ctl-scrim'), color: p.ink.withValues(alpha: (riding ? 0.15 : 0.5) * t))),
                ),
              ),
            ),
            // Clipped at its top: it slides out from under the strip and
            // never over the banner above it.
            Positioned(
              left: left,
              right: right,
              width: width,
              top: top + shift,
              height: height,
              child: ClipRect(
                child: FractionalTranslation(
                  translation: Offset(0, t - 1),
                  child: IgnorePointer(ignoring: !open, child: child),
                ),
              ),
            ),
          ],
        );
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        child: closeOnSwipeUp(riding
            ? _Strip(keys: keys, size: size, band: band, style: style, palette: p, column: column)
            : _Full(keys: keys, band: band, style: style, onClose: onClose)),
      ),
    );
  }
}

TextStyle _label(ShadeStyle s, double size, Color color, {FontWeight weight = FontWeight.w600, double spacing = 2}) =>
    TextStyle(fontFamily: s.fontFamily ?? DashText.family, fontSize: size, fontWeight: weight, letterSpacing: spacing, color: color);

BoxDecoration _surface(DashTheme p, Color accent) => BoxDecoration(
      color: p.ink,
      border: Border(bottom: BorderSide(color: accent, width: 3)),
    );

/// On the move: the keys the ride allows, nothing that waits for a stop.
class _Strip extends StatelessWidget {
  const _Strip({required this.keys, required this.size, required this.band, required this.style, required this.palette, required this.column});
  final List<QuickKey> keys;
  final double size;
  final double band;
  final ShadeStyle style;
  final DashTheme palette;
  final bool column;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final decoration = BoxDecoration(
      color: p.ink,
      borderRadius: BorderRadius.vertical(bottom: Radius.circular(style.radius)),
    );
    if (column) {
      return Container(
        key: const ValueKey('quick-shade-strip'),
        padding: const EdgeInsets.all(QuickShade.stripPadding).add(EdgeInsets.only(top: band)),
        decoration: decoration,
        child: Column(
          children: [
            for (final (i, k) in keys.indexed) ...[
              if (i > 0) const SizedBox(height: QuickShade.stripPadding),
              _ShadeKey(k, height: size, style: style, palette: p),
            ],
          ],
        ),
      );
    }
    return Container(
      key: const ValueKey('quick-shade-strip'),
      padding: EdgeInsets.fromLTRB(QuickShade.stripPadding, band, QuickShade.stripPadding, 0),
      decoration: decoration,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final (i, k) in keys.indexed) ...[
            if (i > 0) const SizedBox(width: QuickShade.gap),
            _ShadeKey(k, height: size, style: style, palette: p),
          ],
        ],
      ),
    );
  }
}

/// At a stop.
class _Full extends ConsumerWidget {
  const _Full({required this.keys, required this.band, required this.style, required this.onClose});
  final List<QuickKey> keys;
  final double band;
  final ShadeStyle style;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    final live = ref.watch(accentProvider);
    final accent = style.accent?.of(p, live: live) ?? live;
    final v = (
      time: ref.watch(vehicleProvider.select((v) => v.time)),
      soc: ref.watch(shownSocProvider),
      tenth: ref.watch(shownSocTenthProvider),
    );
    final dateOrder = ref.watch(dateOrderProvider);
    // The richer brightness row stands for the step key here, and Settings
    // is a card.
    final shown = keys.where((k) => k.id != 'ctl-brightness' && k.id != 'ctl-settings');
    final cards = shadeCards(ref, palette: p, onClose: onClose);

    return Container(
      key: const ValueKey('quick-shade'),
      padding: EdgeInsets.fromLTRB(QuickShade.side, band + QuickShade.gap, QuickShade.side, 0),
      decoration: _surface(p, accent),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 64,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(v.time, key: const ValueKey('shade-clock'), style: _label(style, 48, p.bone, spacing: 0)),
                const SizedBox(width: 20),
                // No date while the clock cannot be right (the time reads --:--).
                if (TrustedClock.trusted)
                  Text(formatDate(TrustedClock.wall(), order: dateOrder).toUpperCase(),
                      key: const ValueKey('shade-date'), style: _label(style, 24, p.ash)),
                const Spacer(),
                Text(v.soc == null ? '—' : '${socFigure(v.soc!, v.tenth)}%', key: const ValueKey('shade-battery'), style: _label(style, 32, p.bone, spacing: 0)),
              ],
            ),
          ),
          const SizedBox(height: QuickShade.gap),
          SizedBox(
            height: QuickShade.keyHeight,
            child: Row(
              children: [
                for (final (i, k) in shown.indexed) ...[
                  if (i > 0) const SizedBox(width: QuickShade.gap),
                  _ShadeKey(k, height: QuickShade.keyHeight, style: style, palette: p),
                ],
              ],
            ),
          ),
          const SizedBox(height: QuickShade.gap),
          SizedBox(
            height: QuickShade.cardHeight,
            child: Row(
              children: [
                for (final (i, c) in cards.indexed) ...[
                  if (i > 0) const SizedBox(width: QuickShade.gap),
                  _Card(card: c, style: style, palette: p, accent: accent),
                ],
              ],
            ),
          ),
          const SizedBox(height: QuickShade.gap),
          _BrightnessRow(style: style, palette: p, accent: accent),
          const Spacer(),
          Center(
            child: Container(
              width: 72,
              height: 6,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(color: p.ash, borderRadius: BorderRadius.circular(3)),
            ),
          ),
        ],
      ),
    );
  }
}

/// A quick key with room for its word.
class _ShadeKey extends StatelessWidget {
  const _ShadeKey(this.k, {required this.height, required this.style, required this.palette});
  final QuickKey k;
  final double height;
  final ShadeStyle style;
  final DashTheme palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final fill = k.active ? (k.activeColor ?? p.bone) : p.inkLift;
    final fg = k.foreground;
    return GestureDetector(
      key: ValueKey(k.id),
      behavior: HitTestBehavior.opaque,
      onTap: k.enabled
          ? () {
              HapticFeedback.lightImpact();
              k.onTap();
            }
          : null,
      onLongPress: k.enabled ? k.onLongPress : null,
      child: AnimatedOpacity(
        opacity: k.enabled ? 1 : 0.35,
        duration: DashMotion.fast,
        child: AnimatedContainer(
          duration: DashMotion.fast,
          width: QuickShade.keyWidth,
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(style.radius),
            border: k.armed ? Border.all(color: p.critical, width: 2.5) : null,
          ),
          child: Row(
            children: [
              SizedBox(width: k.shadeIconWidth, child: Center(child: k.icon(fg))),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  k.word,
                  key: ValueKey('${k.id}-label'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: _label(style, 24, k.active ? p.ink : (k.captionColor ?? p.bone)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.card, required this.style, required this.palette, required this.accent});
  final ShadeCard card;
  final ShadeStyle style;
  final DashTheme palette;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final ShadeCard(:id, :icon, :title, :status, :lit, :enabled, :onTap, :onLongPress) = card;
    return Expanded(
      child: GestureDetector(
        key: ValueKey(id),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: AnimatedOpacity(
          opacity: enabled ? 1 : 0.35,
          duration: DashMotion.fast,
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: p.inkLift, borderRadius: BorderRadius.circular(style.radius)),
            child: Stack(
              children: [
                if (lit) Positioned(left: 0, top: 0, bottom: 0, width: 4, child: ColoredBox(color: accent)),
                // The glyph over the title: five cards in a row leave a
                // title about 200 px, not room for both side by side
                // ("HOTSP", "BLUET" in 2026-12-06's audit).
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      SizedBox(width: 30, height: 30, child: Center(child: icon)),
                      Text(title,
                          key: ValueKey('$id-title'),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.fade,
                          style: _label(style, 24, p.bone).copyWith(height: 1.1)),
                      Text(status,
                          key: ValueKey('$id-status'),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.fade,
                          style: _label(style, 20, lit ? p.bone : p.ash, weight: FontWeight.w400, spacing: 0.5).copyWith(height: 1.1)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Brightness as Settings → Display has it: the level while auto brightness
/// is off (saved on release, not on every step of the drag), and AUTO, the
/// same auto-brightness feature, with Settings' caption while it is on.
typedef _Brightness = ({int level, bool auto, String caption, void Function(double, {bool persist}) set, VoidCallback toggleAuto});

_Brightness _brightness(WidgetRef ref) {
  final level = ref.watch(brightnessProvider);
  final auto = ref.watch(ridingSettingsProvider.select((s) => s.isOn(RidingFeature.autoBrightness)));
  final b = ref.read(brightnessProvider.notifier);
  return (
    level: level,
    auto: auto,
    caption: autoBrightnessCaption(on: auto, level: level),
    set: (x, {persist = true}) => b.set(x.round(), persist: persist),
    toggleAuto: () {
      uiToggle('shade-auto', !auto);
      ref.read(ridingSettingsProvider.notifier).setFeature(RidingFeature.autoBrightness, !auto);
    },
  );
}

Widget _slider(_Brightness b, DashTheme p, Color accent) =>
    SizedBox(
      key: const ValueKey('shade-brightness-slider'),
      height: DashTouch.min,
      child: SliderTheme(
        data: SliderThemeData(
          activeTrackColor: accent,
          inactiveTrackColor: p.slate,
          thumbColor: p.bone,
          overlayColor: accent.withValues(alpha: 0.15),
          trackHeight: 8,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 14),
        ),
        child: Slider(
          value: b.level.toDouble(),
          max: 100,
          onChanged: (x) => b.set(x, persist: false),
          onChangeEnd: b.set,
        ),
      ),
    );

class _AutoKey extends StatelessWidget {
  const _AutoKey({required this.auto, required this.width, required this.radius, required this.style, required this.palette, required this.onTap});
  final bool auto;
  final double width;
  final double radius;
  final ShadeStyle style;
  final DashTheme palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return GestureDetector(
      key: const ValueKey('shade-auto'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: DashMotion.fast,
        width: width,
        height: DashTouch.min,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: auto ? p.bone : p.slate, borderRadius: BorderRadius.circular(radius)),
        child: Text('AUTO', style: _label(style, 24, auto ? p.ink : p.bone)),
      ),
    );
  }
}

class _BrightnessRow extends ConsumerWidget {
  const _BrightnessRow({required this.style, required this.palette, required this.accent});
  final ShadeStyle style;
  final DashTheme palette;
  final Color accent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = palette;
    final b = _brightness(ref);
    return Container(
      key: const ValueKey('shade-brightness'),
      height: QuickShade.rowHeight,
      padding: const EdgeInsets.only(left: 20, right: 4),
      decoration: BoxDecoration(color: p.inkLift, borderRadius: BorderRadius.circular(style.radius)),
      child: Row(
        children: [
          SunIcon(color: accent, size: 30),
          const SizedBox(width: 16),
          Text('BRIGHTNESS', style: _label(style, 24, p.bone)),
          const SizedBox(width: 16),
          Expanded(
            child: b.auto
                ? Text(
                    b.caption,
                    key: const ValueKey('shade-brightness-caption'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _label(style, 20, p.ash, weight: FontWeight.w400, spacing: 0.5),
                  )
                : _slider(b, p, accent),
          ),
          SizedBox(
            width: 88,
            child: Text('${b.level}%', key: const ValueKey('shade-brightness-value'), textAlign: TextAlign.right, style: _label(style, 28, p.bone, spacing: 0)),
          ),
          const SizedBox(width: 16),
          _AutoKey(auto: b.auto, width: 120, radius: style.radius, style: style, palette: p, onTap: b.toggleAuto),
        ],
      ),
    );
  }
}

/// One of core's cards into a screen: what it says and what a tap does.
/// The quick shade and the edge panel's column both draw these.
class ShadeCard {
  const ShadeCard({
    required this.id,
    required this.icon,
    required this.title,
    required this.status,
    required this.lit,
    required this.enabled,
    required this.onTap,
    this.onLongPress,
  });
  final String id;
  final Widget icon;
  final String title;
  final String status;

  /// Connected, or an update waiting: marked in the accent, and the status
  /// in full white, so it never rests on colour alone.
  final bool lit;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
}

/// The cards into Wi-Fi, the hotspot (its only way on, so always there),
/// Bluetooth, appearance and Updates, each gated
/// on the ride and the lock (dimmed, and a tap says why and opens nothing),
/// logged, and closing the controls before its screen opens.
List<ShadeCard> shadeCards(WidgetRef ref, {required DashTheme palette, required VoidCallback onClose}) {
  final p = palette;
  final v = ref.watch(vehicleProvider.select((v) => (wifi: v.wifiConnected, hotspot: v.hotspotOn, bt: v.btConnected, locked: v.locked)));
  final riding = ref.watch(ridingLockoutProvider);
  final update = ref.watch(bellProvider);
  final interactive = !riding && !v.locked;

  ShadeCard card(String id, {required Widget icon, required String title, required String status, bool lit = false, required VoidCallback run, VoidCallback? hold}) =>
      ShadeCard(
        id: id,
        icon: icon,
        title: title,
        status: status,
        lit: lit,
        enabled: interactive,
        onTap: () {
          uiTap(id, {'allowed': interactive});
          if (!interactive) {
            ref.read(toastProvider.notifier).show('Available when the scooter is stopped');
            return;
          }
          HapticFeedback.selectionClick();
          onClose();
          run();
        },
        onLongPress: hold == null || !interactive
            ? null
            : () {
                uiLongPress(id);
                hintUsed(ref, Hint.shadeHold);
                onClose();
                hold();
              },
      );

  return [
    // As the strip's Wi-Fi icon: Android's panel, a long press for
    // Settings → Connectivity.
    card('shade-wifi',
        icon: WifiIcon(on: v.wifi),
        title: 'WI-FI',
        status: v.wifi ? 'Connected' : 'Not connected',
        lit: v.wifi,
        run: () => ref.read(appManagerProvider.notifier).openWifiPanel('quick_shade'),
        hold: () => ref.read(settingsScreenOpenProvider.notifier).openAt(SettingsSection.connectivity)),
    // As the strip's hotspot icon: a tap switches it, a long press opens
    // Android's hotspot page.
    card('shade-hotspot',
        icon: HotspotIcon(on: v.hotspot),
        title: 'HOTSPOT',
        status: v.hotspot ? 'On' : 'Off',
        lit: v.hotspot,
        run: () => ref.read(hotspotProvider.notifier).toggle('quick_shade'),
        hold: () => ref.read(hotspotProvider.notifier).openPage()),
    card('shade-bt',
        icon: BluetoothIcon(on: v.bt, size: 26),
        title: 'BLUETOOTH',
        status: v.bt ? 'Connected' : 'Not connected',
        lit: v.bt,
        run: ref.read(btScreenOpenProvider.notifier).open),
    _appearanceCard(ref, p, interactive),
    card('shade-updates',
        icon: BellIcon(badge: update),
        title: 'UPDATES',
        status: update ? 'Update ready' : 'Nothing new',
        lit: update,
        run: ref.read(otaScreenOpenProvider.notifier).open),
  ];
}

/// Settings → Display's appearance switch, one tap at a time: auto, light,
/// dark, auto. The shade stays open, so the rider sees what they got.
ShadeCard _appearanceCard(WidgetRef ref, DashTheme p, bool interactive) {
  final a = ref.watch(appearanceProvider);
  final lightNow = ref.watch(themeProvider.select((t) => t.isLight));
  final only = ref.watch(activeSkinProvider.select((s) => s.onlySide));
  return ShadeCard(
    id: 'shade-appearance',
    icon: AppearanceIcon(appearance: a, color: p.bone),
    title: 'APPEARANCE',
    // A theme made for one side keeps it whatever is chosen here.
    status: only != null
        ? '${only == 'dark' ? 'Dark' : 'Light'} only'
        : a == Appearance.auto
            ? 'Auto · ${lightNow ? 'light' : 'dark'} now'
            : a.label,
    lit: false,
    enabled: interactive,
    onTap: () {
      uiTap('shade-appearance', {'allowed': interactive, 'from': a.name});
      if (!interactive) {
        ref.read(toastProvider.notifier).show('Available when the scooter is stopped');
        return;
      }
      HapticFeedback.selectionClick();
      final next = Appearance.values[(a.index + 1) % Appearance.values.length];
      ref.read(dayNightStylesProvider.notifier).setAppearance(next, source: 'quick_shade');
    },
  );
}

/// Sun for light, crescent for dark, a half-lit disc for auto.
class AppearanceIcon extends StatelessWidget {
  const AppearanceIcon({super.key, required this.appearance, required this.color, this.size = 26});
  final Appearance appearance;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => appearance == Appearance.light
      ? SunIcon(color: color, size: size)
      : CustomPaint(size: Size.square(size), painter: _AppearancePainter(appearance, color));
}

class _AppearancePainter extends CustomPainter {
  _AppearancePainter(this.appearance, this.color);
  final Appearance appearance;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width * 0.38;
    final fill = Paint()..color = color;
    if (appearance == Appearance.dark) {
      final moon = Path.combine(
        PathOperation.difference,
        Path()..addOval(Rect.fromCircle(center: c, radius: r)),
        Path()..addOval(Rect.fromCircle(center: c.translate(r * 0.55, -r * 0.35), radius: r * 0.85)),
      );
      canvas.drawPath(moon, fill);
      return;
    }
    canvas.drawCircle(c, r, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4);
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), -1.5708, 3.1416, true, fill);
  }

  @override
  bool shouldRepaint(_AppearancePainter old) => old.appearance != appearance || old.color != color;
}

/// The quick shade's cards and brightness as a column beside the edge
/// panel's round keys, at a stop (`HostChoices.shade` with the right edge).
/// Wi-Fi, Bluetooth and Updates only: Apps is the swipe up and Settings the
/// panel's SET key, where Classic's riders know them. Round glyphs, as the
/// keys beside it; the corners, type and accent are the theme's.
class ShadeEdgeColumn extends ConsumerWidget {
  const ShadeEdgeColumn({super.key, required this.style, required this.compact, required this.onClose});
  final ShadeStyle style;

  /// Under an alert banner: the cards at the touch floor, as the keys.
  final bool compact;
  final VoidCallback onClose;

  static const width = 296.0;
  static const padding = 20.0;
  static const disc = 56.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    final live = ref.watch(accentProvider);
    final accent = style.accent?.of(p, live: live) ?? live;
    // No room for a fourth: the hotspot is the strip's icon here.
    final cards = shadeCards(ref, palette: p, onClose: onClose)
        .where((c) => !const {'shade-hotspot', 'shade-appearance'}.contains(c.id));
    final height = compact ? DashTouch.min : DashTouch.primary;
    final gap = compact ? 8.0 : 12.0;
    return SizedBox(
      key: const ValueKey('ctl-stop'),
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: padding),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final (i, c) in cards.indexed) ...[
              if (i > 0) SizedBox(height: gap),
              _EdgeCard(card: c, height: height, style: style, palette: p, accent: accent),
            ],
            SizedBox(height: compact ? 16 : 20),
            _EdgeBrightness(style: style, palette: p, accent: accent),
          ],
        ),
      ),
    );
  }
}

class _EdgeCard extends StatelessWidget {
  const _EdgeCard({required this.card, required this.height, required this.style, required this.palette, required this.accent});
  final ShadeCard card;
  final double height;
  final ShadeStyle style;
  final DashTheme palette;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final c = card;
    return GestureDetector(
      key: ValueKey(c.id),
      behavior: HitTestBehavior.opaque,
      onTap: c.onTap,
      onLongPress: c.onLongPress,
      child: AnimatedOpacity(
        opacity: c.enabled ? 1 : 0.35,
        duration: DashMotion.fast,
        child: Container(
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(style.radius),
            border: Border.all(color: p.slate, width: 1.5),
          ),
          child: Row(
            children: [
              Container(
                width: ShadeEdgeColumn.disc,
                height: ShadeEdgeColumn.disc,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: p.slate.withValues(alpha: 0.6),
                  border: c.lit ? Border.all(color: accent, width: 3) : null,
                ),
                child: c.icon,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.title, maxLines: 1, softWrap: false, overflow: TextOverflow.fade, style: _label(style, 22, p.bone, spacing: 1.5)),
                    const SizedBox(height: 2),
                    Text(c.status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _label(style, 20, c.lit ? p.bone : p.ash, weight: FontWeight.w400, spacing: 0)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Brightness in the edge column: the word and the level beside AUTO, then
/// the slider, or Settings' caption while auto brightness holds the level.
class _EdgeBrightness extends ConsumerWidget {
  const _EdgeBrightness({required this.style, required this.palette, required this.accent});
  final ShadeStyle style;
  final DashTheme palette;
  final Color accent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = palette;
    final b = _brightness(ref);
    return Column(
      key: const ValueKey('shade-brightness'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: DashTouch.min,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('BRIGHTNESS', maxLines: 1, softWrap: false, overflow: TextOverflow.fade, style: _label(style, 20, p.ash, spacing: 1)),
                    Text('${b.level}%', key: const ValueKey('shade-brightness-value'), style: _label(style, 28, p.bone, spacing: 0)),
                  ],
                ),
              ),
              // Round, as the keys beside it.
              _AutoKey(auto: b.auto, width: 104, radius: DashTouch.min / 2, style: style, palette: p, onTap: b.toggleAuto),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: DashTouch.min,
          child: b.auto
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    b.caption,
                    key: const ValueKey('shade-brightness-caption'),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: _label(style, 20, p.ash, weight: FontWeight.w400, spacing: 0),
                  ),
                )
              : _slider(b, p, accent),
        ),
      ],
    );
  }
}
