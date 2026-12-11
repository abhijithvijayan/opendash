import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

class PickedThemeFile {
  const PickedThemeFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

Future<PickedThemeFile?> pickThemeFile() async {
  final result = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['odtheme'],
    withData: true,
  );
  final file = result?.files.singleOrNull;
  final bytes = file?.bytes;
  return file == null || bytes == null
      ? null
      : PickedThemeFile(file.name, bytes);
}
