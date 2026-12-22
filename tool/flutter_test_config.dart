import 'dart:async';

import '../test/flutter_test_config.dart' as tests;

/// The tools under tool/ are run by `flutter test` like the tests, and need
/// what the tests are given: the bundled Classic pack and the gallery's
/// themes loaded. Without this the screenshot tool stopped at "The bundled
/// Classic theme pack is unavailable" once Classic became a pack, and the
/// README's pictures stood still from 2026-12-07 (found 2026-12-22).
Future<void> testExecutable(FutureOr<void> Function() testMain) => tests.testExecutable(testMain);
