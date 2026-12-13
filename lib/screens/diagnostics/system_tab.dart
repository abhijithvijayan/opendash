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
          KeyedSubtree(key: _memory, child: const MemoryTab()),
          KeyedSubtree(key: _storage, child: const StorageTab()),
          const ServiceModeEntry(),
        ],
      ),
    );
  }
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
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.build_rounded, size: 22, color: DashColors.ash),
            const SizedBox(width: 12),
            Text('Service mode', style: DashText.value(DashType.floor)),
          ],
        ),
      ),
    );
  }
}
