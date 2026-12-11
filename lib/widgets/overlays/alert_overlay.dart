import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/settings_state.dart';

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../providers/vehicle_commands.dart' show handlebarNoticeId;
import '../../services/analytics_logger.dart';
import '../../state/active_theme.dart';
import '../../state/alert_state.dart';
import '../../state/hints.dart';
import '../../state/scooter_restart.dart';
import '../../state/theme_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../status_bar/status_bar.dart';
import '../../theme/tokens.dart';
import '../../state/overlay_state.dart';
import '../../state/screen_state.dart';
import '../status_bar/overlay_toolbar.dart';

/// Banner under whichever strip is showing (status bar, overlay toolbar,
/// or nothing on the lock screen) for the current alert. Critical alerts
/// stay until the condition clears; warnings can be dismissed; info alerts
/// time out. With several active, a counter shows and the banner cycles.
/// An alert with an action (restart for faults 72 / 75, retry for a failed
/// handlebar unlock) carries its button.
/// The strip above it is never covered, so the turn arrows stay visible.
/// How far full-screen sub-screens and the control panel move down so the
/// banner never covers their headers: the banner height while any alert
/// is visible, otherwise zero.
final alertBannerShiftProvider = Provider<double>(
  (ref) => ref.watch(visibleAlertsProvider.select((a) => a.isNotEmpty))
      ? AlertOverlay.height
      : 0,
);

class AlertOverlay extends ConsumerWidget {
  const AlertOverlay({super.key});

  static const top = StatusBar.height;
  static const height = 88.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(visibleAlertsProvider);
    final index = ref.watch(alertCycleProvider);
    final alert = alerts.isEmpty
        ? null
        : alerts[index.clamp(0, alerts.length - 1)];
    final overlay = ref.watch(overlayToolbarVisibleProvider);
    final bare = ref.watch(
      screenStateProvider.select((s) => s == ScreenState.locked),
    );
    final handlebarAsset = ref.watch(
      activeSkinProvider.select((t) => t.host.floatingAlertHandlebarAsset),
    );
    final inset = handlebarAsset == null ? 0.0 : 80.0;
    return Positioned(
      left: inset,
      right: inset,
      top: overlay
          ? OverlayToolbar.height
          : bare
          ? 0
          : top,
      child: AnimatedSwitcher(
        duration: DashMotion.normal,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, anim) => SlideTransition(
          position: Tween(
            begin: const Offset(0, -1),
            end: Offset.zero,
          ).animate(anim),
          child: FadeTransition(opacity: anim, child: child),
        ),
        child: alert == null
            ? const SizedBox.shrink()
            : _Banner(
                key: ValueKey(alert.kind),
                alert: alert,
                position: index + 1,
                count: alerts.length,
                handlebarAsset: handlebarAsset,
              ),
      ),
    );
  }
}

class _Banner extends ConsumerStatefulWidget {
  const _Banner({
    super.key,
    required this.alert,
    required this.position,
    required this.count,
    required this.handlebarAsset,
  });
  final DashAlert alert;
  final int position;
  final int count;
  final String? handlebarAsset;

  @override
  ConsumerState<_Banner> createState() => _BannerState();
}

class _BannerState extends ConsumerState<_Banner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  );

  @override
  void initState() {
    super.initState();
    if (widget.alert.priority == AlertPriority.critical) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  // Restart goes through the same passcode-and-confirm flow as Settings.
  void _act(AlertAction action) {
    uiTap('alert-action', {
      'action': action.name,
      'kind': widget.alert.kind.name,
    });
    switch (action) {
      case AlertAction.restartScooter:
        ref.read(scooterRestartProvider.notifier).request('alert_banner');
      case AlertAction.retryUnlock:
        ref.read(vehicleProvider.notifier).retryUnlock();
      case AlertAction.ackLowBattery:
        ref.read(vehicleProvider.notifier).ackLowBattery();
      case AlertAction.openBrakeByWire:
        ref.read(brakeByWireFocusProvider.notifier).open();
    }
  }

  @override
  Widget build(BuildContext context) {
    final priority = widget.alert.priority;
    final handlebarAsset = widget.handlebarAsset;
    final floating = handlebarAsset != null;
    final action = widget.alert.action;
    final controlHeight = floating ? DashTouch.min : AlertOverlay.height;
    final critical = priority == AlertPriority.critical;
    final color = switch (priority) {
      AlertPriority.critical => DashColors.critical,
      AlertPriority.warning => DashColors.warning,
      AlertPriority.info => DashColors.bone,
    };
    final cycle = ref.read(alertCycleProvider.notifier);
    final chrome = ref.watch(activeSkinProvider.select((t) => t.host.chrome));
    final isLight = ref.watch(uiThemeProvider.select((p) => p.isLight));

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: widget.count > 1
          ? (d) {
              hintUsed(ref, Hint.alertSwipe);
              (d.primaryVelocity ?? 0) < 0 ? cycle.next() : cycle.previous();
            }
          : null,
      // Pulse the border for critical alerts.
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, child) {
          final a = critical ? 0.4 + 0.6 * _pulse.value : 1.0;
          return Container(
            key: const ValueKey('alert-banner'),
            width: floating ? null : 1280,
            height: AlertOverlay.height,
            padding: floating
                ? const EdgeInsets.only(left: 18, right: 10)
                : null,
            decoration: BoxDecoration(
              color: (floating ? DashColors.inkLift : DashColors.ink)
                  .withValues(alpha: DashScrim.glass),
              borderRadius: floating
                  ? BorderRadius.circular(AlertOverlay.height / 2)
                  : null,
              border: floating
                  ? Border.all(
                      color: critical
                          ? color.withValues(alpha: a)
                          : DashColors.slate,
                      width: 1.5,
                    )
                  : Border(
                      bottom: BorderSide(
                        color: color.withValues(alpha: a),
                        width: 3,
                      ),
                    ),
            ),
            child: child,
          );
        },
        child: Row(
          mainAxisSize: floating ? MainAxisSize.min : MainAxisSize.max,
          children: [
            if (handlebarAsset != null) ...[
              _FloatingAlertIcon(
                alert: widget.alert,
                handlebarAsset: handlebarAsset,
                isLight: isLight,
              ),
              const SizedBox(width: 14),
            ] else ...[
              Container(width: 10, color: color),
              const SizedBox(width: 36),
              Icon(
                switch (priority) {
                  AlertPriority.critical => Icons.warning_rounded,
                  AlertPriority.warning => Icons.error_outline_rounded,
                  AlertPriority.info => Icons.info_outline_rounded,
                },
                color: color,
                size: 40,
              ),
              const SizedBox(width: 28),
            ],
            Flexible(
              fit: floating ? FlexFit.loose : FlexFit.tight,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    chrome.cased(widget.alert.title),
                    key: const ValueKey('alert-title'),
                    style: chrome.text(DashText.title(28, color: color)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (!floating || widget.alert.body.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      widget.alert.body,
                      key: const ValueKey('alert-body'),
                      // Read on the move: the riding floor, and room for the
                      // fault's instruction on a second line (88 = 28 + 2 + 2 x 26).
                      style: chrome.text(
                        DashText.caption(
                          DashType.ridingValue,
                          color: DashColors.bone,
                        ),
                        bold: false,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            if (widget.count > 1) ...[
              // The swipe's visible twin: a tap steps to the next alert.
              GestureDetector(
                key: const ValueKey('alert-counter'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  uiTap('alert-counter', {'kind': widget.alert.kind.name});
                  hintUsed(ref, Hint.alertSwipe);
                  cycle.next();
                },
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: DashTouch.min,
                    minHeight: controlHeight,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        chrome.cased('${widget.position} of ${widget.count}'),
                        style: chrome.text(
                          DashText.caption(DashType.floor),
                          bold: false,
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 28,
                        color: DashColors.ash,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            if (action != null) ...[
              GestureDetector(
                key: const ValueKey('alert-action'),
                behavior: HitTestBehavior.opaque,
                onTap: () => _act(action),
                child: Container(
                  height: DashTouch.control,
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(DashTouch.control / 2),
                    border: Border.all(color: color, width: 1.5),
                  ),
                  child: Text(
                    chrome.cased(action.label),
                    style: chrome.text(
                      DashText.value(DashType.floor, color: color),
                    ),
                  ),
                ),
              ),
              if (priority != AlertPriority.warning || action.closes)
                const SizedBox(width: 16),
            ],
            if (priority == AlertPriority.warning && !(action?.closes ?? false))
              GestureDetector(
                key: const ValueKey('alert-dismiss'),
                behavior: HitTestBehavior.opaque,
                onTap: () => ref
                    .read(dismissedAlertsProvider.notifier)
                    .dismissAlert(widget.alert),
                child: SizedBox(
                  width: DashTouch.min,
                  height: controlHeight,
                  child: Center(
                    child: Icon(
                      Icons.close_rounded,
                      size: 28,
                      color: DashColors.ash,
                    ),
                  ),
                ),
              )
            else
              SizedBox(width: floating ? 12 : 48),
          ],
        ),
      ),
    );
  }
}

class _FloatingAlertIcon extends StatelessWidget {
  const _FloatingAlertIcon({
    required this.alert,
    required this.handlebarAsset,
    required this.isLight,
  });

  final DashAlert alert;
  final String handlebarAsset;
  final bool isLight;

  @override
  Widget build(BuildContext context) {
    final steeringUnlocked = alert.noticeCommand == handlebarNoticeId;
    final chargeComplete = alert.kind == AlertKind.chargingComplete;
    final success = steeringUnlocked || chargeComplete;
    final (fill, foreground, glyph) = switch (alert.priority) {
      _ when success => (
        isLight ? const Color(0xFF81D99A) : const Color(0xFF216B3E),
        isLight ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
        Icons.check_rounded,
      ),
      AlertPriority.warning => (
        const Color(0xFF634500),
        const Color(0xFFFFCF55),
        Icons.priority_high_rounded,
      ),
      AlertPriority.critical => (
        const Color(0xFF912A33),
        const Color(0xFFFFFFFF),
        Icons.warning_rounded,
      ),
      AlertPriority.info => (
        DashColors.slate,
        DashColors.bone,
        Icons.info_outline_rounded,
      ),
    };
    return Container(
      key: const ValueKey('floating-alert-icon'),
      width: 52,
      height: 52,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
      child: steeringUnlocked
          ? Image.asset(
              handlebarAsset,
              width: 40,
              color: foreground,
              excludeFromSemantics: true,
            )
          : Icon(glyph, color: foreground, size: 30),
    );
  }
}
