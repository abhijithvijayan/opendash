import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where a screen keeps its scroll offsets (under a `PageStorageKey`) and
/// other cheap view state, out of the widget tree: the root remounts
/// everything at a theme switch (`theme-` key in main.dart) so cached
/// colours refresh, and a rider changing the style in Settings → Display, or
/// Auto turning to dark at sunset, should not land back at the top.
final viewKeepProvider = Provider<ViewKeepStore>((ref) => ViewKeepStore());

class ViewKeepStore {
  final _buckets = <String, (Object?, PageStorageBucket)>{};

  /// A fresh bucket whenever [reset] changes, so a screen opened again, or a
  /// section or tab switched to, starts at its top as it always has.
  PageStorageBucket bucket(String id, Object? reset) {
    final kept = _buckets[id];
    if (kept != null && kept.$1 == reset) return kept.$2;
    final bucket = PageStorageBucket();
    _buckets[id] = (reset, bucket);
    return bucket;
  }
}

/// [child]'s scrollables and view state, kept until [reset] changes. Built
/// whether or not the screen is open, so closing it is what lets it go.
class ViewKeep extends ConsumerWidget {
  const ViewKeep({super.key, required this.id, required this.reset, required this.child});

  final String id;
  final Object? reset;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      PageStorage(bucket: ref.read(viewKeepProvider).bucket(id, reset), child: child);
}
