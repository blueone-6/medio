import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/cold_start_gate.dart';

void main() {
  group('inspectColdStartGate', () {
    test('pinned at the first-frame position inside the grace warms up', () {
      // Production regression (2026-11-12 23:35): first frame at 1.418 s,
      // position still 1.418 s five seconds later, buffering=true. The gate
      // must defer recovery instead of re-opening the whole stream.
      expect(
        inspectColdStartGate(
          pos: const Duration(seconds: 1, milliseconds: 418),
          firstFramePos: const Duration(seconds: 1, milliseconds: 418),
          elapsedSinceFirstFrame: const Duration(seconds: 5),
        ),
        ColdStartVerdict.warmingUp,
      );
    });

    test('advancing past the first frame clears the gate', () {
      expect(
        inspectColdStartGate(
          pos: const Duration(seconds: 2, milliseconds: 627),
          firstFramePos: const Duration(seconds: 1, milliseconds: 418),
          elapsedSinceFirstFrame: const Duration(seconds: 5),
        ),
        ColdStartVerdict.advancing,
      );
    });

    test('a small advance below the startup threshold still warms up', () {
      expect(
        inspectColdStartGate(
          pos: const Duration(seconds: 1, milliseconds: 800),
          firstFramePos: const Duration(seconds: 1, milliseconds: 418),
          elapsedSinceFirstFrame: const Duration(seconds: 10),
        ),
        ColdStartVerdict.warmingUp,
      );
    });

    test('pinned past the grace expires so recovery can run', () {
      // A stream frozen for the whole grace is a genuine stall; the detector
      // must be allowed to re-open rather than wait forever.
      expect(
        inspectColdStartGate(
          pos: const Duration(seconds: 1, milliseconds: 418),
          firstFramePos: const Duration(seconds: 1, milliseconds: 418),
          elapsedSinceFirstFrame: const Duration(seconds: 20),
        ),
        ColdStartVerdict.graceExpired,
      );
    });

    test('a zero first-frame position behaves the same', () {
      expect(
        inspectColdStartGate(
          pos: Duration.zero,
          firstFramePos: Duration.zero,
          elapsedSinceFirstFrame: const Duration(seconds: 3),
        ),
        ColdStartVerdict.warmingUp,
      );
      expect(
        inspectColdStartGate(
          pos: const Duration(seconds: 2),
          firstFramePos: Duration.zero,
          elapsedSinceFirstFrame: const Duration(seconds: 3),
        ),
        ColdStartVerdict.advancing,
      );
    });
  });
}
