import 'part_update.dart';

export 'part_update.dart';

/// OpenDash Link, the engine of over-the-air updates, is one of OpenDash's
/// parts (`part_update.dart`): these are its names from before parts had one.
typedef LinkUpdateStatus = PartUpdateStatus;
typedef LinkUpdateData = PartUpdateData;
typedef LinkUpdateNotifier = PartUpdateNotifier;

final linkUpdateProvider = partUpdateProvider('link');
