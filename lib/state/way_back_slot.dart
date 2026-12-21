import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where the way back to a projection app (CarPlay, Android Auto) stands on
/// the canvas while it is shown, as the theme placed it; null while it is
/// not. The navigation strip starts beside it instead of lying over it:
/// the directions on the strip come from the app the key goes back to.
final wayBackSlotProvider = NotifierProvider<WayBackSlot, Rect?>(WayBackSlot.new);

class WayBackSlot extends Notifier<Rect?> {
  @override
  Rect? build() => null;

  void set(Rect? slot) {
    // Told after the frame: the app may have gone by then.
    if (!ref.mounted) return;
    if (state != slot) state = slot;
  }
}
