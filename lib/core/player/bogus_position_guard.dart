import 'playback_resume.dart';

/// Outcome of the fresh-playback bogus-position check.
enum FreshPositionVerdict {
  /// The position is confirmed legitimate — the caller may latch
  /// "legitimate seen" and disarm the guard permanently.
  legitimate,

  /// The position is not bogus, but it does not confirm real playback either
  /// (e.g. a near-end position within a resume window). Do not latch.
  plausible,

  /// The position matches the MKV SeekHead artifact (or is otherwise
  /// impossible for the elapsed wall-clock time) — treat as bogus.
  bogus,
}

/// Pure decision core of the bogus-position guard.
///
/// Root cause being guarded: mpv's MKV demuxer reads the SeekHead/Duration at
/// EOF to determine the file structure. On a cold CDN cache the byte-range
/// seek back to 0 (or to the resume target) may fail, leaving mpv reporting
/// position ≈ duration (or a mid-file SeekHead offset) while no real playback
/// happens. Reporting that position would mark the episode as watched.
///
/// All timestamps are passed as *ages* (durations relative to now) so tests
/// can drive the logic without a fake clock.
FreshPositionVerdict classifyFreshPlaybackPosition({
  required Duration pos,
  required Duration duration,
  required Duration elapsed,
  required Duration? resumeTarget,
  Duration? userSeekTarget,
  Duration? userSeekAge,
}) {
  // A position landing on a recent user seek is legitimate.
  if (userSeekTarget != null &&
      userSeekAge != null &&
      userSeekAge <= const Duration(seconds: 15) &&
      (pos - userSeekTarget).abs() <= const Duration(seconds: 5)) {
    return FreshPositionVerdict.legitimate;
  }

  // A position near the resume target (±60s) is legitimate — mpv
  // legitimately jumps there via `--start`.
  if (resumeTarget != null &&
      pos > const Duration(milliseconds: 500) &&
      (pos - resumeTarget).abs() <= const Duration(seconds: 60)) {
    return FreshPositionVerdict.legitimate;
  }

  // A position that is non-trivial, within the playable range, and consistent
  // with elapsed wall-clock time (at up to 2x speed) is legitimate. The 2s
  // threshold avoids mistaking the startup transient and the guard's own
  // seek(0) for confirmed real playback.
  if (pos >= const Duration(seconds: 2) &&
      (duration <= const Duration(seconds: 30) || pos < duration * 0.85) &&
      pos <= _maxPlausibleContent(elapsed)) {
    return FreshPositionVerdict.legitimate;
  }

  if (duration > const Duration(seconds: 30)) {
    // Position near the end (>= 90% of duration) is bogus unless it is a
    // resume session near the resume target (that case is merely plausible:
    // near-end positions must not latch the guard).
    if (pos >= duration * 0.9) {
      if (resumeTarget != null &&
          (pos - resumeTarget).abs() <= const Duration(seconds: 60)) {
        return FreshPositionVerdict.plausible;
      }
      return FreshPositionVerdict.bogus;
    }
    // Mid-file but far beyond what could have been played in the elapsed
    // wall-clock time (at 2x speed): the SeekHead artifact at an offset.
    if (pos > _maxPlausibleContent(elapsed)) {
      return FreshPositionVerdict.bogus;
    }
    return FreshPositionVerdict.plausible;
  }

  // Duration unknown (0 or not yet determined) — resume-target tolerance
  // then wall-clock plausibility.
  if (resumeTarget != null &&
      (pos - resumeTarget).abs() <= const Duration(seconds: 60)) {
    return FreshPositionVerdict.plausible;
  }
  return pos > _maxPlausibleContent(elapsed)
      ? FreshPositionVerdict.bogus
      : FreshPositionVerdict.plausible;
}

/// At 2x rate, T of wall-clock produces at most ~2T+3s of content
/// (3s buffer for startup jitter).
Duration _maxPlausibleContent(Duration elapsed) =>
    Duration(milliseconds: elapsed.inMilliseconds * 2 + 3000);

/// Returns the last confirmed position when [pos] has implausibly collapsed
/// relative to it, so progress/stop reporting and stall recovery fall back
/// to the user's real place in the file instead of wiping it.
///
/// Observed in production (desktop, 115 CDN): a user seek to 141s never
/// landed, the recovery re-open at 141s stalled on the CDN, and mpv reset
/// time-pos to ~0.04s while no data flowed; the exit report then sent that
/// collapsed value to /Sessions/Playing/Stopped, destroying the resume
/// point.
///
/// A collapse is a large backwards drop ([minDrop]) from a fresh
/// confirmation with no user seek explaining it: a genuine seek backwards
/// targets near [pos] and exempts the collapse, and without a seek real
/// playback never jumps backwards (mpv only resets time-pos while
/// re-opening a stream).
Duration? collapsedPositionRecoveryTarget({
  required Duration pos,
  required Duration? confirmedPos,
  required Duration? confirmedAge,
  Duration? userSeekTarget,
  Duration? userSeekAge,
  Duration minDrop = const Duration(seconds: 30),
  Duration maxConfirmedAge = const Duration(seconds: 90),
  Duration maxSeekAge = const Duration(seconds: 15),
  Duration seekTolerance = const Duration(seconds: 30),
}) {
  if (confirmedPos == null || confirmedAge == null) return null;
  // A stale confirmation (e.g. long pause) must not override the live
  // position — the collapse may be genuine elapsed-time state.
  if (confirmedAge > maxConfirmedAge) return null;
  // A tiny confirmed position carries no meaningful place to recover to.
  if (confirmedPos <= const Duration(seconds: 5)) return null;
  final drop = confirmedPos - pos;
  if (drop < minDrop) return null;
  // A recent user seek targeting near [pos] means the small position is
  // the user's own seek backwards landing — never clamp it back up.
  if (userSeekTarget != null &&
      userSeekAge != null &&
      userSeekAge <= maxSeekAge &&
      (userSeekTarget - pos).abs() <= seekTolerance) {
    return null;
  }
  return confirmedPos;
}

/// If [pos] is an implausible jump to ≈duration — i.e. the last confirmed
/// mid-file position was not near the end, yet [pos] is at/near the end far
/// faster than [playbackRate] could have covered that content distance —
/// returns that confirmed position as the recovery target. Returns null when
/// the position is a plausible result of actual playback.
///
/// Playback covers [playbackRate]× content per second of wall time, so a
/// spurious EOF (CDN byte-range failure during resume/open) has
/// wall-time << content-time/rate. Omitting the rate is the bug that froze the
/// progress bar near the end of every sped-up session: the confirmed position
/// stops refreshing inside the near-end window, so at 2x the remaining ~8% is
/// "impossible" at the 1x assumption and gets clamped back for the whole
/// finale (the bar sticks at ~92% while the video finishes).
///
/// Requiring a >10s content gap keeps the genuine end-of-movie case (last
/// confirmed position within seconds of the end) from being misread.
///
/// A user seek issued *after* the confirmation is user intent, not playback
/// distance: only the content played since that seek has to fit in the seek's
/// own age. Ignoring this made dragging the bar into the near-end window look
/// like a spurious EOF once the live position drifted more than 5s past the
/// seek target — the guard rewound the seek and the progress bar snapped back
/// while the video kept playing to its end.
Duration? implausibleEndJumpTarget({
  required Duration pos,
  required Duration duration,
  required Duration? confirmedPos,
  required Duration? confirmedAge,
  Duration? userSeekTarget,
  Duration? userSeekAge,
  double playbackRate = 1.0,
}) {
  if (userSeekTarget != null &&
      userSeekAge != null &&
      userSeekAge <= const Duration(seconds: 15) &&
      (pos - userSeekTarget).abs() <= const Duration(seconds: 5)) {
    return null;
  }

  if (confirmedPos == null || confirmedAge == null) return null;
  if (isPlaybackNearEnd(confirmedPos, duration)) return null;
  final contentGap = pos - confirmedPos;
  if (contentGap <= const Duration(seconds: 10)) return null;
  // Rates are clamped to positive values so a transient 0 from the player
  // cannot disable the guard.
  final rate = playbackRate.isFinite && playbackRate > 0 ? playbackRate : 1.0;

  // Content the elapsed wall time could have played at this rate...
  var plausiblePosition = confirmedPos + _scaledByRate(confirmedAge, rate);
  // ...plus a user seek issued after that confirmation. The seek jump itself
  // costs no wall time; only playback since the seek has to fit its age. A
  // seek issued before the confirmation is already reflected in
  // [confirmedPos], so it must not be counted twice.
  if (userSeekTarget != null &&
      userSeekAge != null &&
      userSeekAge < confirmedAge) {
    final positionAtSeek =
        confirmedPos + _scaledByRate(confirmedAge - userSeekAge, rate);
    final jumpStart = positionAtSeek > userSeekTarget
        ? positionAtSeek
        : userSeekTarget;
    plausiblePosition = jumpStart + _scaledByRate(userSeekAge, rate);
  }

  // The usual 3s jitter margin.
  if (pos <= plausiblePosition + const Duration(seconds: 3)) return null;
  return confirmedPos;
}

Duration _scaledByRate(Duration content, double rate) =>
    Duration(microseconds: (content.inMicroseconds * rate).round());
