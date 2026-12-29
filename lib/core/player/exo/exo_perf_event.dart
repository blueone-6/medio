/// Native ExoPlayer latency events (first frame / seek landing).
///
/// The Dart side cannot observe these directly: the loading overlay is driven
/// by position echoes, which arrive at [positionEventIntervalMs] granularity,
/// and `ready` means "buffered", not "visible". The video renderer knows the
/// real moment, so it emits it and the player screens turn it into perf spans.
class ExoPerfEvent {
  const ExoPerfEvent({
    required this.kind,
    required this.elapsedMs,
    this.position = Duration.zero,
    this.fromPosition,
    this.requestedPosition,
  });

  /// `first_frame` or `seek_landed`.
  final String kind;

  /// Native wall-clock since `setSource` (first frame) or since `seekTo`.
  final int elapsedMs;

  final Duration position;

  /// Position the player reported when the seek was requested.
  final Duration? fromPosition;

  /// Position the seek asked for.
  final Duration? requestedPosition;

  bool get isFirstFrame => kind == 'first_frame';
  bool get isSeekLanded => kind == 'seek_landed';
}
