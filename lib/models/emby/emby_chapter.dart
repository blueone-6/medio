/// Emby / Jellyfin chapter or intro/credits marker entry (`ChapterInfoDto`).
class EmbyChapter {
  const EmbyChapter({
    required this.startPositionTicks,
    this.name,
    this.markerType,
    this.imageTag,
    this.chapterIndex,
  });

  final int startPositionTicks;
  final String? name;

  /// Emby 4.8+ / Jellyfin marker type: `Chapter`, `IntroStart`, `IntroEnd`,
  /// `CreditsStart`, etc. May be omitted on older servers.
  final String? markerType;
  final String? imageTag;

  /// Original 0-based index in Emby's `Chapters` JSON array (required by
  /// `/Items/{Id}/Images/Chapter/{index}`).
  final int? chapterIndex;

  Duration get startPosition => Duration(microseconds: startPositionTicks ~/ 10);

  /// Whether the server reports a thumbnail for this chapter.
  bool get hasImage =>
      imageTag != null && imageTag!.isNotEmpty && chapterIndex != null;

  /// Human-readable title for timeline tooltips and seek OSDs.
  ///
  /// Drops bare timestamp labels like `00:05:00` that duplicate the clock readout.
  String? get displayTitle {
    final raw = name?.trim();
    if (raw != null && raw.isNotEmpty && !_bareTimestampPattern.hasMatch(raw)) {
      return raw;
    }
    if (isIntroStart) return '片头';
    if (isIntroEnd) return '正片';
    if (isCreditsStart) return '片尾';
    return null;
  }

  static final RegExp _bareTimestampPattern =
      RegExp(r'^\d{1,2}:\d{2}(:\d{2}(\.\d+)?)?$');

  String get _normalizedMarkerType => (markerType ?? '').trim().toLowerCase();

  String get _normalizedName => (name ?? '').trim().toLowerCase();

  bool get _isGenericChapterMarker =>
      _normalizedMarkerType.isEmpty || _normalizedMarkerType == 'chapter';

  bool get isIntroStart {
    if (_normalizedMarkerType == 'introstart' ||
        _normalizedMarkerType == 'intro_start') {
      return true;
    }
    if (!_isGenericChapterMarker) return false;
    final n = _normalizedName;
    if (n.isEmpty) return false;
    return n == 'intro' ||
        n == 'opening' ||
        n == 'op' ||
        n.startsWith('intro ') ||
        n.startsWith('opening ') ||
        n.startsWith('op ') ||
        n.contains('片头');
  }

  bool get isIntroEnd =>
      _normalizedMarkerType == 'introend' ||
      _normalizedMarkerType == 'intro_end';

  bool get isCreditsStart {
    if (_normalizedMarkerType == 'creditsstart' ||
        _normalizedMarkerType == 'credits_start' ||
        _normalizedMarkerType == 'outrostart' ||
        _normalizedMarkerType == 'outro_start') {
      return true;
    }
    if (!_isGenericChapterMarker) return false;
    final n = _normalizedName;
    if (n.isEmpty) return false;
    return n == 'credits' ||
        n == 'outro' ||
        n == 'ending' ||
        n == 'ed' ||
        n == 'end credits' ||
        n.startsWith('credits ') ||
        n.startsWith('outro ') ||
        n.startsWith('ending ') ||
        n.startsWith('ed ') ||
        n.contains('片尾');
  }

  factory EmbyChapter.fromJson(Map<String, dynamic> json, {int? index}) {
    final rawTicks = json['StartPositionTicks'] ?? json['startPositionTicks'];
    int ticks = 0;
    if (rawTicks is num) {
      ticks = rawTicks.toInt();
    } else if (rawTicks is String) {
      ticks = int.tryParse(rawTicks.trim()) ?? 0;
    }
    if (ticks < 0) ticks = 0;

    final rawName = json['Name'] ?? json['name'];
    final rawMarker = json['MarkerType'] ?? json['markerType'];
    final rawImageTag = json['ImageTag'] ?? json['imageTag'];

    return EmbyChapter(
      startPositionTicks: ticks,
      name: _cleanStr(rawName),
      markerType: _cleanStr(rawMarker),
      imageTag: _cleanStr(rawImageTag),
      chapterIndex: index,
    );
  }

  static String? _cleanStr(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    return s.isEmpty ? null : s;
  }
}
