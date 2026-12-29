/// Verifies that a user seek actually landed in the player.
///
/// The check runs [elapsed] wall-clock after the seek was requested, so the
/// comparison must use a *window*, not a fixed tolerance around the target:
/// a seek that landed at `target` keeps playing, and after [elapsed] seconds
/// (at up to 2x rate) the reported position is naturally
/// `target .. target + 2*elapsed`. Comparing the live position against the
/// bare target with a ±2 s tolerance misreads every successful seek that
/// played for more than ~2 s as "did not land" (observed in production logs:
/// seek→43 s, 5 s later position 47 s → false re-open).
///
/// A rejected seek stays at the pre-seek position, which lies far outside
/// the window (for any seek distance larger than the window itself).
///
/// The mirror-image mistake is just as expensive: mpv publishes the **seek
/// target** as `time-pos` the moment the seek is applied, while the demuxer is
/// still fetching the target byte range. A position pinned at the target is
/// therefore an echo of the request, not proof that playback resumed. Treating
/// it as landed lets the stall detector re-open the stream (observed in
/// production logs: seek to 539.497 s, 8 s later still exactly 539.497 s with
/// `buffering=true` → full re-open, twice). Landed therefore requires observed
/// **advancement past** the target.
library;

/// Whether a pending verification armed for [target] was superseded by a
/// newer user seek.
///
/// The verification timer captures the target of the seek that armed it, but
/// the position it inspects later reflects whichever seek happened *last*.
/// A newer user seek moves the position away from [target] legitimately;
/// letting the stale verification run would misread the new position as
/// "did not land" and trigger a disruptive re-open (observed in production
/// logs: slider seek to 182 s, keyboard +10 s seek landed at ~194 s, 2 s
/// later the stale verification saw pos=196 s vs target=182 s and re-opened
/// the stream at the wrong spot).
bool isStaleSeekVerification({
  required Duration target,
  required Duration? latestUserSeekTarget,
}) {
  return latestUserSeekTarget != null && latestUserSeekTarget != target;
}

/// Whether [pos] is consistent with a seek to [target] that landed **and
/// resumed decoding**.
///
/// A position pinned at (or below) [target] is mpv's seek echo — it says the
/// seek command was accepted, not that a frame at the target was decoded. Such
/// a seek is *not* landed yet; callers should keep waiting (see
/// [verifySeekResolution]) instead of re-opening a stream that is still
/// resolving. [landedAdvance] is the progress past the target that proves
/// decoding resumed.
///
/// [tolerance] absorbs keyframe-granularity landing offsets and timer jitter.
bool userSeekLanded({
  required Duration pos,
  required Duration target,
  required Duration elapsedSinceSeek,
  Duration tolerance = const Duration(seconds: 2),
  Duration landedAdvance = const Duration(seconds: 1),
}) {
  // Pinned at (or still behind) the target: the demuxer has not produced a
  // frame past the seek point yet. This is exactly the cold-CDN window in
  // which a re-open must not be triggered.
  if (pos < target + landedAdvance) return false;
  // Playback covers at most ~2x real time. A position far above that means the
  // seek was rejected and the *old* position kept advancing — reported as
  // "not landed" so the verifier re-opens at the requested target.
  final upper = target + elapsedSinceSeek * 2 + tolerance;
  return pos <= upper;
}

/// Whether a pending seek to [target] has not yet carried [pos] past it.
///
/// This is the "still waiting" predicate behind the in-player buffering pill:
/// mpv echoes the seek target as `time-pos` while the demuxer fetches the
/// target byte range, so the position has to advance past the target (by
/// [resolvedAdvance]) before the wait is over. Mirrors the landed rule in
/// [userSeekLanded], but ignores the upper bound: a stale/rejected target only
/// needs to stop suppressing the pill once playback moves past it.
bool isSeekResolutionPending({
  required Duration pos,
  required Duration target,
  Duration resolvedAdvance = const Duration(seconds: 1),
}) {
  return pos < target + resolvedAdvance;
}

/// Outcome of inspecting a user seek shortly after it was requested.
enum SeekResolutionVerdict {
  /// The seek landed at/near the target and kept playing — nothing to do.
  landed,

  /// The seek is plausibly still resolving (cold-CDN byte-range fetch in
  /// flight, or a queued seek that mpv has not applied yet) — keep waiting and
  /// re-check. Do **not** re-open the stream here: re-opening mid-resolution is
  /// what made every slow seek look like a "reconnect".
  keepWaiting,

  /// The seek is stuck past the point where it could still resolve — recover by
  /// re-opening the stream at the target.
  recover,
}

/// Decides what to do about a user seek [elapsedSinceSeek] after it was
/// requested.
///
/// Root problem this solves: seeking a remote strm / netdisk source forces mpv
/// to re-issue a byte-range request against a cold CDN edge, which can take
/// many seconds to resolve (and briefly leaves the reported position collapsed
/// or stuck at the pre-seek value). The previous behaviour treated "not landed
/// within ~5-8 s" as a hard failure and re-opened the whole stream — so *every*
/// slow-but-successful seek looked like a reconnect, and two seeks in a row
/// raced two re-opens into a playback failure.
///
/// This verdict keeps the seek **in place** while it is plausibly still
/// resolving and only falls back to a re-open when the seek has been stuck past
/// the grace with no sign of resolution.
///
/// - [buffering] is mpv's cache-empty flag: `true` while it is actively
///   fetching the seek target's byte range — the strongest "still resolving"
///   signal, so it earns the longer [resolveGrace]. This also covers the common
///   case where mpv already echoes the target as `time-pos` but has not
///   decoded a frame there yet.
/// - A position sitting at (or just below) the target is mpv's seek echo: the
///   command was accepted but no frame past the target has been decoded. A
///   cold byte-range fetch does **not** always set [buffering] (production:
///   resume at 90 s, position pinned at 90.465 s with `buffering=false`), so
///   the echo earns the long [resolveGrace] regardless of that flag. Only a
///   position far below the target (queued or rejected seek) gets the short
///   [minResolveWait].
SeekResolutionVerdict verifySeekResolution({
  required Duration pos,
  required Duration target,
  required Duration elapsedSinceSeek,
  required bool buffering,
  Duration tolerance = const Duration(seconds: 2),
  Duration resolveGrace = const Duration(seconds: 20),
  Duration minResolveWait = const Duration(seconds: 8),
  Duration landedAdvance = const Duration(seconds: 1),
}) {
  if (userSeekLanded(
    pos: pos,
    target: target,
    elapsedSinceSeek: elapsedSinceSeek,
    tolerance: tolerance,
    landedAdvance: landedAdvance,
  )) {
    return SeekResolutionVerdict.landed;
  }
  // Echo: the position sits at/near the target but has not carried past it by
  // [landedAdvance]. This is the target being echoed while the demuxer fetches
  // its byte range — give it the same grace as an explicit buffering wait,
  // because mpv does not reliably report buffering for these fetches. The
  // upper bound keeps a rejected *backward* seek (playback far ahead of the
  // target) on the short queued-seek window.
  final upper = target + elapsedSinceSeek * 2 + tolerance;
  if (pos >= target - tolerance && pos <= upper) {
    return elapsedSinceSeek < resolveGrace
        ? SeekResolutionVerdict.keepWaiting
        : SeekResolutionVerdict.recover;
  }
  // mpv is still fetching the cold byte range — the seek is genuinely in
  // flight. Keep waiting up to the grace; it usually lands well before then.
  if (buffering) {
    return elapsedSinceSeek < resolveGrace
        ? SeekResolutionVerdict.keepWaiting
        : SeekResolutionVerdict.recover;
  }
  // Far from the target and not buffering: the seek was queued or rejected.
  // Give the queued-seek case a brief window, then recover.
  return elapsedSinceSeek < minResolveWait
      ? SeekResolutionVerdict.keepWaiting
      : SeekResolutionVerdict.recover;
}
