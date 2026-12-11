// The developer-only browser file picker uses the widely supported DOM API.
// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'dart:typed_data';

class PickedThemeFile {
  const PickedThemeFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

Future<PickedThemeFile?> pickThemeFile() {
  final input = html.FileUploadInputElement()
    ..accept = '.odtheme,application/json'
    ..multiple = false;
  html.document.body?.append(input);
  final done = Completer<PickedThemeFile?>();
  input.onChange.listen((_) {
    final file = input.files?.firstOrNull;
    if (file == null) {
      if (!done.isCompleted) done.complete(null);
      input.remove();
      return;
    }
    final reader = html.FileReader();
    reader.onLoad.listen((_) {
      final result = reader.result;
      if (result is String && !done.isCompleted) {
        done.complete(
          PickedThemeFile(file.name, Uint8List.fromList(utf8.encode(result))),
        );
      } else if (!done.isCompleted) {
        done.complete(null);
      }
      input.remove();
    });
    reader.onError.listen((_) {
      if (!done.isCompleted) done.complete(null);
      input.remove();
    });
    reader.readAsText(file, 'utf-8');
  });
  input.click();
  return done.future;
}
