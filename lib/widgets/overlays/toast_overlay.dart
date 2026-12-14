import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/mock_provider.dart';
import '../../state/active_theme.dart';
import '../../state/crash_recovery.dart';
import '../../state/error_state.dart';
import '../../state/firmware_state.dart';
import '../../state/greeting_state.dart';
import '../../state/low_memory.dart';
import '../../state/memory_guard.dart';
import '../../state/overlay_state.dart';
import '../../state/safety_screen.dart';
import '../../state/screen_state.dart';
import '../../state/theme_state.dart';
import '../../state/toast_state.dart';
import '../../state/touch_watch.dart';
import '../../themes/engine/theme_api.dart' show ChromeStyle, TelltaleAnchor;
import 'alert_overlay.dart';
import '../status_bar/status_bar.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../theme/tokens.dart';

/// Where a message (a toast, the touch notice, the memory notice) shows.
/// On the dashboard and the charging screen it takes the clock's place in
/// the status strip, in Settings and the other menus the toolbar's title:
/// it never covers what a theme or a page draws, and a theme has nothing
/// to decide for it. On the lock screen it takes the "Enter passcode"
/// heading's place over the keypad. Where none of these is up (a
/// full-screen cover such as the error screen) it is a pill of its own.
enum MessageSpot { strip, toolbar, lock, lane }

final messageSpotProvider = Provider<MessageSpot>((ref) {
  final screen = ref.watch(screenStateProvider);
  final covered = ref.watch(crashRecoveryProvider.select((c) => c.safeMode)) ||
      (ref.watch(appErrorProvider) != null && !ref.watch(errorMinimizedProvider)) ||
      ref.watch(firmwareProvider.select((f) => f.installing)) ||
      ref.watch(safetyScreenProvider.select((s) => s.screen != null)) ||
      ref.watch(serviceModeOpenProvider);
  if (covered) return MessageSpot.lane;
  if (screen == ScreenState.locked) return MessageSpot.lock;
  if (!const {ScreenState.parked, ScreenState.ready, ScreenState.riding, ScreenState.charging}.contains(screen)) return MessageSpot.lane;
  if (ref.watch(overlayToolbarVisibleProvider)) return MessageSpot.toolbar;
  // Tell-tales in the clock's place keep it: the message goes under the strip.
  if (ref.watch(activeSkinProvider.select((t) => t.host.telltales)) == TelltaleAnchor.inStatus) return MessageSpot.lane;
  return MessageSpot.strip;
});

/// The one message shown: while touches are not getting through, that
/// (a tap could not land anyway, and toasts come from taps); then a
/// restart for memory about to happen; then the toast.
final shownMessageProvider = Provider<ToastData?>((ref) {
  ref.listen(touchHintProvider, (_, h) {
    if (h != null) ref.read(touchWatchProvider.notifier).noteHinted(h.where);
  });
  final loss = ref.watch(touchWatchProvider);
  if (loss != null) {
    final hint = ref.watch(touchHintProvider);
    return ToastData(id: ToastOverlay.touchLostId, message: hint?.message ?? ToastOverlay.touchLostMessage(loss), type: ToastType.warning, duration: Duration.zero);
  }
  // The guard runs on the head unit only (`main.dart`).
  final notice = useAidlVehicle ? ref.watch(memoryGuardProvider) : null;
  if (notice != null) {
    return ToastData(id: ToastOverlay.memoryId, message: 'Restarting in ${notice.secondsLeft} s', detail: ToastOverlay.memoryRestartDetail, type: ToastType.warning, duration: Duration.zero);
  }
  // The idle lock's countdown outranks every toast, which waits for it; the
  // side-stand hint outranks news, not a warning or an error.
  final left = ref.watch(idleLockInProvider);
  ref.listen(idleLockInProvider, (_, l) => ref.read(toastProvider.notifier).hold(l != null), fireImmediately: true);
  if (left != null) {
    return ToastData(
      id: ToastOverlay.idleLockId,
      message: left > 0 ? 'Locking in $left s' : 'Locking now',
      detail: ToastOverlay.idleLockDetail,
      type: ToastType.warning,
      duration: Duration.zero,
    );
  }
  final toast = ref.watch(toastProvider);
  if (toast != null && (toast.type == ToastType.warning || toast.type == ToastType.error)) return toast;
  // Memory running out: which app has it, and where to close it.
  final low = ref.watch(lowMemoryProvider);
  if (low != null && (low.culprit != null || low.critical)) {
    return ToastData(
      id: ToastOverlay.memoryLowId,
      message: 'Memory low',
      detail: low.culprit != null ? '${low.culpritUses}. Close it in Apps' : low.freeText,
      type: ToastType.warning,
      duration: Duration.zero,
    );
  }
  if (ref.watch(standUpHintProvider)) {
    return const ToastData(
      id: ToastOverlay.standUpId,
      message: 'Not locked',
      detail: ToastOverlay.standUpDetail,
      type: ToastType.info,
      duration: Duration.zero,
    );
  }
  if (toast != null) return toast;
  // The welcome after an unlock, in the strip like any message: it no longer
  // lies over what a theme draws. Anything else that has to be said first
  // takes its place.
  final greeting = ref.watch(greetingProvider);
  if (greeting != null) {
    return ToastData(id: ToastOverlay.greetingId, message: greeting, type: ToastType.info, duration: Duration.zero);
  }
  return null;
});

/// The idle lock's countdown in seconds (`VehicleNotifier.idleLockIn`).
final idleLockInProvider = Provider<int?>((ref) => _follow(ref, ref.watch(vehicleProvider.notifier).idleLockIn));

/// "Not locked": the stand is up where a lock would have come (`standUpHint`).
final standUpHintProvider = Provider<bool>((ref) => _follow(ref, ref.watch(vehicleProvider.notifier).standUpHint));

T _follow<T>(Ref ref, ValueNotifier<T> n) {
  void changed() => ref.invalidateSelf();
  n.addListener(changed);
  ref.onDispose(() => n.removeListener(changed));
  return n.value;
}

/// The message as a pill, where no strip, toolbar or lock heading is up to
/// carry it ([MessageSpot.lane]). Never blocks touch.
class ToastOverlay extends ConsumerWidget {
  const ToastOverlay({super.key});

  /// Above the bottom edge, over the error screen and the others with no strip.
  static const top = 636.0;

  /// Below the menu toolbar or the strip (and a banner under it).
  static const underToolbar = 12.0;

  static const touchLostId = -1;
  static const memoryId = -2;
  static const idleLockId = -3;
  static const idleLockDetail = 'Touch to stay unlocked';
  static const standUpDetail = 'Lower the side stand to lock';
  static const memoryRestartDetail = 'To free memory. Touch to wait';
  static const standUpId = -4;
  static const greetingId = -5;
  static const memoryLowId = -6;

  static String touchLostMessage(TouchLoss loss) => switch (loss) {
        TouchLoss.screenGone => 'The touchscreen stopped working',
        TouchLoss.notReachingDashboard || TouchLoss.notReachingApp => "Touches aren't reaching the dashboard",
      };

  /// The key a test finds a message by: the notices keep their own.
  static Key keyFor(ToastData m) => ValueKey(switch (m.id) {
        touchLostId => 'touch-lost',
        memoryId => 'memory-restart',
        idleLockId => 'idle-lock-warning',
        standUpId => 'stand-up-hint',
        greetingId => 'greeting',
        memoryLowId => 'memory-low',
        _ => 'toast',
      });

  static IconData iconFor(ToastType type) => switch (type) {
        ToastType.info => Icons.info_outline_rounded,
        ToastType.success => Icons.check_circle_outline_rounded,
        ToastType.warning => Icons.warning_amber_rounded,
        ToastType.error => Icons.error_outline_rounded,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spot = ref.watch(messageSpotProvider);
    final toast = spot == MessageSpot.lane ? ref.watch(shownMessageProvider) : null;
    final under = ref.watch(activeSkinProvider.select((t) => t.host.telltales)) == TelltaleAnchor.inStatus &&
        const {ScreenState.parked, ScreenState.ready, ScreenState.riding, ScreenState.charging}.contains(ref.watch(screenStateProvider));
    final top = under ? StatusBar.height + ref.watch(alertBannerShiftProvider) + underToolbar : ToastOverlay.top;
    return Positioned(
      left: 0,
      width: 1280,
      top: 0,
      bottom: 0,
      child: IgnorePointer(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: EdgeInsets.only(top: top),
            child: AnimatedSwitcher(
              duration: DashMotion.fast,
              reverseDuration: DashMotion.fast,
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0, 0.5), end: Offset.zero).animate(anim),
                  child: child,
                ),
              ),
              child: toast == null
                  ? const SizedBox.shrink()
                  : KeyedSubtree(key: ValueKey(toast.id), child: ToastPill(key: keyFor(toast), toast: toast)),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a message stands in for (the strip's clock, a menu's title, the
/// lock heading) while it shows: faded out under the capsule as it opens
/// (100 ms), back in as it closes (DashMotion.normal). Instant with
/// the platform's animations off.
class MessageAway extends StatelessWidget {
  const MessageAway({super.key, required this.away, required this.child});

  final bool away;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // Out at once, before the capsule widens past it; back only once the
    // capsule has narrowed to it again.
    final back = MessageCapsule.close + DashMotion.normal;
    return AnimatedOpacity(
      duration: still ? Duration.zero : (away ? DashMotion.quick : back),
      curve: away ? Curves.easeIn : Interval(MessageCapsule.close.inMilliseconds / back.inMilliseconds, 1, curve: Curves.easeOutCubic),
      opacity: away ? 0 : 1,
      child: child,
    );
  }
}

/// Which way a capsule that needs two lines may grow past its one-line
/// height; null: it never does, and the end is cut instead.
enum CapsuleGrowth { down, up }

/// A message as a capsule in a strip's middle (the status strip, a menu's
/// toolbar, the lock heading). It opens sideways from the middle to the
/// message's width (DashMotion.normal, easeOutCubic), the icon and then the
/// words fading in as it reaches it, and closes the same way back
/// (200 ms, easeIn); a message replacing a message changes the width
/// without closing. A message alone: one line at [size], smaller to [floor],
/// and only past that (strings are kept short,
/// `test/widgets/toast_strings_test.dart`) on two lines growing [growth], or
/// cut. A headline with a detail: both on one line, the detail quieter,
/// when that fits at [size]; otherwise a card growing [growth], the headline
/// over the detail from the left, the capsule's height following its width;
/// where it may not grow the detail is cut, never the headline. Its ground: the palette's lift
/// for news, the warning or critical colour at 18 % for those, with a 1 px
/// edge in the same hue. Instant with the platform's animations off.
class MessageCapsule extends ConsumerStatefulWidget {
  const MessageCapsule({super.key, required this.message, required this.size, required this.floor, required this.height, this.growth, this.from = 0});

  /// The width it opens from and closes to: what it stands in for (the
  /// strip's clock), so nothing of that shows past its edge.

  final ToastData? message;
  final double size;
  final double floor;

  /// The one-line height; the corners are half of it.
  final double height;
  final CapsuleGrowth? growth;
  final double from;

  /// Clear of what stands beside it (the strip's groups) on either side.
  static const clearance = 24.0;
  static const iconGap = 8.0;

  /// Between a headline and its detail on one line.
  static const detailGap = 12.0;

  /// The card: above and below its words, and between its two parts.
  static const cardPadV = 10.0;
  static const cardLineGap = 2.0;
  static const close = Duration(milliseconds: 200);

  /// Inside the capsule, left and right of what it says.
  static double paddingFor(double height) => (height * 0.42).roundToDouble();

  /// The width the words of a message have on one line, in a slot [slot]
  /// wide, with an icon at [floor].
  static double textRoom(double slot, {required double height, required double floor, bool icon = true}) =>
      slot - 2 * clearance - 2 * paddingFor(height) - (icon ? floor + iconGap : 0);

  /// In the theme's chrome family (`HostChoices.chrome`), in the message's
  /// own case, as the pill.
  static TextStyle textStyle(double size, Color color, ChromeStyle chrome) => chrome.text(DashText.value(size, color: color), bold: false);

  @override
  ConsumerState<MessageCapsule> createState() => _MessageCapsuleState();
}

class _MessageCapsuleState extends ConsumerState<MessageCapsule> {
  /// Kept while the capsule closes, when no message is given any more.
  ToastData? _last;

  /// From no message to one, until that opening is done.
  bool _opening = false;
  bool _closed = true;
  static final _openFor = DashMotion.quick + DashMotion.normal;

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    if (message != null && (_last == null || _closed)) _opening = true;
    _closed = message == null;
    if (message != null) _last = message;
    final shown = _last;
    final theme = ref.watch(uiThemeProvider);
    final chrome = ref.watch(activeSkinProvider.select((t) => t.host.chrome));
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (shown == null) return const SizedBox.shrink();
    final mark = switch (shown.type) {
      ToastType.warning => theme.warning,
      ToastType.error => theme.critical,
      _ => null,
    };
    final inherited = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    final h = widget.height;
    final pad = MessageCapsule.paddingFor(h);
    final icon = mark == null ? 0.0 : widget.floor + MessageCapsule.iconGap;
    final detail = shown.detail;
    final base = inherited.merge(MessageCapsule.textStyle(widget.size, theme.bone, chrome));
    TextStyle at(double size, Color color) => base.copyWith(fontSize: size, color: color);
    // A two-part message: its headline (the state) in the mark's colour, the
    // detail (what to do) quieter beside it, or under it as a card.
    final headColor = detail == null ? theme.bone : mark ?? theme.bone;
    final detailColor = theme.ash;

    TextPainter painter(InlineSpan text, {int? lines}) => TextPainter(
          text: text,
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: lines,
          textWidthBasis: TextWidthBasis.longestLine,
        );

    return LayoutBuilder(builder: (context, c) {
      final room = c.maxWidth - 2 * MessageCapsule.clearance - 2 * pad - icon;
      final room0 = room < 0 ? 0.0 : room;
      var size = widget.size;
      var lines = 1;
      var wide = 0.0;
      var tall = h;
      var shape = _Shape.line;
      if (detail == null) {
        final natural = (painter(TextSpan(text: shown.message, style: at(size, headColor)))..layout()).width;
        wide = natural;
        if (natural > room0) {
          // A hair under the exact fit, so rounding never cuts the last letter.
          final fit = widget.size * room0 / natural * 0.98;
          size = fit < widget.floor ? widget.floor : fit;
          final span = TextSpan(text: shown.message, style: at(size, headColor));
          wide = (painter(span)..layout()).width;
          if (wide > room0 && widget.growth != null) {
            lines = 2;
            size = widget.floor;
            // Two even lines: the narrowest width that still holds it.
            final two = TextSpan(text: shown.message, style: at(size, headColor));
            final whole = (painter(two)..layout()).width;
            var w = whole / 2 * 1.05;
            while (w < room0 && (painter(two, lines: 2)..layout(maxWidth: w)).didExceedMaxLines) {
              w *= 1.05;
            }
            wide = (painter(two, lines: 2)..layout(maxWidth: w < room0 ? w : room0)).width;
            tall = (2 * size * 1.05 + 12).ceilToDouble();
          } else if (wide > room0) {
            wide = room0;
          }
        }
      } else {
        final headW = (painter(TextSpan(text: shown.message, style: at(size, headColor)))..layout()).width;
        final detailW = (painter(TextSpan(text: detail, style: at(size, detailColor)))..layout()).width;
        final inLine = headW + MessageCapsule.detailGap + detailW;
        if (inLine <= room0 || widget.growth == null) {
          // One line; where it may not grow (a banner under it) the detail
          // gives way, never the headline.
          shape = _Shape.compact;
          wide = inLine <= room0 ? inLine : room0;
        } else {
          // The card: headline, then the detail on up to two lines, both
          // from the left, at the floor or the message's size if larger.
          shape = _Shape.card;
          final dSize = widget.floor;
          final d = painter(TextSpan(text: detail, style: at(dSize, detailColor)), lines: 2)..layout(maxWidth: room0);
          final head = painter(TextSpan(text: shown.message, style: at(size, headColor)))..layout(maxWidth: room0);
          wide = headW > d.width ? headW : d.width;
          if (wide > room0) wide = room0;
          tall = (head.height + MessageCapsule.cardLineGap + d.height + 2 * MessageCapsule.cardPadV).ceilToDouble();
          if (tall < h) tall = h;
        }
      }
      final full = (wide + icon + 2 * pad + 1).ceilToDouble();
      final edge = mark ?? theme.slate;
      final fill = mark?.withValues(alpha: 0.18) ?? theme.inkLift;
      final head = Text(
        shown.message,
        key: const ValueKey('toast-text'),
        maxLines: shape == _Shape.line ? lines : 1,
        overflow: TextOverflow.ellipsis,
        softWrap: shape == _Shape.line && lines == 2,
        textAlign: shape == _Shape.card ? TextAlign.left : TextAlign.center,
        textWidthBasis: TextWidthBasis.longestLine,
        style: at(size, headColor).copyWith(height: lines == 2 ? 1.05 : null),
      );
      final Widget words = switch (shape) {
        _Shape.line => head,
        _Shape.compact => Row(mainAxisSize: MainAxisSize.min, children: [
            head,
            const SizedBox(width: MessageCapsule.detailGap),
            Flexible(
              child: Text(detail!, key: const ValueKey('toast-detail'), maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: at(size, detailColor)),
            ),
          ]),
        _Shape.card => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            head,
            const SizedBox(height: MessageCapsule.cardLineGap),
            Text(detail!, key: const ValueKey('toast-detail'), maxLines: 2, overflow: TextOverflow.ellipsis, style: at(widget.floor, detailColor)),
          ]),
      };
      final radius = BorderRadius.circular(h / 2);
      // The card grows from the line's height as the capsule widens to it,
      // one shape changing, as the island on a phone does.
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: h, end: message == null ? h : tall),
        duration: still ? Duration.zero : DashMotion.normal,
        curve: Curves.easeOutCubic,
        builder: (context, t, _) => TweenAnimationBuilder<double>(
        tween: Tween(begin: widget.from, end: message == null ? widget.from : full),
        // Opening: held at [from] while what it stands in for fades out,
        // then wide. Closing: narrowed to [from], then gone.
        duration: still ? Duration.zero : (message == null ? MessageCapsule.close : _opening ? _openFor : DashMotion.normal),
        curve: message == null
            ? Curves.easeIn
            : _opening
                ? Interval(DashMotion.quick.inMilliseconds / _openFor.inMilliseconds, 1, curve: Curves.easeOutCubic)
                : Curves.easeOutCubic,
        onEnd: () => _opening = false,
        builder: (context, w, _) {
          if (w < 1 || (message == null && w <= widget.from + 0.5)) return const SizedBox.shrink();
          // The icon, then the words, fade in once the capsule holds them
          // whole, never cut by its edge, and out first as it closes.
          final inner = full - 2 * pad;
          final iconOpacity = ((w - inner + pad / 2) / pad).clamp(0.0, 1.0);
          final textOpacity = ((w - inner) / pad).clamp(0.0, 1.0);
          return IgnorePointer(
              child: SizedBox(
                width: w,
                height: h,
                child: OverflowBox(
                  minHeight: t,
                  maxHeight: t,
                  alignment: widget.growth == CapsuleGrowth.up ? Alignment.bottomCenter : Alignment.topCenter,
                  child: Container(
                    key: ToastOverlay.keyFor(shown),
                    width: w,
                    height: t,
                    decoration: BoxDecoration(color: fill, border: Border.all(color: edge, width: 1), borderRadius: radius),
                    child: ClipRRect(
                      borderRadius: radius,
                      child: OverflowBox(
                        minWidth: full,
                        maxWidth: full,
                        minHeight: tall,
                        maxHeight: tall,
                        alignment: widget.growth == CapsuleGrowth.up ? Alignment.bottomCenter : Alignment.topCenter,
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: pad, vertical: shape == _Shape.card ? MessageCapsule.cardPadV : 0),
                          child: Row(
                            mainAxisAlignment: shape == _Shape.card ? MainAxisAlignment.start : MainAxisAlignment.center,
                            crossAxisAlignment: shape == _Shape.card ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                            children: [
                              if (mark != null) ...[
                                Padding(
                                  // Level with the headline's first line.
                                  padding: EdgeInsets.only(top: shape == _Shape.card ? ((size * 1.2 - widget.floor) / 2).clamp(0, 99).toDouble() : 0),
                                  child: Opacity(opacity: iconOpacity, child: Icon(ToastOverlay.iconFor(shown.type), size: widget.floor, color: mark)),
                                ),
                                const SizedBox(width: MessageCapsule.iconGap),
                              ],
                              Flexible(child: Opacity(opacity: textOpacity, child: words)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
        },
      ),
      );
    });
  }
}

/// A message on one line ([line]), its headline and detail on one line
/// ([compact]), or the two as a card ([card]).
enum _Shape { line, compact, card }

class ToastPill extends ConsumerWidget {
  const ToastPill({super.key, required this.toast});
  final ToastData toast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = toast.type.color;
    final chrome = ref.watch(activeSkinProvider.select((t) => t.host.chrome));
    // A long message wraps; it is never cut (2026-12-01: "Light style:
    // Glacier Light. Auto brings..." ran out of the pill unread).
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 600, minHeight: 52),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(DashRadius.button),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: DashColors.inkLift.withValues(alpha: DashScrim.glass),
            border: Border.all(color: DashColors.slate, width: 1),
            borderRadius: BorderRadius.circular(DashRadius.button),
          ),
          child: IntrinsicHeight(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 4, color: color),
                const SizedBox(width: 16),
                Icon(ToastOverlay.iconFor(toast.type), size: 26, color: color),
                const SizedBox(width: 12),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      widthFactor: 1,
                      child: toast.detail == null
                          ? Text(
                              toast.message,
                              key: const ValueKey('toast-text'),
                              // Read on the move: the riding floor, everywhere.
                              style: chrome.text(DashText.caption(DashType.ridingValue, color: DashColors.bone), bold: false),
                            )
                          : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(toast.message,
                                  key: const ValueKey('toast-text'),
                                  style: chrome.text(DashText.caption(DashType.ridingValue, color: color), bold: false)),
                              Text(toast.detail!,
                                  key: const ValueKey('toast-detail'),
                                  style: chrome.text(DashText.caption(DashType.ridingValue, color: DashColors.ash), bold: false)),
                            ]),
                    ),
                  ),
                ),
                const SizedBox(width: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
