import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;

/// Builds the Emby/Jellyfin [DeviceProfile] sent with `PlaybackInfo`.
///
/// Android uses a conservative audio profile (no TrueHD/DTS-HD direct play).
/// Video stays direct-play capable — Android TV uses ExoPlayer hard decode;
/// phone/desktop use mpv. Server transcoding is not required for 4K direct play.
Map<String, dynamic> buildEmbyDeviceProfile({bool? android}) {
  final onAndroid =
      android ?? (defaultTargetPlatform == TargetPlatform.android);
  return onAndroid ? _androidMpvProfile() : _desktopMpvProfile();
}

List<Map<String, dynamic>> _sharedSubtitleProfiles() => [
      {'Format': 'srt', 'Method': 'External'},
      {'Format': 'ass', 'Method': 'External'},
      {'Format': 'ssa', 'Method': 'External'},
      {'Format': 'vtt', 'Method': 'External'},
      {'Format': 'subrip', 'Method': 'Embed'},
      {'Format': 'srt', 'Method': 'Embed'},
      {'Format': 'ass', 'Method': 'Embed'},
      {'Format': 'ssa', 'Method': 'Embed'},
      {'Format': 'vtt', 'Method': 'Embed'},
      {'Format': 'mov_text', 'Method': 'Embed'},
      {'Format': 'pgssub', 'Method': 'Embed'},
      {'Format': 'dvdsub', 'Method': 'Embed'},
      {'Format': 'dvbsub', 'Method': 'Embed'},
    ];

Map<String, dynamic> _androidMpvProfile() {
  // 完整声明现代客户端直出解码能力（含 FFmpeg 软解扩展的 AC3/EAC3/DTS/TrueHD），
  // 防止 Emby 误判为不支持 DirectPlay 而触发轻流量 VPS 服务端转码 / Remux。
  const videoCodecs = 'h264,hevc,vp9,av1,mpeg2video,mpeg4,vc1';
  const audioCodecs =
      'aac,ac3,eac3,mp3,opus,flac,vorbis,alac,dts,dca,truehd,mlp,pcm_s16le,pcm_s24le,ac4';

  return {
    'Name': 'Media Client Android',
    'MaxStaticBitrate': 999999999,
    'MaxStreamingBitrate': 999999999,
    'MusicStreamingTranscodingBitrate': 384000,
    'DirectPlayProfiles': [
      {
        'Container': 'mp4,m4v,mov,mkv,ts,mpegts,m2ts,webm,avi',
        'Type': 'Video',
        'VideoCodec': videoCodecs,
        'AudioCodec': audioCodecs,
      },
      {
        'Container': 'mp3,aac,flac,ogg,wav,m4a',
        'Type': 'Audio',
        'AudioCodec': audioCodecs,
      },
    ],
    'TranscodingProfiles': [],
    'CodecProfiles': [],
    'ContainerProfiles': [],
    'SubtitleProfiles': _sharedSubtitleProfiles(),
  };
}

Map<String, dynamic> _desktopMpvProfile() {
  const videoCodecs = 'h264,hevc,vp9,av1,mpeg2video,mpeg4,vc1';
  const audioCodecs =
      'aac,ac3,eac3,mp3,opus,flac,vorbis,alac,dts,dca,truehd,mlp,pcm_s16le,pcm_s24le,ac4';

  return {
    'Name': 'Media Client',
    'MaxStaticBitrate': 999999999,
    'MaxStreamingBitrate': 999999999,
    'MusicStreamingTranscodingBitrate': 192000,
    'DirectPlayProfiles': [
      {
        'Container': 'mp4,m4v,mov,mkv,ts,mpegts,m2ts,webm,avi',
        'Type': 'Video',
        'VideoCodec': videoCodecs,
        'AudioCodec': audioCodecs,
      },
      {
        'Container': 'mp3,aac,flac,ogg,wav,m4a',
        'Type': 'Audio',
        'AudioCodec': audioCodecs,
      },
    ],
    'TranscodingProfiles': [],
    'CodecProfiles': [],
    'ContainerProfiles': [],
    'SubtitleProfiles': _sharedSubtitleProfiles(),
  };
}
