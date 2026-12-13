import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/analytics_logger.dart';
import '../../state/crash_recovery.dart';
import '../../state/passcode_gate.dart';
import '../../state/riding_lockout.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/settings_look.dart';
import 'battery_tab.dart';
import 'connections_tab.dart';
import 'memory_tab.dart';
import 'storage_tab.dart';

enum SystemFocus { memory, storage }

/// A part of System to bring into view when it opens: a guide's Show me
/// or the storage warning's Details lands on what it names.
final diagSystemFocusProvider = NotifierProvider<DiagSystemFocusNotifier, SystemFocus?>(DiagSystemFocusNotifier.new);

class DiagSystemFocusNotifier extends Notifier<SystemFocus?> {
  @override
  SystemFocus? build() => null;
  void set(SystemFocus? f) => state = f;
}

/// The head unit and the links to the scooter: Connections, Memory and
/// Storage on one page, and service mode for a workshop.
class SystemTab extends ConsumerStatefulWidget {
  const SystemTab({super.key});

  @override
  ConsumerState<SystemTab> createState() => _SystemTabState();
}

class _SystemTabState extends ConsumerState<SystemTab> {
  final _memory = GlobalKey();
  final _storage = GlobalKey();

  void _focus(SystemFocus? f) {
    if (f == null) return;
    // Two frames on: the page is still sliding in and taking its place in
    // the switcher on the first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = (f == SystemFocus.memory ? _memory : _storage).currentContext;
        if (target != null) Scrollable.ensureVisible(target);
        if (mounted) ref.read(diagSystemFocusProvider.notifier).set(null);
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  @override
  void initState() {
    super.initState();
    _focus(ref.read(diagSystemFocusProvider));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(diagSystemFocusProvider, (_, f) => _focus(f));
    return SingleChildScrollView(
      key: const ValueKey('diag-system'),
      physics: const ClampingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ConnectionsTab(),
          const SizedBox(height: BatteryTab.gap),
          KeyedSubtree(key: _memory, child: const _Card(key: ValueKey('diag-system-memory'), child: MemoryTab())),
          const SizedBox(height: BatteryTab.gap),
          KeyedSubtree(key: _storage, child: const _Card(key: ValueKey('diag-system-storage'), child: StorageTab())),
          const SizedBox(height: BatteryTab.gap),
          const _Card(
            key: ValueKey('diag-system-service'),
            child: Row(
              children: [
                Expanded(child: _ServiceText()),
                ServiceModeEntry(),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(DashSpace.cardPad, 4, DashSpace.cardPad, DashSpace.cardPad),
        decoration: BoxDecoration(
          color: DashColors.inkLift,
          borderRadius: BorderRadius.circular(SettingsLook.of(context).radius ?? DashRadius.card),
          border: Border.all(color: DashColors.slate, width: 1.5),
        ),
        child: child,
      );
}

class _ServiceText extends StatelessWidget {
  const _ServiceText();

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          Text('Service mode', style: DashText.value(22)),
          const SizedBox(height: 4),
          Text('For a workshop. Asks for the passcode; not while riding.', style: DashText.caption(DashType.floor)),
        ],
      );
}

/// Service mode behind the passcode. Not while riding, as before.
class ServiceModeEntry extends ConsumerWidget {
  const ServiceModeEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(ridingLockoutProvider)) return const SizedBox.shrink();
    return GestureDetector(
      key: const ValueKey('diag-service-mode'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        uiTap('diag-service-mode');
        ref.read(passcodeGateProvider.notifier).request(
              purpose: 'Enter passcode for service mode',
              onSuccess: ref.read(serviceModeOpenProvider.notifier).open,
            );
      },
      child: SizedBox(
        height: DashTouch.min,
        child: Center(
          child: Container(
        height: DashTouch.control,
        constraints: const BoxConstraints(minWidth: DashTouch.min),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: BoxDecoration(color: DashColors.slate, borderRadius: BorderRadius.circular(DashTouch.control / 2)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.build_rounded, size: 22, color: DashColors.bone),
            const SizedBox(width: 10),
            Text('Open', style: DashText.value(20)),
          ],
        ),
          ),
        ),
      ),
    );
  }
}
