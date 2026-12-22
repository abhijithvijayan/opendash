import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../services/analytics_logger.dart';
import '../services/recovery_service.dart';
import '../providers/mock_provider.dart';
import 'apps_state.dart';
import 'prompt_surface.dart';
import 'riding_lockout.dart';
import 'toast_state.dart';

final recoveryPanelProvider = NotifierProvider<RecoveryPanel, RecoveryAsk?>(RecoveryPanel.new);

/// The stock dashboard action whose confirm card is up.
enum RecoveryAsk {
  restart('recovery_restart_stock'),
  stop('recovery_stop_stock'),
  open('recovery_open_stock');

  const RecoveryAsk(this.flow);
  final String flow;
}

/// Settings → Developer → Recovery: the whitelisted `RecoveryService` shell
/// actions, for a head unit or stock dashboard that is stuck with no laptop
/// around. The state is which stock dashboard confirm is up, if any.
/// Nothing runs unless the scooter is proven stopped.
class RecoveryPanel extends Notifier<RecoveryAsk?> {
  @override
  RecoveryAsk? build() {
    onLock(ref, () => _closePrompt('locked'));
    ref.listen(vehicleProvider.select((v) => (v.speed > 0, v.speedTrusted)), (_, _) {
      final ask = state;
      if (ask == null || _stopped) return;
      final v = ref.read(vehicleProvider);
      if (v.speed == 0) untrustedCancel(ref, v, ask.flow);
      _closePrompt(v.speed > 0 ? 'riding' : 'untrusted');
    });
    // Confirming closes the prompt before the stock dashboard is launched,
    // so the launch that takes the foreground never lands here.
    onOwnScreenLost(ref, () {
      final ask = state;
      if (ask == null) return;
      untrustedCancel(ref, ref.read(vehicleProvider), ask.flow, ownScreen: true);
      _closePrompt(noPromptSurfaceReason);
    });
    return null;
  }

  CatalogApp get _stock => appCatalog.firstWhere((a) => a.id == CatalogApp.stockDashboardId);

  bool get _stopped => ref.read(vehicleProvider).provenStopped;

  bool _allowed(String action) {
    uiTap('recovery-$action');
    return !refuseUnlessStopped(ref, ref.read(vehicleProvider), 'recovery_$action', 'Stop to use recovery');
  }

  Future<void> _shell(String action, Future<bool> Function() run, {required String done, required String failed}) async {
    if (!_allowed(action)) return;
    final ok = await run();
    if (!ref.mounted) return;
    ref.read(toastProvider.notifier).show(ok ? done : failed, type: ok ? ToastType.success : ToastType.error);
  }

  Future<void> wakeDisplay() => _shell(
        'wake',
        recoveryService.wakeAndDisableScreensaver,
        done: 'Display woken, screensaver off',
        failed: "Couldn't wake the display",
      );

  Future<void> stopStock() async {
    if (!_allowed('stop-stock')) return;
    await _stopStock();
  }

  Future<void> _stopStock() async {
    final ok = await recoveryService.forceStopStockDashboard();
    if (!ref.mounted) return;
    ref.read(toastProvider.notifier).show(ok ? 'Stock dashboard stopped' : "Couldn't stop the stock dashboard",
        type: ok ? ToastType.success : ToastType.error);
  }

  /// Through Apps, so the overlay permission, the return pill and the
  /// force-stop on the way back are the same as for a launch from there.
  Future<void> openStock() async {
    if (!_allowed('open-stock')) return;
    await ref.read(appManagerProvider.notifier).openStock(_stock);
  }

  void askRestartStock() => _ask(RecoveryAsk.restart, 'restart-stock');

  void askStopStock() => _ask(RecoveryAsk.stop, 'stop-stock');

  void askOpenStock() => _ask(RecoveryAsk.open, 'open-stock');

  void _ask(RecoveryAsk ask, String action) {
    if (ref.read(vehicleProvider).locked || state != null) return;
    if (ask != RecoveryAsk.stop && ref.read(stockMissingProvider) != null) return;
    if (!_allowed(action)) return;
    logModalShow(ask.flow, reason: 'user');
    state = ask;
  }

  void cancel() => _closePrompt('user');

  Future<void> confirm() async {
    final ask = state;
    if (ask == null) return;
    _closePrompt(ask.name);
    if (!_stopped) return;
    switch (ask) {
      case RecoveryAsk.restart:
        await ref.read(appManagerProvider.notifier).openStock(_stock, restart: true);
      case RecoveryAsk.stop:
        await _stopStock();
      case RecoveryAsk.open:
        await ref.read(appManagerProvider.notifier).openStock(_stock);
    }
  }

  void _closePrompt(String reason) {
    final ask = state;
    if (ask == null) return;
    logModalDismiss(ask.flow, reason: reason);
    state = null;
  }
}
