import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Around the dashboard: what the Apps sheet over it is drawn on.
final dashBoundaryKey = GlobalKey(debugLabel: 'dash-boundary');

final dashSnapshotProvider = NotifierProvider<DashSnapshot, ui.Image?>(DashSnapshot.new);

/// One still of the dash, a quarter size and blurred once, behind the
/// Apps sheet: no live blur (the Adreno 506 cannot at frame rate). Dropped
/// when the sheet closes.
class DashSnapshot extends Notifier<ui.Image?> {
  static const scale = 0.25;
  static const sigma = 6.0;
  int _taken = 0;
  ui.Image? _image;

  @override
  ui.Image? build() => null;

  /// After the next frame, from [dashBoundaryKey] if it is on screen.
  void takeSoon() {
    final ticket = ++_taken;
    final WidgetsBinding binding;
    try {
      binding = WidgetsBinding.instance;
    } catch (_) {
      // No widgets at all (a provider test): nothing to take.
      return;
    }
    binding.addPostFrameCallback((_) {
      final box = dashBoundaryKey.currentContext?.findRenderObject();
      if (box is RenderRepaintBoundary && ticket == _taken) unawaited(take(box, ticket));
    });
  }

  /// Only while OpenDash is in front: Flutter's raster thread crashed in a
  /// texture (SIGSEGV, BGRA8888) a second after the dash went behind
  /// Android Settings, opened from this sheet (beta.9 on a Gen 1,
  /// 2026-12-07, twice). Images here are left to the garbage collector,
  /// never disposed by hand: a quarter-size still is about 250 KB.
  static bool get _inFront {
    try {
      final s = WidgetsBinding.instance.lifecycleState;
      return s == null || s == AppLifecycleState.resumed;
    } catch (_) {
      return true;
    }
  }

  Future<void> take(RenderRepaintBoundary boundary, [int? ticket]) async {
    final mine = ticket ?? ++_taken;
    if (!_inFront) return;
    try {
      final still = await boundary.toImage(pixelRatio: scale);
      final w = still.width, h = still.height;
      final recorder = ui.PictureRecorder();
      final paint = ui.Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp);
      ui.Canvas(recorder).drawImage(still, ui.Offset.zero, paint);
      if (!_inFront) return;
      final blurred = await recorder.endRecording().toImage(w, h);
      if (!ref.mounted || mine != _taken) return;
      _image = blurred;
      state = blurred;
    } catch (_) {}
  }

  void drop() {
    _taken++;
    if (_image == null) return;
    _image = null;
    state = null;
  }
}
