import 'dart:typed_data';
import 'dart:ui' as ui;

/// The engine's PNG decoder never answers in a test: a 1x1 image instead.
Future<ui.Image> testIconDecoder(Uint8List png) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(const ui.Rect.fromLTWH(0, 0, 1, 1), ui.Paint());
  return recorder.endRecording().toImageSync(1, 1);
}
