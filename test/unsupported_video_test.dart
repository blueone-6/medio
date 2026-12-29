import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/unsupported_video.dart';

void main() {
  group('isDolbyVisionVideo', () {
    test('detects Emby videoRange values', () {
      expect(isDolbyVisionVideo(videoRange: 'DolbyVision'), isTrue);
      expect(isDolbyVisionVideo(videoRange: 'DOLBYVISION'), isTrue);
      expect(isDolbyVisionVideo(videoRange: 'Dolby Vision'), isTrue);
      expect(isDolbyVisionVideo(videoRange: 'DV'), isTrue);
    });

    test('detects Dolby Vision fourcc in videoCodec', () {
      expect(isDolbyVisionVideo(videoCodec: 'dvhe'), isTrue);
      expect(isDolbyVisionVideo(videoCodec: 'dvh1'), isTrue);
      expect(isDolbyVisionVideo(videoCodec: 'dav1'), isTrue);
    });

    test('does not flag HDR10 / HLG / HEVC', () {
      expect(isDolbyVisionVideo(videoRange: 'HDR10'), isFalse);
      expect(isDolbyVisionVideo(videoRange: 'HLG'), isFalse);
      expect(isDolbyVisionVideo(videoRange: 'SDR', videoCodec: 'hevc'), isFalse);
      expect(isDolbyVisionVideo(), isFalse);
    });
  });

  group('unsupportedVideoMessage', () {
    test('explains a missing Dolby Vision decoder', () {
      final msg = unsupportedVideoMessage(videoRange: 'DolbyVision');
      expect(msg, contains('杜比视界'));
      expect(msg, contains('没有'));
      expect(msg, isNot(contains('HDR10')));
    });

    test('uses the runtime codec when metadata is missing', () {
      final msg = unsupportedVideoMessage(
        runtimeCodec: 'video/dolby-vision/dvh1.05',
      );
      expect(msg, contains('杜比视界'));
    });

    test('names an unknown unsupported codec', () {
      final msg = unsupportedVideoMessage(runtimeCodec: 'video/av01');
      expect(msg, contains('video/av01'));
      expect(msg, isNot(contains('杜比视界')));
    });
  });
}
