import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/bogus_position_guard.dart';

void main() {
  const dur = Duration(minutes: 45);
  const resume = Duration(minutes: 30);

  group('classifyFreshPlaybackPosition', () {
    group('user-seek window (15s / ±5s)', () {
      test('recent user seek at the target is legitimate', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(minutes: 10),
            duration: dur,
            elapsed: const Duration(seconds: 3),
            resumeTarget: null,
            userSeekTarget: const Duration(minutes: 10),
            userSeekAge: const Duration(seconds: 4),
          ),
          FreshPositionVerdict.legitimate,
        );
      });

      test('stale user seek (>15s old) no longer confirms and is bogus', () {
        // elapsed=20s → a 10-minute position is impossible for real playback.
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(minutes: 10),
            duration: dur,
            elapsed: const Duration(seconds: 20),
            resumeTarget: null,
            userSeekTarget: const Duration(minutes: 10),
            userSeekAge: const Duration(seconds: 16),
          ),
          FreshPositionVerdict.bogus,
        );
      });

      test('position far from the user seek target stays bogus', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(minutes: 10),
            duration: dur,
            elapsed: const Duration(seconds: 20),
            resumeTarget: null,
            userSeekTarget: const Duration(minutes: 20),
            userSeekAge: const Duration(seconds: 4),
          ),
          FreshPositionVerdict.bogus,
        );
      });
    });

    group('resume target (±60s)', () {
      test('position near resume target is legitimate', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: resume,
            duration: dur,
            elapsed: const Duration(seconds: 2),
            resumeTarget: resume,
          ),
          FreshPositionVerdict.legitimate,
        );
      });

      test('position ≤500ms near resume target is not confirmable', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(milliseconds: 300),
            duration: dur,
            elapsed: const Duration(seconds: 2),
            resumeTarget: const Duration(milliseconds: 400),
          ),
          FreshPositionVerdict.plausible,
        );
      });

      test('near-end position within resume window is legitimate', () {
        // pos = 95% of duration, resume target 25s away: the early resume
        // branch confirms it (mpv legitimately seeks near the resume target).
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(minutes: 42, seconds: 45),
            duration: dur,
            elapsed: const Duration(seconds: 5),
            resumeTarget: const Duration(minutes: 42, seconds: 20),
          ),
          FreshPositionVerdict.legitimate,
        );
      });
    });

    group('wall-clock plausibility', () {
      test('position consistent with 2x playback is legitimate', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(seconds: 40),
            duration: dur,
            elapsed: const Duration(seconds: 20),
            resumeTarget: null,
          ),
          FreshPositionVerdict.legitimate,
        );
      });

      test('startup transient (<2s) is not confirmable', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(seconds: 1),
            duration: dur,
            elapsed: const Duration(seconds: 1),
            resumeTarget: null,
          ),
          FreshPositionVerdict.plausible,
        );
      });

      test('position beyond 2x+3s wall-clock is bogus', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(minutes: 10),
            duration: dur,
            elapsed: const Duration(seconds: 5),
            resumeTarget: null,
          ),
          FreshPositionVerdict.bogus,
        );
      });
    });

    group('duration known (>30s)', () {
      test('position ≥90% of duration is bogus on fresh playback', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(minutes: 42),
            duration: dur,
            elapsed: const Duration(seconds: 8),
            resumeTarget: null,
          ),
          FreshPositionVerdict.bogus,
        );
      });

      test('mid-file SeekHead offset (≥85% dur but <90%) beyond wall-clock is bogus',
          () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(minutes: 35), // 77.7% of dur
            duration: dur,
            elapsed: const Duration(seconds: 6),
            resumeTarget: null,
          ),
          FreshPositionVerdict.bogus,
        );
      });

      test('mid-file position within wall-clock is plausible', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(minutes: 35),
            duration: dur,
            elapsed: const Duration(minutes: 40),
            resumeTarget: null,
          ),
          FreshPositionVerdict.legitimate, // ≤2x wall-clock → legitimate
        );
      });
    });

    group('duration unknown', () {
      test('resume-target tolerance applies (early branch)', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(minutes: 5),
            duration: Duration.zero,
            elapsed: const Duration(seconds: 2),
            resumeTarget: const Duration(minutes: 5, seconds: 30),
          ),
          FreshPositionVerdict.legitimate,
        );
      });

      test('impossible position with unknown duration is bogus', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(minutes: 25),
            duration: Duration.zero,
            elapsed: const Duration(seconds: 5),
            resumeTarget: null,
          ),
          FreshPositionVerdict.bogus,
        );
      });
    });

    group('short content (duration ≤30s)', () {
      test('wall-clock rule applies without the 90% branch', () {
        expect(
          classifyFreshPlaybackPosition(
            pos: const Duration(seconds: 28), // 93% of 30s clip
            duration: const Duration(seconds: 30),
            elapsed: const Duration(seconds: 15),
            resumeTarget: null,
          ),
          FreshPositionVerdict.legitimate,
        );
      });
    });
  });

  group('implausibleEndJumpTarget', () {
    const confirmed = Duration(minutes: 20);

    test('returns null without a confirmed position', () {
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: null,
          confirmedAge: null,
        ),
        isNull,
      );
    });

    test('recent user seek exactly at the end is plausible', () {
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: confirmed,
          confirmedAge: const Duration(minutes: 1),
          userSeekTarget: dur, // seeked to the very end
          userSeekAge: const Duration(seconds: 10),
        ),
        isNull,
      );
    });

    test('user seek landing slightly past its target still recovers', () {
      // The ±5s user-seek tolerance is tight: a seek to 44:00 reporting at
      // 45:00 falls outside it and is treated as an implausible EOF jump.
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: confirmed,
          confirmedAge: const Duration(minutes: 1),
          userSeekTarget: const Duration(minutes: 44),
          userSeekAge: const Duration(seconds: 10),
        ),
        confirmed,
      );
    });

    test('production: drag into the last 8% does not snap back', () {
      // sess 7f25 (2026-11-22 23:01): confirmed 1262s, user dragged to 1360s,
      // playback reached 1386s / ~1400s. The confirmed position freezes inside
      // the near-end window, so the 124s gap looked impossible at 1x and the
      // guard rewound to 1262s — the bar bounced back while the video finished.
      expect(
        implausibleEndJumpTarget(
          pos: const Duration(seconds: 1386),
          duration: const Duration(seconds: 1400),
          confirmedPos: const Duration(seconds: 1262),
          confirmedAge: const Duration(seconds: 31),
          userSeekTarget: const Duration(milliseconds: 1359700),
          userSeekAge: const Duration(seconds: 27),
        ),
        isNull,
      );
    });

    test('forward seek in the finale stays plausible while playback advances',
        () {
      // Same seek, checked later: the position keeps advancing at 1x from the
      // seek target, so the allowance grows with the seek's age.
      expect(
        implausibleEndJumpTarget(
          pos: const Duration(seconds: 1390),
          duration: const Duration(seconds: 1400),
          confirmedPos: const Duration(seconds: 1262),
          confirmedAge: const Duration(seconds: 70),
          userSeekTarget: const Duration(seconds: 1330),
          userSeekAge: const Duration(seconds: 66),
        ),
        isNull,
      );
    });

    test('spurious EOF right after a user seek still recovers', () {
      // A seek to 44:00 that immediately reports the end (2s later) is still
      // a CDN byte-range failure — the seek allowance cannot cover 60s.
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: confirmed,
          confirmedAge: const Duration(minutes: 2),
          userSeekTarget: const Duration(minutes: 44),
          userSeekAge: const Duration(seconds: 2),
        ),
        confirmed,
      );
    });

    test('confirmed near the end does not trigger recovery', () {
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: const Duration(minutes: 44, seconds: 55),
          confirmedAge: const Duration(seconds: 5),
        ),
        isNull,
      );
    });

    test('small content gap (<10s) does not trigger recovery', () {
      expect(
        implausibleEndJumpTarget(
          pos: const Duration(minutes: 20, seconds: 8),
          duration: dur,
          confirmedPos: confirmed,
          confirmedAge: const Duration(seconds: 8),
        ),
        isNull,
      );
    });

    test('real-time playback covering the distance does not recover', () {
      // Jumped 20→45min, but 26 wall-clock minutes elapsed: plausible 1x.
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: confirmed,
          confirmedAge: const Duration(minutes: 26),
        ),
        isNull,
      );
    });

    test('spurious EOF jump returns the confirmed position', () {
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: confirmed,
          confirmedAge: const Duration(seconds: 30),
        ),
        confirmed,
      );
    });

    test('resume-open spurious EOF (confirmed just after open)', () {
      // Confirmed 2s after open at the resume point, EOF 5s later.
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: resume,
          confirmedAge: const Duration(seconds: 5),
        ),
        resume,
      );
    });

    test('sped-up playback covering the distance does not recover', () {
      // 20→45min in 13 wall-clock minutes is ~1.9x content/wall: plausible at
      // 2x, impossible at 1x.
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: confirmed,
          confirmedAge: const Duration(minutes: 13),
          playbackRate: 2.0,
        ),
        isNull,
      );
    });

    test('2x finale from the near-end confirmed position is plausible', () {
      // Regression: the confirmed position stops refreshing inside the
      // near-end window (last ~8% / 15s), so at 2x the remaining 4min plays out
      // in 2min of wall time. A 1x assumption read that as an impossible jump
      // and pinned the progress bar at ~91% until the video ended.
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: const Duration(minutes: 41),
          confirmedAge: const Duration(seconds: 120),
          playbackRate: 2.0,
        ),
        isNull,
      );
    });

    test('1.5x finale from the near-end confirmed position is plausible', () {
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: const Duration(minutes: 41),
          confirmedAge: const Duration(seconds: 160), // 240s / 1.5
          playbackRate: 1.5,
        ),
        isNull,
      );
    });

    test('spurious EOF at 2x still recovers', () {
      // Same final jump, but the wall-clock time says nothing played: the
      // rate-aware check must not weaken the CDN byte-range failure detection.
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: const Duration(minutes: 41),
          confirmedAge: const Duration(seconds: 2),
          playbackRate: 2.0,
        ),
        const Duration(minutes: 41),
      );
    });

    test('a zero/invalid rate falls back to 1x', () {
      expect(
        implausibleEndJumpTarget(
          pos: dur,
          duration: dur,
          confirmedPos: confirmed,
          confirmedAge: const Duration(minutes: 5),
          playbackRate: 0,
        ),
        confirmed,
      );
    });
  });

  group('collapsedPositionRecoveryTarget', () {
    test('production case: collapse to ~0 after a recovery re-open at 141s', () {
      // User seeked to 141s, the recovery re-open stalled on the CDN, mpv
      // reset time-pos to 0.04s; the exit report must fall back to 141s
      // instead of wiping the resume point.
      expect(
        collapsedPositionRecoveryTarget(
          pos: const Duration(milliseconds: 40),
          confirmedPos: const Duration(seconds: 141),
          confirmedAge: const Duration(seconds: 7),
        ),
        const Duration(seconds: 141),
      );
    });

    test('returns null without a confirmed position', () {
      expect(
        collapsedPositionRecoveryTarget(
          pos: Duration.zero,
          confirmedPos: null,
          confirmedAge: null,
        ),
        isNull,
      );
    });

    test('stale confirmation (paused for minutes) is ignored', () {
      expect(
        collapsedPositionRecoveryTarget(
          pos: const Duration(seconds: 2),
          confirmedPos: const Duration(minutes: 10),
          confirmedAge: const Duration(minutes: 5),
        ),
        isNull,
      );
    });

    test('tiny confirmed positions (<5s) never clamp', () {
      expect(
        collapsedPositionRecoveryTarget(
          pos: Duration.zero,
          confirmedPos: const Duration(seconds: 4),
          confirmedAge: const Duration(seconds: 3),
        ),
        isNull,
      );
    });

    test('small drops (<30s) are not a collapse', () {
      // Regular seek jitter / re-sync within a 30s window keeps the live
      // position.
      expect(
        collapsedPositionRecoveryTarget(
          pos: const Duration(seconds: 100),
          confirmedPos: const Duration(seconds: 128),
          confirmedAge: const Duration(seconds: 10),
        ),
        isNull,
      );
    });

    test('position above the confirmed position is not a collapse', () {
      expect(
        collapsedPositionRecoveryTarget(
          pos: const Duration(minutes: 10),
          confirmedPos: const Duration(minutes: 5),
          confirmedAge: const Duration(seconds: 30),
        ),
        isNull,
      );
    });

    test('recent user seek backwards to near pos is the user\'s intent', () {
      // User at 600s dragged the slider back to 30s and it landed: the
      // small position is intended and must not be clamped back up.
      expect(
        collapsedPositionRecoveryTarget(
          pos: const Duration(seconds: 31),
          confirmedPos: const Duration(seconds: 600),
          confirmedAge: const Duration(seconds: 4),
          userSeekTarget: const Duration(seconds: 30),
          userSeekAge: const Duration(seconds: 4),
        ),
        isNull,
      );
    });

    test('stale user seek (past 15s) no longer exempts the collapse', () {
      expect(
        collapsedPositionRecoveryTarget(
          pos: const Duration(seconds: 2),
          confirmedPos: const Duration(seconds: 600),
          confirmedAge: const Duration(seconds: 10),
          userSeekTarget: const Duration(seconds: 30),
          userSeekAge: const Duration(seconds: 16),
        ),
        const Duration(seconds: 600),
      );
    });

    test('forward seek target far from pos does not exempt the collapse', () {
      // User seeked forward to 900s but mpv collapsed to ~0: the target
      // explains nothing — fall back to the last confirmed 600s.
      expect(
        collapsedPositionRecoveryTarget(
          pos: const Duration(milliseconds: 500),
          confirmedPos: const Duration(seconds: 600),
          confirmedAge: const Duration(seconds: 5),
          userSeekTarget: const Duration(seconds: 900),
          userSeekAge: const Duration(seconds: 3),
        ),
        const Duration(seconds: 600),
      );
    });
  });
}
