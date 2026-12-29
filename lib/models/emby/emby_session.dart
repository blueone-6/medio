/// Emby Session Remote Control 容错模型（`/Sessions`）。
///
/// 用于手机/桌面端发现同服务器在线的客厅电视或其他可遥控 Emby 客户端，
/// 支持一键投播（`/Sessions/{id}/Playing`）与掌上遥控（播放控制、快进、选集、切音轨/字幕）。
class EmbySessionMediaStream {
  const EmbySessionMediaStream({
    required this.index,
    required this.type,
    required this.displayTitle,
    this.language,
    this.codec,
    this.isDefault = false,
    this.isExternal = false,
  });

  final int index;
  final String type;
  final String displayTitle;
  final String? language;
  final String? codec;
  final bool isDefault;
  final bool isExternal;

  bool get isAudio => type.toLowerCase() == 'audio';
  bool get isSubtitle => type.toLowerCase() == 'subtitle';

  factory EmbySessionMediaStream.fromJson(Map<String, dynamic> json) {
    final index = _asInt(json['Index'] ?? json['index']) ?? -1;
    final type = _asStr(json['Type'] ?? json['type']);
    final lang = _asNullableStr(json['Language'] ?? json['language']);
    final codec = _asNullableStr(json['Codec'] ?? json['codec']);
    final title = _asNullableStr(
          json['DisplayTitle'] ?? json['displayTitle'] ?? json['Title'],
        ) ??
        [
          if (lang != null) lang.toUpperCase(),
          if (codec != null) codec.toUpperCase(),
        ].join(' · ');

    return EmbySessionMediaStream(
      index: index,
      type: type,
      displayTitle: title.isNotEmpty ? title : '轨道 #$index',
      language: lang,
      codec: codec,
      isDefault: json['IsDefault'] == true || json['isDefault'] == true,
      isExternal: json['IsExternal'] == true || json['isExternal'] == true,
    );
  }
}

class EmbySessionNowPlaying {
  const EmbySessionNowPlaying({
    required this.id,
    required this.name,
    required this.type,
    this.seriesName,
    this.seasonName,
    this.parentIndexNumber,
    this.indexNumber,
    this.runTimeTicks,
    this.mediaStreams = const [],
  });

  final String id;
  final String name;
  final String type;
  final String? seriesName;
  final String? seasonName;
  final int? parentIndexNumber;
  final int? indexNumber;
  final int? runTimeTicks;
  final List<EmbySessionMediaStream> mediaStreams;

  List<EmbySessionMediaStream> get audioStreams =>
      mediaStreams.where((s) => s.isAudio && s.index >= 0).toList();

  List<EmbySessionMediaStream> get subtitleStreams =>
      mediaStreams.where((s) => s.isSubtitle && s.index >= 0).toList();

  String get displayTitle {
    if (type == 'Episode' && seriesName?.trim().isNotEmpty == true) {
      final s = parentIndexNumber;
      final e = indexNumber;
      final epTag = (s != null && e != null)
          ? 'S${s.toString().padLeft(2, '0')}E${e.toString().padLeft(2, '0')}'
          : (e != null ? 'E${e.toString().padLeft(2, '0')}' : '');
      if (epTag.isNotEmpty) {
        return '${seriesName!.trim()} · $epTag';
      }
      return '${seriesName!.trim()} · $name';
    }
    return name;
  }

  String? get episodeSubtitle {
    if (type == 'Episode' &&
        seriesName?.trim().isNotEmpty == true &&
        name.trim().isNotEmpty) {
      return name.trim();
    }
    return null;
  }

  factory EmbySessionNowPlaying.fromJson(Map<String, dynamic> json) {
    final rawStreams = json['MediaStreams'] ?? json['mediaStreams'];
    final streams = <EmbySessionMediaStream>[];
    if (rawStreams is List) {
      for (final s in rawStreams) {
        if (s is Map) {
          streams.add(
            EmbySessionMediaStream.fromJson(Map<String, dynamic>.from(s)),
          );
        }
      }
    }
    return EmbySessionNowPlaying(
      id: _asStr(json['Id'] ?? json['id']),
      name: _asStr(json['Name'] ?? json['name']),
      type: _asStr(json['Type'] ?? json['type']),
      seriesName: _asNullableStr(json['SeriesName'] ?? json['seriesName']),
      seasonName: _asNullableStr(json['SeasonName'] ?? json['seasonName']),
      parentIndexNumber:
          _asInt(json['ParentIndexNumber'] ?? json['parentIndexNumber']),
      indexNumber: _asInt(json['IndexNumber'] ?? json['indexNumber']),
      runTimeTicks: _asInt(json['RunTimeTicks'] ?? json['runTimeTicks']),
      mediaStreams: streams,
    );
  }
}

class EmbySessionPlayState {
  const EmbySessionPlayState({
    this.positionTicks,
    this.isPaused = false,
    this.isMuted = false,
    this.volumeLevel,
    this.audioStreamIndex,
    this.subtitleStreamIndex,
    this.canSeek = true,
  });

  final int? positionTicks;
  final bool isPaused;
  final bool isMuted;
  final int? volumeLevel;
  final int? audioStreamIndex;
  final int? subtitleStreamIndex;
  final bool canSeek;

  factory EmbySessionPlayState.fromJson(Map<String, dynamic> json) {
    return EmbySessionPlayState(
      positionTicks: _asInt(json['PositionTicks'] ?? json['positionTicks']),
      isPaused: json['IsPaused'] == true || json['isPaused'] == true,
      isMuted: json['IsMuted'] == true || json['isMuted'] == true,
      volumeLevel: _asInt(json['VolumeLevel'] ?? json['volumeLevel']),
      audioStreamIndex:
          _asInt(json['AudioStreamIndex'] ?? json['audioStreamIndex']),
      subtitleStreamIndex:
          _asInt(json['SubtitleStreamIndex'] ?? json['subtitleStreamIndex']),
      canSeek: json['CanSeek'] != false && json['canSeek'] != false,
    );
  }
}

class EmbySession {
  const EmbySession({
    required this.id,
    required this.deviceId,
    required this.deviceName,
    required this.client,
    this.userName,
    this.applicationVersion,
    this.supportsRemoteControl = false,
    this.isActive = false,
    this.lastActivityDate,
    this.nowPlayingItem,
    this.playState,
  });

  final String id;
  final String deviceId;
  final String deviceName;
  final String client;
  final String? userName;
  final String? applicationVersion;
  final bool supportsRemoteControl;
  final bool isActive;
  final DateTime? lastActivityDate;
  final EmbySessionNowPlaying? nowPlayingItem;
  final EmbySessionPlayState? playState;

  bool get isPlaying => nowPlayingItem != null && nowPlayingItem!.id.isNotEmpty;

  String get displayName {
    final dn = deviceName.trim();
    if (dn.isNotEmpty) return dn;
    final cl = client.trim();
    if (cl.isNotEmpty) return cl;
    return 'Emby 设备';
  }

  /// 启发式识别客厅电视 / 盒子设备，在投播列表中置顶显示。
  bool get isLikelyTv {
    final text = '$deviceName $client'.toLowerCase();
    const keywords = [
      'tv',
      'androidtv',
      'appletv',
      'shield',
      'fire',
      'sony',
      'bravia',
      'lg',
      'samsung',
      'xiaomi',
      'hisense',
      'tcl',
      'dangbei',
      'kodi',
      'infuse',
      '客厅',
      '电视',
      '投影',
    ];
    return keywords.any(text.contains);
  }

  factory EmbySession.fromJson(Map<String, dynamic> json) {
    final rawItem = json['NowPlayingItem'] ?? json['nowPlayingItem'];
    final rawPlayState = json['PlayState'] ?? json['playState'];
    final rawLast = _asNullableStr(
      json['LastActivityDate'] ?? json['lastActivityDate'],
    );
    return EmbySession(
      id: _asStr(json['Id'] ?? json['id']),
      deviceId: _asStr(json['DeviceId'] ?? json['deviceId']),
      deviceName: _asStr(json['DeviceName'] ?? json['deviceName']),
      client: _asStr(json['Client'] ?? json['client']),
      userName: _asNullableStr(json['UserName'] ?? json['userName']),
      applicationVersion: _asNullableStr(
        json['ApplicationVersion'] ?? json['applicationVersion'],
      ),
      supportsRemoteControl: json['SupportsRemoteControl'] == true ||
          json['supportsRemoteControl'] == true,
      isActive: json['IsActive'] == true || json['isActive'] == true,
      lastActivityDate: rawLast != null ? DateTime.tryParse(rawLast) : null,
      nowPlayingItem: rawItem is Map
          ? EmbySessionNowPlaying.fromJson(Map<String, dynamic>.from(rawItem))
          : null,
      playState: rawPlayState is Map
          ? EmbySessionPlayState.fromJson(
              Map<String, dynamic>.from(rawPlayState),
            )
          : null,
    );
  }
}

/// 筛选可远程控制的在线会话（排除本机），并按「电视设备优先 → 正在播放优先 → 最近活跃」排序。
List<EmbySession> filterControllableSessions(
  List<EmbySession> raw, {
  String? excludeDeviceId,
}) {
  final ex = excludeDeviceId?.trim();
  final list = raw.where((s) {
    if (s.id.trim().isEmpty) return false;
    if (!s.supportsRemoteControl) return false;
    if (ex != null && ex.isNotEmpty && s.deviceId.trim() == ex) return false;
    return true;
  }).toList();

  list.sort((a, b) {
    if (a.isLikelyTv != b.isLikelyTv) return a.isLikelyTv ? -1 : 1;
    if (a.isPlaying != b.isPlaying) return a.isPlaying ? -1 : 1;
    if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
    final ta = a.lastActivityDate;
    final tb = b.lastActivityDate;
    if (ta != null && tb != null) return tb.compareTo(ta);
    if (ta != null) return -1;
    if (tb != null) return 1;
    return a.displayName.compareTo(b.displayName);
  });
  return list;
}

/// 将 Emby ticks（10,000,000 ticks/秒）格式化为 `mm:ss` 或 `h:mm:ss`。
String formatEmbyTicks(int? ticks) {
  if (ticks == null || ticks <= 0) return '00:00';
  final totalSec = (ticks / 10000000).floor();
  final hours = totalSec ~/ 3600;
  final mins = (totalSec % 3600) ~/ 60;
  final secs = totalSec % 60;
  final mm = mins.toString().padLeft(2, '0');
  final ss = secs.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:$mm:$ss';
  return '$mm:$ss';
}

String _asStr(dynamic v) => v == null ? '' : v.toString().trim();

String? _asNullableStr(dynamic v) {
  final s = _asStr(v);
  return s.isEmpty ? null : s;
}

int? _asInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}
