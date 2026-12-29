import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/seek_verification.dart';

void main() {
  group('userSeekLanded', () {
    test('landed seek that kept playing stays inside the window', () {
      // Production regression: seek→43 s, 5 s later position 47 s was
      // misjudged as "did not land" and triggered a full re-open.
      expect(
        userSeekLanded(
          pos: const Duration(seconds: 47),
          target: const Duration(seconds: 43),
          elapsedSinceSeek: const Duration(seconds: 5),
        ),
        isTrue,
      );
    });

    test('landed seek at 2x playback stays inside the window', () {
      expect(
        userSeekLanded(
          pos: const Duration(seconds: 53),
          target: const Duration(seconds: 43),
          elapsedSinceSeek: const Duration(seconds: 5),
        ),
        isTrue,
      );
    });

    test('position pinned at the seek target is not landed', () {
      // Production regression (2026-11-09): seek to 539.497 s on a Quark
      // strm; 8 s later mpv still reported exactly 539.497 s (the seek echo)
      // while the demuxer fetched the target byte range. The old ±2 s window
      // scored this "landed", so the stall detector re-opened the stream.
      expect(
        userSeekLanded(
          pos: const Duration(seconds: 539, milliseconds: 497),
          target: const Duration(seconds: 539, milliseconds: 497),
          elapsedSinceSeek: const Duration(seconds: 8),
        ),
        isFalse,
      );
    });

    test('a few ms past the target is not enough to prove decoding resumed',
        () {
      expect(
        userSeekLanded(
          pos: const Duration(seconds: 539, milliseconds: 600),
          target: const Duration(seconds: 539, milliseconds: 497),
          elapsedSinceSeek: const Duration(seconds: 8),
        ),
        isFalse,
      );
    });

    test('rejected backward seek (stays near old position) is detected', () {
      // User at 19:36 seeked back to 43 s; the seek was rejected and the
      // position kept advancing near the old spot — far outside the window.
      expect(
        userSeekLanded(
          pos: const Duration(minutes: 19, seconds: 41),
          target: const Duration(seconds: 43),
          elapsedSinceSeek: const Duration(seconds: 5),
        ),
        isFalse,
      );
    });

    test('rejected forward seek (position far below target) is detected', () {
      expect(
        userSeekLanded(
          pos: const Duration(seconds: 105),
          target: const Duration(seconds: 500),
          elapsedSinceSeek: const Duration(seconds: 5),
        ),
        isFalse,
      );
    });

    test('keyframe landing slightly before the target is not landed yet', () {
      // Landing on an earlier keyframe means the position sits below the
      // target; it only counts once playback carries it past the target.
      expect(
        userSeekLanded(
          pos: const Duration(seconds: 41, milliseconds: 500),
          target: const Duration(seconds: 43),
          elapsedSinceSeek: const Duration(seconds: 1),
        ),
        isFalse,
      );
      expect(
        userSeekLanded(
          pos: const Duration(seconds: 46, milliseconds: 500),
          target: const Duration(seconds: 43),
          elapsedSinceSeek: const Duration(seconds: 5),
        ),
        isTrue,
      );
    });

    test('small miss just below the target becomes landed once it advances', () {
      // A ~1.5 s keyframe miss is not worth a disruptive re-open; the verifier
      // simply waits one more cycle instead of declaring it landed.
      expect(
        userSeekLanded(
          pos: const Duration(seconds: 101, milliseconds: 500),
          target: const Duration(seconds: 103),
          elapsedSinceSeek: const Duration(seconds: 1),
        ),
        isFalse,
      );
      expect(
        userSeekLanded(
          pos: const Duration(seconds: 106, milliseconds: 500),
          target: const Duration(seconds: 103),
          elapsedSinceSeek: const Duration(seconds: 5),
        ),
        isTrue,
      );
    });
  });

  group('isSeekResolutionPending', () {
    test('pinned at the seek target is still pending', () {
      // The buffering pill follows this: mpv echoes 539.497 s while the target
      // byte range is fetched, and the viewer must see "正在缓冲…" rather than
      // a frozen picture.
      expect(
        isSeekResolutionPending(
          pos: const Duration(seconds: 539, milliseconds: 497),
          target: const Duration(seconds: 539, milliseconds: 497),
        ),
        isTrue,
      );
    });

    test('advanced past the target is no longer pending', () {
      expect(
        isSeekResolutionPending(
          pos: const Duration(seconds: 541, milliseconds: 200),
          target: const Duration(seconds: 539, milliseconds: 497),
        ),
        isFalse,
      );
    });

    test('a few ms past the target is not enough', () {
      expect(
        isSeekResolutionPending(
          pos: const Duration(seconds: 539, milliseconds: 600),
          target: const Duration(seconds: 539, milliseconds: 497),
        ),
        isTrue,
      );
    });

    test('position behind the target is pending', () {
      // Queued/rejected seek: playback has not reached the requested spot yet.
      expect(
        isSeekResolutionPending(
          pos: const Duration(seconds: 30),
          target: const Duration(seconds: 134),
        ),
        isTrue,
      );
    });
  });

  group('isStaleSeekVerification', () {
    test('slider seek superseded by keyboard seek is stale', () {
      // Production regression: slider seek to 182 s, keyboard +10 s seek
      // landed at ~194 s; the stale slider verification saw pos=196 s,
      // misjudged "did not land" and re-opened the stream.
      expect(
        isStaleSeekVerification(
          target: const Duration(seconds: 182),
          latestUserSeekTarget: const Duration(seconds: 194),
        ),
        isTrue,
      );
    });

    test('verification for the latest seek is not stale', () {
      expect(
        isStaleSeekVerification(
          target: const Duration(seconds: 194),
          latestUserSeekTarget: const Duration(seconds: 194),
        ),
        isFalse,
      );
    });

    test('no user seek on record is not stale', () {
      expect(
        isStaleSeekVerification(
          target: const Duration(seconds: 182),
          latestUserSeekTarget: null,
        ),
        isFalse,
      );
    });
  });

  group('verifySeekResolution', () {
    test('landed and kept playing is landed', () {
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 47),
          target: const Duration(seconds: 43),
          elapsedSinceSeek: const Duration(seconds: 5),
          buffering: false,
        ),
        SeekResolutionVerdict.landed,
      );
    });

    test('advanced past the target is landed even while buffering', () {
      // Once decoding resumed, a later cache underrun is a real stall — the
      // seek itself is no longer the thing to blame.
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 47),
          target: const Duration(seconds: 43),
          elapsedSinceSeek: const Duration(seconds: 5),
          buffering: true,
        ),
        SeekResolutionVerdict.landed,
      );
    });

    test('position pinned at the target while buffering keeps waiting', () {
      // Production regression (2026-11-09): mpv echoes the seek target as
      // time-pos before decoding a frame; buffering=true is the cold-CDN
      // byte-range fetch still in flight. This must not re-open the stream.
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 539, milliseconds: 497),
          target: const Duration(seconds: 539, milliseconds: 497),
          elapsedSinceSeek: const Duration(seconds: 8),
          buffering: true,
        ),
        SeekResolutionVerdict.keepWaiting,
      );
    });

    test('cold-CDN fetch still in flight keeps waiting (no reconnect)', () {
      // Production regression: a seek that is still resolving on a cold CDN
      // (buffering=true) was misjudged as "did not land" at ~5 s and re-opened
      // the stream — every seek looked like a reconnect. It must keep waiting.
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 30), // pre-seek collapse, not landed yet
          target: const Duration(seconds: 134),
          elapsedSinceSeek: const Duration(seconds: 5),
          buffering: true,
        ),
        SeekResolutionVerdict.keepWaiting,
      );
    });

    test('buffering seek past the resolve grace recovers', () {
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 30),
          target: const Duration(seconds: 134),
          elapsedSinceSeek: const Duration(seconds: 25),
          buffering: true,
        ),
        SeekResolutionVerdict.recover,
      );
    });

    test('pinned at the target without buffering keeps the long grace', () {
      // Production regression (2026-11-12 21:51): resume at 90 s, position
      // pinned at 90.465 s with buffering=false while the demuxer fetched the
      // target byte range. The old short non-buffering window (8 s) recovered
      // at ~9 s and re-opened a stream that was still resolving.
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 539, milliseconds: 497),
          target: const Duration(seconds: 539, milliseconds: 497),
          elapsedSinceSeek: const Duration(seconds: 4),
          buffering: false,
        ),
        SeekResolutionVerdict.keepWaiting,
      );
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 539, milliseconds: 497),
          target: const Duration(seconds: 539, milliseconds: 497),
          elapsedSinceSeek: const Duration(seconds: 12),
          buffering: false,
        ),
        SeekResolutionVerdict.keepWaiting,
      );
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 539, milliseconds: 497),
          target: const Duration(seconds: 539, milliseconds: 497),
          elapsedSinceSeek: const Duration(seconds: 21),
          buffering: false,
        ),
        SeekResolutionVerdict.recover,
      );
    });

    test('keyframe landing just below the target also gets the echo grace', () {
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 101, milliseconds: 500),
          target: const Duration(seconds: 103),
          elapsedSinceSeek: const Duration(seconds: 12),
          buffering: false,
        ),
        SeekResolutionVerdict.keepWaiting,
      );
    });

    test('rejected seek (not buffering, not landed) waits briefly then recovers',
        () {
      // mpv rejected the byte-range seek and plays on from the old position:
      // buffering=false, position stuck near the pre-seek value. A queued seek
      // gets a short window, then we recover.
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 30),
          target: const Duration(seconds: 134),
          elapsedSinceSeek: const Duration(seconds: 4),
          buffering: false,
        ),
        SeekResolutionVerdict.keepWaiting,
      );
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 30),
          target: const Duration(seconds: 134),
          elapsedSinceSeek: const Duration(seconds: 12),
          buffering: false,
        ),
        SeekResolutionVerdict.recover,
      );
    });

    test('target with no advancement past the grace recovers', () {
      // A position that never advances past the target is not "landed" no
      // matter how long it sits there. Callers skip this verdict while the
      // user paused, so a deliberate pause is never recovered from.
      expect(
        verifySeekResolution(
          pos: const Duration(seconds: 134),
          target: const Duration(seconds: 134),
          elapsedSinceSeek: const Duration(seconds: 30),
          buffering: false,
        ),
        SeekResolutionVerdict.recover,
      );
    });
  });
}
