/// Detection and user-facing copy for video the device cannot decode.
///
/// Media3 silently drops a video track when no renderer supports it: audio
/// keeps playing, the player state stays READY, and the user stares at a black
/// frame. The common cause is Dolby Vision Profile 5 on a device without a
/// `video/dolby-vision` decoder, whose IPTPQc2 base layer is not backward
/// compatible. Keeping the detection pure makes it testable without a device.
library;

/// True when [videoRange] / [videoCodec] describe Dolby Vision content.
bool isDolbyVisionVideo({String? videoRange, String? videoCodec}) {
  final range = (videoRange ?? '').trim().toLowerCase();
  if (range.contains('dolbyvision') ||
      range.contains('dolby vision') ||
      range == 'dv') {
    return true;
  }
  final codec = (videoCodec ?? '').trim().toLowerCase();
  return codec.contains('dvhe') ||
      codec.contains('dvh1') ||
      codec.contains('dav1');
}

/// True when a runtime codec description (mime/fourcc) is Dolby Vision.
bool isDolbyVisionRuntimeCodec(String? runtimeCodec) {
  final codec = (runtimeCodec ?? '').toLowerCase();
  return codec.contains('dolby-vision') ||
      codec.contains('dolbyvision') ||
      codec.contains('dvhe') ||
      codec.contains('dvh1');
}

/// Copy for the player error surface when no video track can be rendered.
///
/// [videoRange] / [videoCodec] come from Emby metadata; [runtimeCodec] is the
/// native track description from the `video_unsupported` event, when present.
/// Never returns null: every unsupported-video case gets an explanation instead
/// of a silent black screen.
String unsupportedVideoMessage({
  String? videoRange,
  String? videoCodec,
  String? runtimeCodec,
}) {
  final dolbyVision = isDolbyVisionVideo(
        videoRange: videoRange,
        videoCodec: videoCodec,
      ) ||
      isDolbyVisionRuntimeCodec(runtimeCodec);
  if (dolbyVision) {
    return '这台设备没有杜比视界（Dolby Vision）解码器，只能播放声音、无法显示画面。\n\n'
        '请改用支持杜比视界的手机或电视播放，或选择非杜比视界的片源版本。';
  }
  final name = (runtimeCodec ?? '').trim();
  final suffix = name.isEmpty ? '' : '（$name）';
  return '这台设备没有该视频编码的解码器$suffix，无法显示画面。';
}
