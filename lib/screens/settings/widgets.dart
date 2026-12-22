import 'dart:math' as math;
import 'dart:async';

import '../../state/qr_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/format_settings.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../theme/tokens.dart';
import '../../services/analytics_logger.dart';
import 'settings_look.dart';
import '../../theme/modal.dart';

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final s = SettingsLook.of(context);
    final label = Text(text.toUpperCase(), style: s.label(DashText.caption(20, color: s.headerColor).copyWith(letterSpacing: 1.2), 24, spacing: 3));
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, top: 12),
      child: s.slanted
          ? Row(
              children: [
                SizedBox(width: 18, height: 12, child: SettingsMark(color: s.accentColor, slanted: true)),
                const SizedBox(width: 10),
                label,
              ],
            )
          : label,
    );
  }
}

class SettingsDivider extends StatelessWidget {
  const SettingsDivider({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Divider(color: DashColors.slate, height: 1, thickness: 1),
      );
}

/// 52x30 pill toggle with haptics; replaces Material's Switch for a
/// consistent look across settings.
class DashSwitch extends StatelessWidget {
  const DashSwitch({super.key, required this.value, required this.onChanged, this.enabled = true});
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final active = enabled && onChanged != null;
    final s = SettingsLook.of(context);
    final radius = s.radius;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: active
          ? () {
              HapticFeedback.lightImpact();
              onChanged!(!value);
            }
          : null,
      child: Opacity(
        opacity: active ? 1 : 0.4,
        child: AnimatedContainer(
          duration: DashMotion.fast,
          width: 52,
          height: 30,
          padding: const EdgeInsets.all(1.5),
          // The edge is what shows an off switch: a slate track alone is
          // 1.4:1 on the page, so only the grey thumb said it was there.
          decoration: BoxDecoration(
            color: value ? s.accentColor : DashColors.slate,
            border: Border.all(color: value ? s.accentColor : DashColors.ash, width: 1.5),
            borderRadius: BorderRadius.circular(radius ?? DashRadius.button),
          ),
          child: AnimatedAlign(
            duration: DashMotion.fast,
            curve: Curves.easeOut,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: radius == null ? BoxShape.circle : BoxShape.rectangle,
                borderRadius: radius == null ? null : BorderRadius.circular(radius * 0.75),
                color: value ? DashColors.ink : DashColors.ash,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ToggleRow extends StatelessWidget {
  const ToggleRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.caption,
  });
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final active = enabled && onChanged != null;
    void changed(bool on) {
      uiToggle(label, on);
      onChanged!(on);
    }
    // Only the switch end of the row is the target. The whole row used to
    // be, and on a scooter a finger scrolling the list switched Motor
    // cut-off and Adaptive Power Boost on within 0.3 s.
    return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: DashTouch.control),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: caption != null ? 10 : 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: DashText.caption(22, color: DashColors.bone)),
                    // In full: a consent (the bus log's) cut at two lines
                    // hid the part that mattered.
                    if (caption != null) ...[
                      const SizedBox(height: 4),
                      Text(caption!, style: DashText.caption(20)),
                    ],
                  ],
                ),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: active
                  ? () {
                      HapticFeedback.lightImpact();
                      changed(!value);
                    }
                  : null,
              child: SizedBox(
                width: 84,
                height: DashTouch.control,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: IgnorePointer(
                    child: DashSwitch(value: value, onChanged: onChanged == null ? null : changed, enabled: enabled),
                  ),
                ),
              ),
            ),
          ],
        ),
    );
  }
}

class SliderRow extends StatelessWidget {
  const SliderRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    this.min = 0,
    this.max = 100,
    this.display,
    this.divisions,
    this.step = 1,
    this.limit,
  });

  /// The highest value allowed now, below [max]: the track keeps its full
  /// length, the part past it is drawn as out of reach and the value stops
  /// there.
  final double? limit;

  double get _top => limit == null ? max : limit!.clamp(min, max).toDouble();

  /// What one tap on − or + moves the value by. The track gets close; the
  /// buttons land on the number (it once took 18 drags to set a limit of 60).
  final double step;
  final String label;
  final double value;
  final double min;
  final double max;
  final String? display;
  final int? divisions;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  /// A press of + or − moves at least one division: on the chime (7 steps
  /// of the scooter's scale) one percent rounded back to the same step, and
  /// only dragging worked (owner, 2026-12-07).
  double get _buttonStep {
    final d = divisions;
    return d == null || d <= 0 ? step : math.max(step, (_top - min) / d);
  }

  Widget _stepButton(SettingsStyle s, IconData icon, double by) {
    final next = (value + by).clamp(min, _top).toDouble();
    final live = onChanged != null && next != value.clamp(min, _top);
    return GestureDetector(
      key: ValueKey('slider-${by < 0 ? 'minus' : 'plus'}-$label'),
      behavior: HitTestBehavior.opaque,
      onTap: !live
          ? null
          : () {
              HapticFeedback.lightImpact();
              onChanged!(next);
              onChangeEnd?.call(next);
            },
      child: SizedBox(
        width: DashTouch.min,
        height: DashTouch.min,
        // The touch box is twice the circle. Centred in it, the circle
        // stood 20 px inside the label and the value above it.
        child: Align(
          alignment: by < 0 ? Alignment.centerLeft : Alignment.centerRight,
          child: Container(
            width: 40,
            height: 40,
            decoration: s.radius == null
                ? BoxDecoration(color: DashColors.slate, shape: BoxShape.circle)
                : BoxDecoration(color: DashColors.slate, borderRadius: BorderRadius.circular(s.radius!)),
            child: Icon(icon, size: 24, color: live ? DashColors.bone : DashColors.ash),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = SettingsLook.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Wraps in a narrow card (the charge limit's) rather than overflow.
              Flexible(child: Text(label, style: DashText.caption(22, color: DashColors.bone))),
              const SizedBox(width: 12),
              Text(display ?? '${value.round()}', style: DashText.value(20)),
            ],
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: DashTouch.min,
            child: Row(
              children: [
                _stepButton(s, Icons.remove_rounded, -_buttonStep),
                Expanded(
                  child: SliderTheme(
                    data: SliderThemeData(
                      activeTrackColor: s.accentColor,
                      inactiveTrackColor: DashColors.ash,
                      thumbColor: DashColors.bone,
                      overlayColor: DashColors.bone.withValues(alpha: 0.13),
                      trackHeight: 6,
                      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 14),
                      trackShape: _top < max ? _LimitTrackShape((_top - min) / (max - min), DashColors.ink, DashColors.slate, DashColors.ash) : null,
                    ),
                    child: Slider(
                      value: value.clamp(min, max),
                      min: min,
                      max: max,
                      divisions: divisions,
                      // A touch on the track does not move the value; a drag
                      // moves it from where it is. On a scooter a speed
                      // limit went 58 to 105 on one touch beside the + button,
                      // and brightness 79 to 90 the same way.
                      allowedInteraction: SliderInteraction.slideOnly,
                      onChanged: onChanged == null || limit == null ? onChanged : (v) => onChanged!(v.clamp(min, _top).toDouble()),
                      onChangeEnd: onChangeEnd == null || limit == null ? onChangeEnd : (v) => onChangeEnd!(v.clamp(min, _top).toDouble()),
                    ),
                  ),
                ),
                _stepButton(s, Icons.add_rounded, _buttonStep),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Past [fraction] of the track: a thin line in place of the track, so the
/// part out of reach reads as such and the thumb has nowhere to go there.
class _LimitTrackShape extends RoundedRectSliderTrackShape {
  const _LimitTrackShape(this.fraction, this.ground, this.line, this.stop);

  final double fraction;
  final Color ground;
  final Color line;
  final Color stop;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(context, offset,
        parentBox: parentBox,
        sliderTheme: sliderTheme,
        enableAnimation: enableAnimation,
        textDirection: textDirection,
        thumbCenter: thumbCenter,
        secondaryOffset: secondaryOffset,
        isDiscrete: isDiscrete,
        isEnabled: isEnabled,
        additionalActiveTrackHeight: additionalActiveTrackHeight);
    final track = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme, isEnabled: isEnabled, isDiscrete: isDiscrete);
    final x = track.left + track.width * fraction.clamp(0.0, 1.0);
    final canvas = context.canvas;
    canvas.drawRect(Rect.fromLTRB(x + 16, track.top - 4, track.right + 4, track.bottom + 4), Paint()..color = ground);
    canvas.drawLine(Offset(x + 16, track.center.dy), Offset(track.right, track.center.dy), Paint()
      ..color = line
      ..strokeWidth = 2);
    canvas.drawLine(Offset(x + 14, track.top - 6), Offset(x + 14, track.bottom + 6), Paint()
      ..color = stop
      ..strokeWidth = 3);
  }
}

/// Dropdown stand-in: a row of chips, one active.
class ChipRow<T> extends StatelessWidget {
  const ChipRow({
    super.key,
    required this.options,
    required this.value,
    required this.label,
    required this.onSelected,
  });
  final List<T> options;
  final T value;
  final String Function(T) label;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final s = SettingsLook.of(context);
    final accent = s.accentColor;
    return Wrap(
      spacing: 16,
      runSpacing: 16,
      children: [
        for (final o in options)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.lightImpact();
              onSelected(o);
            },
            child: AnimatedContainer(
              duration: DashMotion.fast,
              height: DashTouch.control,
              constraints: const BoxConstraints(minWidth: DashTouch.min),
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                color: s.filled ? (o == value ? accent : DashColors.inkLift) : (o == value ? accent.withValues(alpha: 0.14) : Colors.transparent),
                border: Border.all(color: o == value ? accent : DashColors.ash, width: 1.5),
                borderRadius: BorderRadius.circular(s.radius ?? DashRadius.chip),
              ),
              child: Center(
                widthFactor: 1,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // The chosen one says so in a shape, not only an edge:
                    // a faint fill and a bone border read as one colour in sun.
                    if (o == value) ...[
                      Icon(Icons.check_rounded, key: const ValueKey('chip-chosen'), size: 22, color: s.filled ? DashColors.ink : (s.fontFamily == null ? DashColors.bone : accent)),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        s.cased(label(o)),
                        style: s.fontFamily == null
                            ? DashText.caption(20, color: o == value ? DashColors.bone : DashColors.ash)
                            : s.label(DashText.caption(20), 22).copyWith(color: o == value ? (s.filled ? DashColors.ink : accent) : DashColors.ash),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    required this.child,
    required this.selected,
    required this.onTap,
    this.width,
    this.height,
    this.background,
  });
  final Widget child;
  final bool selected;
  final VoidCallback onTap;
  final double? width;
  final double? height;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final s = SettingsLook.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: AnimatedContainer(
        duration: DashMotion.fast,
        width: width,
        height: height,
        padding: const EdgeInsets.all(DashSpace.cardPad),
        decoration: BoxDecoration(
          color: background ?? DashColors.inkLift,
          borderRadius: BorderRadius.circular(s.radius ?? DashRadius.card),
          border: Border.all(color: selected ? s.accentColor : DashColors.slate, width: s.filled && selected ? 2.5 : 1.5),
        ),
        child: child,
      ),
    );
  }
}

class KeyValueRow extends StatelessWidget {
  const KeyValueRow(this.label, this.value, {super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: DashTouch.row,
        child: Row(
          children: [
            SizedBox(width: 220, child: Text(label, style: DashText.caption(20), maxLines: 1, overflow: TextOverflow.ellipsis)),
            Expanded(child: Text(value, style: DashText.value(20))),
          ],
        ),
      );
}

/// An identifier (VIN, ICCID) shown as its last four characters. A long
/// press shows the whole value for [revealFor], or hides it again.
class MaskedValueRow extends StatefulWidget {
  const MaskedValueRow(this.label, this.value, {super.key, required this.field});
  final String label;
  final String value;

  /// Names the row in the `ui.reveal` event; the value is never logged.
  final String field;

  static const revealFor = Duration(seconds: 10);

  static String mask(String v) => v.length <= 4 ? v : '•••• ${v.substring(v.length - 4)}';

  @override
  State<MaskedValueRow> createState() => _MaskedValueRowState();
}

class _MaskedValueRowState extends State<MaskedValueRow> {
  bool _revealed = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _toggle() {
    HapticFeedback.mediumImpact();
    _timer?.cancel();
    setState(() => _revealed = !_revealed);
    if (!_revealed) return;
    logEvent('ui', 'reveal', {'field': widget.field});
    _timer = Timer(MaskedValueRow.revealFor, () {
      if (mounted) setState(() => _revealed = false);
    });
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        key: ValueKey('masked-${widget.field}'),
        behavior: HitTestBehavior.opaque,
        onLongPress: _toggle,
        child: SizedBox(
          height: DashTouch.row,
          child: Row(
            children: [
              SizedBox(width: 220, child: Text(widget.label, style: DashText.caption(20), maxLines: 1, overflow: TextOverflow.ellipsis)),
              Text(_revealed ? widget.value : MaskedValueRow.mask(widget.value), style: DashText.value(20)),
              const SizedBox(width: 10),
              Icon(_revealed ? Icons.visibility_rounded : Icons.visibility_off_outlined, size: 20, color: DashColors.ash),
              if (!_revealed) ...[
                const SizedBox(width: 8),
                Text('Hold to show', style: DashText.caption(20, color: DashColors.ash)),
              ],
            ],
          ),
        ),
      );
}

class PrimaryButton extends StatelessWidget {
  const PrimaryButton(this.label, {super.key, required this.onTap, this.color, this.icon});
  final String label;
  final VoidCallback onTap;
  final Color? color;

  /// Leading glyph, for actions that should not read like the others.
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final s = SettingsLook.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Container(
        height: DashTouch.control,
        padding: EdgeInsets.symmetric(horizontal: 28),
        decoration: s.filled
            ? BoxDecoration(
                color: DashColors.inkLift,
                border: Border.all(color: s.accentColor, width: 2),
                borderRadius: BorderRadius.circular(s.radius ?? DashRadius.button),
              )
            : BoxDecoration(color: DashColors.slate, borderRadius: BorderRadius.circular(s.radius ?? DashRadius.button)),
        child: Center(
          widthFactor: 1,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[icon!, const SizedBox(width: 12)],
              Text(s.cased(label), style: s.label(DashText.value(20, color: color ?? DashColors.bone), 22)),
            ],
          ),
        ),
      ),
    );
  }
}

class TextButtonLink extends StatelessWidget {
  const TextButtonLink(this.label, {super.key, required this.onTap, this.color});
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        // A dialog's Cancel: drawn as text, taken as a control.
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: DashTouch.control, minWidth: DashTouch.min),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(widthFactor: 1, heightFactor: 1, child: Text(label, style: DashText.value(20, color: color ?? DashColors.ash))),
          ),
        ),
      );
}

/// Centred card over a dimmed backdrop for disclaimers and confirmations.
class ConfirmCard extends StatelessWidget {
  const ConfirmCard({
    super.key,
    required this.title,
    required this.body,
    required this.primaryLabel,
    required this.onPrimary,
    this.titleColor,
    this.primaryColor,
    this.secondaryLabel,
    this.onSecondary,
    this.onDismiss,
    this.width = 400,
    this.extraLabel,
    this.onExtra,
  });
  final String title;
  final String body;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final Color? titleColor;
  final Color? primaryColor;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  /// What a tap outside the card does. Unset, it is the secondary action
  /// only where that is a plain Cancel; any other secondary does something
  /// (a stray tap once opened the stock dashboard from the firmware card),
  /// so the tap does nothing.
  final VoidCallback? onDismiss;
  final double width;

  /// A third, lesser way on, at the row's left (App info beside Remove).
  final String? extraLabel;
  final VoidCallback? onExtra;

  static const cancelLabel = 'Cancel';

  VoidCallback? get dismiss => onDismiss ?? (secondaryLabel == cancelLabel ? onSecondary : null);

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: dismiss,
      child: ColoredBox(
        color: DashModal.scrim(),
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: Container(
              width: width,
              padding: const EdgeInsets.all(DashSpace.dialogPad),
              decoration: DashModal.card(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: DashText.title(22, color: titleColor ?? DashColors.bone)),
                  const SizedBox(height: 10),
                  Text(body, style: DashText.caption(20, color: DashColors.bone)),
                  const SizedBox(height: 24),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (extraLabel != null) ...[
                            TextButtonLink(extraLabel!, key: const ValueKey('confirm-extra'), onTap: onExtra ?? () {}),
                            const SizedBox(width: 8),
                          ],
                          if (secondaryLabel != null) ...[
                            TextButtonLink(secondaryLabel!, onTap: onSecondary ?? () {}),
                            const SizedBox(width: 8),
                          ],
                          PrimaryButton(primaryLabel, onTap: onPrimary, color: primaryColor ?? DashColors.bone),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String formatTime(TimeOfDay t, {bool use24Hour = true}) => formatTimeOfDay(t, use24Hour: use24Hour);

/// Half-hour steps with +/- controls; the head unit has no system picker.
class TimeStepField extends ConsumerWidget {
  const TimeStepField({super.key, required this.label, required this.value, required this.onChanged});
  final String label;
  final TimeOfDay value;
  final ValueChanged<TimeOfDay> onChanged;

  void _step(int minutes) {
    final total = (value.hour * 60 + value.minute + minutes + 1440) % 1440;
    onChanged(TimeOfDay(hour: total ~/ 60, minute: total % 60));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: DashText.caption(20)),
        const SizedBox(height: 6),
        Row(
          children: [
            StepButton(icon: Icons.remove_rounded, onTap: () => _step(-30)),
            SizedBox(
              width: 88,
              child: Text(formatTime(value, use24Hour: ref.watch(use24HourProvider)), style: DashText.value(22), textAlign: TextAlign.center),
            ),
            StepButton(icon: Icons.add_rounded, onTap: () => _step(30)),
          ],
        ),
      ],
    );
  }
}

class StepButton extends StatelessWidget {
  const StepButton({super.key, required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Container(
          width: DashTouch.min,
          height: DashTouch.min,
          decoration: SettingsLook.of(context).radius == null
              ? BoxDecoration(shape: BoxShape.circle, color: DashColors.slate)
              : BoxDecoration(borderRadius: BorderRadius.circular(SettingsLook.of(context).radius!), color: DashColors.slate),
          child: Icon(icon, size: 26, color: DashColors.bone),
        ),
      );
}

/// Back control for sub-screens: a 36px arrow on a faint disc so it reads
/// as a button at a glance, inside the 56px touch floor. Disabled while an
/// operation must not be interrupted (an OTA install).
class BackArrow extends StatelessWidget {
  const BackArrow({
    super.key,
    required this.onTap,
    this.size = DashTouch.min,
    this.width,
    this.iconSize = 36,
    this.discSize,
    this.alignment = Alignment.center,
    this.color,
  });
  final VoidCallback? onTap;

  /// Hit area height; also the width unless [width] is given.
  final double size;
  final double? width;
  final double iconSize;

  /// Disc diameter; defaults to the hit area less a small inset.
  final double? discSize;

  /// Where the disc sits inside the hit area.
  final Alignment alignment;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled
          ? () {
              HapticFeedback.lightImpact();
              onTap!();
            }
          : null,
      child: SizedBox(
        width: width ?? size,
        height: size,
        child: Align(
          alignment: alignment,
          child: Container(
            width: discSize ?? size - 8,
            height: discSize ?? size - 8,
            decoration: BoxDecoration(shape: BoxShape.circle, color: DashColors.slate.withValues(alpha: enabled ? 0.6 : 0.3)),
            child: Icon(Icons.arrow_back_rounded, size: iconSize, color: color ?? (enabled ? DashColors.bone : DashColors.ash)),
          ),
        ),
      ),
    );
  }
}

/// "Report Issue", wherever it is offered: opens a QR code the rider scans
/// with a phone to file the issue (`QrCardDialog`). A web address in a
/// message is not something anyone can follow from a scooter.
class ReportIssueButton extends ConsumerWidget {
  const ReportIssueButton({super.key, required this.from});

  static const label = 'Report an issue';

  /// Where it was tapped, for the log.
  final String from;

  @override
  Widget build(BuildContext context, WidgetRef ref) => PrimaryButton(
        label,
        onTap: () => ref.read(qrCardProvider.notifier).reportIssue(from: from),
      );
}

/// One entry of a page's left rail (Settings, Apps), in the theme's style.
class SettingsRailItem extends StatelessWidget {
  const SettingsRailItem({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
    this.icon,
    this.glyph,
    this.badge = false,
    this.badgeKey = 'updates-badge',
  });
  final String label;
  final bool active;
  final VoidCallback onTap;
  final IconData? icon;

  /// Drawn alternative to [icon], given the current label colour.
  final Widget Function(Color color)? glyph;
  final bool badge;
  final String badgeKey;

  @override
  Widget build(BuildContext context) {
    final s = SettingsLook.of(context);
    final on = s.fontFamily == null ? DashColors.bone : s.accentColor;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      // A theme's wider type can need two lines for a long section name
      // ("SAFETY & SECU…" on Cockpit): the row grows rather than cut it.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: DashTouch.row),
        child: Row(
          children: [
            if (s.slanted)
              AnimatedContainer(
                duration: DashMotion.fast,
                width: 10,
                height: active ? 40 : 0,
                margin: const EdgeInsets.only(left: 50),
                child: SettingsMark(color: s.accentColor, slanted: true),
              )
            else
              AnimatedContainer(
                duration: DashMotion.fast,
                width: 4,
                height: active ? 40 : 0,
                margin: const EdgeInsets.only(left: 56),
                decoration: BoxDecoration(color: s.accentColor, borderRadius: BorderRadius.circular(2)),
              ),
            const SizedBox(width: 20),
            if (glyph != null) ...[
              SizedBox(width: 22, child: Center(child: glyph!(active ? on : DashColors.ash))),
              const SizedBox(width: 10),
            ] else if (icon != null) ...[
              Icon(icon, size: 24, color: active ? on : DashColors.ash),
              const SizedBox(width: 10),
            ],
            Flexible(
              child: AnimatedDefaultTextStyle(
                duration: DashMotion.fast,
                style: s.label(DashText.value(20, color: active ? on : DashColors.ash), 24),
                child: Text(s.cased(label), maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            ),
            if (badge) ...[
              const SizedBox(width: 10),
              Container(
                key: ValueKey(badgeKey),
                width: 6,
                height: 6,
                decoration: BoxDecoration(shape: BoxShape.circle, color: DashColors.eco),
              ),
            ],
            const SizedBox(width: 16),
          ],
        ),
      ),
    );
  }
}

/// A row that opens what is under it: for what a rider seldom needs
/// (addresses, version numbers), kept off the page until asked for.
class FoldRow extends StatefulWidget {
  const FoldRow({super.key, required this.label, required this.child, this.id});
  final String label;
  final Widget child;

  /// Names the fold in the `ui.tap` event.
  final String? id;

  @override
  State<FoldRow> createState() => _FoldRowState();
}

class _FoldRowState extends State<FoldRow> {
  var _open = false;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            key: ValueKey('fold-${widget.id ?? widget.label}'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              uiTap('settings-fold', {'fold': widget.id ?? widget.label, 'open': !_open});
              setState(() => _open = !_open);
            },
            child: SizedBox(
              height: DashTouch.control,
              child: Row(
                children: [
                  Expanded(child: Text(widget.label, style: DashText.caption(22, color: DashColors.bone))),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: DashMotion.fast,
                    child: Icon(Icons.expand_more_rounded, size: 28, color: DashColors.ash),
                  ),
                  const SizedBox(width: 16),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: DashMotion.fast,
            curve: DashMotion.valueCurve,
            alignment: Alignment.topLeft,
            child: _open ? widget.child : const SizedBox(width: double.infinity),
          ),
        ],
      );
}
