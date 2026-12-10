import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/dev_theme_preview.dart';
import 'theme_file_picker_stub.dart'
    if (dart.library.html) 'theme_file_picker_web.dart'
    as file_picker;

class ThemeAuthorPreview extends ConsumerWidget {
  const ThemeAuthorPreview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!kIsWeb) return const SizedBox.shrink();
    final preview = ref.watch(devThemePreviewProvider);
    final muted = const Color(0xFF8A919C);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Theme author preview',
          style: TextStyle(
            color: Color(0xFFECEEF1),
            fontSize: 19,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Load any .odtheme to render its own layout on this mock. Use the state controls below to preview parked, riding, charging and locked screens.',
          style: TextStyle(color: muted, fontSize: 14),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: preview.loading
                  ? null
                  : () async {
                      final file = await file_picker.pickThemeFile();
                      if (file != null && context.mounted) {
                        await ref
                            .read(devThemePreviewProvider.notifier)
                            .load(file.name, file.bytes);
                      }
                    },
              icon: const Icon(Icons.folder_open_rounded),
              label: Text(preview.loading ? 'Checking…' : 'Load .odtheme'),
            ),
            if (preview.theme != null)
              OutlinedButton(
                onPressed: () =>
                    ref.read(devThemePreviewProvider.notifier).clear(),
                child: const Text('Clear preview'),
              ),
          ],
        ),
        if (preview.fileName != null)
          Text(
            'Previewing ${preview.theme!.name} · ${preview.fileName}',
            style: TextStyle(color: muted, fontSize: 13),
          ),
        if (preview.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              preview.error!,
              style: const TextStyle(color: Color(0xFFFF7B82), fontSize: 13),
            ),
          ),
        const Divider(color: Color(0xFF232932), height: 28),
      ],
    );
  }
}
