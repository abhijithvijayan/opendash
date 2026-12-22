import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/crash_recovery.dart';
import '../../state/overlay_state.dart';
import '../../state/view_keep.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../widgets/overlays/alert_overlay.dart';
import '../../widgets/overlays/call_overlay.dart';
import '../../widgets/status_bar/overlay_toolbar.dart';
import '../../widgets/status_bar/status_bar.dart';
import '../settings/settings_look.dart';
import '../settings/widgets.dart';
import '../../theme/tokens.dart';
import 'battery_tab.dart';
import 'cells_page.dart';
import 'faults_tab.dart';
import 'live_tab.dart';
import 'overview_tab.dart';
import 'system_tab.dart';
import '../../services/analytics_logger.dart';

enum DiagTab {
  overview('Overview'),
  battery('Battery'),
  liveData('Live data'),
  faultCodes('Faults'),
  system('System');

  const DiagTab(this.label);
  final String label;
}

final diagTabProvider = NotifierProvider<DiagTabNotifier, DiagTab>(DiagTabNotifier.new);

class DiagTabNotifier extends Notifier<DiagTab> {
  @override
  DiagTab build() => DiagTab.overview;
  void set(DiagTab t) => state = t;
}

/// The Cells page over the Battery page. Back to Battery whenever the page
/// changes or Diagnostics closes, so it never greets a rider who did not
/// ask for it.
final diagCellsOpenProvider = NotifierProvider<DiagCellsNotifier, bool>(DiagCellsNotifier.new);

class DiagCellsNotifier extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(diagTabProvider, (_, _) => close());
    ref.listen(diagnosticsOpenProvider, (_, _) => close());
    return false;
  }

  void open() {
    uiTap('diag-open-cells');
    state = true;
  }

  void close() => state = false;
}

/// Battery deep-dive, live readouts and fault codes. Closes on the riding
/// lockout like every other overlay.
class DiagnosticsScreen extends ConsumerWidget {
  const DiagnosticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(diagnosticsOpenProvider);
    final tab = ref.watch(diagTabProvider);
    final shift = ref.watch(alertBannerShiftProvider) + ref.watch(callBarShiftProvider);
    return AnimatedPositioned(
      duration: DashMotion.normal,
      curve: Curves.easeOutCubic,
      left: open ? 0 : 1280,
      top: shift,
      width: 1280,
      height: 768 - shift,
      child: ViewKeep(id: 'diagnostics', reset: (open, tab), child: open ? const _Body() : const SizedBox.shrink()),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(diagTabProvider);
    final cellsOpen = ref.watch(diagCellsOpenProvider);
    // While riding the full status bar is back, so the body drops under it
    // and carries its own back arrow: the toolbar is not there to close it.
    final toolbar = ref.watch(overlayToolbarVisibleProvider);
    final inset = toolbar ? 0.0 : StatusBar.height - OverlayToolbar.height;
    return ColoredBox(
      key: const ValueKey('diag-body'),
      color: DashColors.ink,
      child: Stack(
        children: [
          // Each tab's padding is its share of the gap, so the labels stand
          // one gap apart and the first lines up with the page under it.
          Positioned(
            left: toolbar ? DashSpace.gutter - _Tab.pad : DashSpace.gutter,
            top: DashSpace.overlayTop + inset,
            child: Row(
              children: [
                if (!toolbar)
                  BackArrow(key: const ValueKey('diag-back'), onTap: ref.read(diagnosticsOpenProvider.notifier).close),
                for (final t in DiagTab.values)
                  _Tab(
                    key: ValueKey('diag-tab-${t.name}'),
                    label: t.label,
                    active: tab == t,
                    onTap: () {
                      uiTap('diag-tab', {'tab': t.name});
                      ref.read(diagTabProvider.notifier).set(t);
                      // The Battery tab on Cells: back to Battery.
                      ref.read(diagCellsOpenProvider.notifier).close();
                    },
                  ),
              ],
            ),
          ),
          // Keyed: the back arrow joins the tab row when a ride starts, and
          // without a key the page was built again, back at the top.
          Positioned(
            key: const ValueKey('diag-page'),
            left: DashSpace.gutter,
            right: DashSpace.gutter,
            // Under the tab row's whole touch height, not its text: at 56 the
            // page began 4 px under the underline, and a scrolled page was cut
            // off against it (seen in Apex, true of every theme).
            top: DashSpace.overlayTop + DashTouch.control + 8 + inset,
            bottom: DashSpace.bodyBottom,
            child: AnimatedSwitcher(
              duration: DashMotion.fast,
              switchInCurve: Curves.linear,
              switchOutCurve: Curves.linear,
              transitionBuilder: DashMotion.fadeThrough,
              // The default centres a page shorter than the space: Fault
              // codes and Connections began 85 px lower than Battery.
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [...previous, ?current],
              ),
              child: KeyedSubtree(
                key: PageStorageKey('diag-${tab.name}${cellsOpen ? '-cells' : ''}'),
                child: switch (tab) {
                  DiagTab.overview => const OverviewTab(key: ValueKey('overview')),
                  DiagTab.battery => cellsOpen ? const CellsPage(key: ValueKey('cells')) : const BatteryTab(key: ValueKey('battery')),
                  DiagTab.liveData => const LiveTab(key: ValueKey('live')),
                  DiagTab.faultCodes => const FaultsTab(key: ValueKey('faults')),
                  DiagTab.system => const SystemTab(key: ValueKey('system')),
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({super.key, required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  /// Touch room on each side of the label: half the 32 px between labels,
  /// and enough to make the shortest ("Battery", 63 px) an 80 px target.
  static const pad = 16.0;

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
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: DashTouch.min, minHeight: DashTouch.control),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: pad),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(s.cased(label), style: s.label(DashText.value(20, color: active ? on : DashColors.ash), 22)),
                  ),
                  AnimatedContainer(
                    duration: DashMotion.fast,
                    height: 2,
                    width: active ? 48 : 0,
                    color: s.accentColor,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
  }
}
