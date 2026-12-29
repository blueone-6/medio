/// Guards the stall detector against declaring a cold-start open stalled.
///
/// mpv publishes its first `time-pos` (often ~1.4 s) as soon as the stream is
/// open, while the demuxer is still resolving the first byte range — netdisk
/// strm / CDN redirect chains can take well over the detector's 5 s window.
/// The first-frame watcher sees that position and hides the loading overlay,
/// so the stall check then sees "playback started" with a frozen position and
/// an empty cache, and re-opens the whole stream (production symptom: "已经起播
/// 了，还是出现重连", log 2026-11-12 23:35: pos=1418ms advance=0ms
/// buffering=true after 5s → re-open).
///
/// This gate keeps the detector waiting until the position has actually
/// advanced past the first-frame position, bounded by [grace] so a genuinely
/// stuck stream still recovers.
library;

/// Outcome of inspecting the first-frame position gate.
enum ColdStartVerdict {
  /// The position advanced past the first-frame position — normal monitoring.
  advancing,

  /// Still pinned at the first-frame position, inside the warm-up grace.
  warmingUp,

  /// Still pinned past the grace — a genuine stall; recovery may proceed.
  graceExpired,
}

/// Classifies a stall check against the position at which the first frame was
/// reported.
///
/// [pos] is the current position, [firstFramePos] the position observed when
/// the first frame settled, and [elapsedSinceFirstFrame] the wall-clock time
/// since then. [startupAdvance] is the progress that proves decoding continued
/// past the first-frame echo; [grace] bounds how long a cold-start buffer may
/// hold before recovery is allowed.
ColdStartVerdict inspectColdStartGate({
  required Duration pos,
  required Duration firstFramePos,
  required Duration elapsedSinceFirstFrame,
  Duration startupAdvance = const Duration(seconds: 1),
  Duration grace = const Duration(seconds: 20),
}) {
  if (pos - firstFramePos >= startupAdvance) return ColdStartVerdict.advancing;
  return elapsedSinceFirstFrame < grace
      ? ColdStartVerdict.warmingUp
      : ColdStartVerdict.graceExpired;
}
