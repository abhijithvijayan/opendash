import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/ask_quota.dart';
import '../../state/prompt_turn.dart';

/// Hears the prompt turn and tells [AskQuota] when an optional ask comes
/// up. Heard here, as the hint chip hears it, and not in the quota itself:
/// the turn reads the quota.
class AskQuotaRecorder extends ConsumerStatefulWidget {
  const AskQuotaRecorder({super.key});

  @override
  ConsumerState<AskQuotaRecorder> createState() => _AskQuotaRecorderState();
}

class _AskQuotaRecorderState extends ConsumerState<AskQuotaRecorder> {
  @override
  void initState() {
    super.initState();
    // Told after the frame: a provider is not changed while widgets build.
    ref.listenManual(promptTurnProvider, (_, p) {
      if (p == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(askQuotaProvider.notifier).shown(p);
      });
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
