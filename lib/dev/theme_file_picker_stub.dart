import 'dart:typed_data';

class PickedThemeFile {
  const PickedThemeFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

Future<PickedThemeFile?> pickThemeFile() async => null;
