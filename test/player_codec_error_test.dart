import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/player_codec_error.dart';
import 'package:media_client/core/player/player_video_controller_config.dart';

void main() {
  group('isNonFatalHwdecProbeError', () {
    test('treats transient mpv vd hwdec probe failure as non-fatal', () {
      expect(isNonFatalHwdecProbeError('Could not open codec.'), isTrue);
      expect(isNonFatalHwdecProbeError('Could not open codec'), isTrue);
      expect(
        isNonFatalHwdecProbeError(
          'Failed setup for format cuda: hwaccel initialisation returned error.',
        ),
        isTrue,
      );
    });

    test('does not swallow fatal decoder init failures or network errors', () {
      expect(
        isNonFatalHwdecProbeError(
          "Failed to initialize a decoder for codec 'truehd'.",
        ),
        isFalse,
      );
      expect(isNonFatalHwdecProbeError('Failed to open stream'), isFalse);
    });
  });

  group('videoControllerConfiguration', () {
    test('uses auto-safe on desktop when hardware decoding is enabled', () {
      final cfg = videoControllerConfiguration(hardwareDecoding: true);
      expect(cfg.hwdec, 'auto-safe');
      expect(cfg.enableHardwareAcceleration, isTrue);

      final sw = videoControllerConfiguration(hardwareDecoding: false);
      expect(sw.hwdec, 'no');
      expect(sw.enableHardwareAcceleration, isFalse);
    });
  });

  group('isRecoverablePlayerCodecError', () {
    test('detects mpv decoder init failures', () {
      expect(
        isRecoverablePlayerCodecError(
          "Failed to initialize a decoder for codec 'truehd'.",
        ),
        isTrue,
      );
    });

    test('ignores generic network errors', () {
      expect(
        isRecoverablePlayerCodecError('tcp: connection reset'),
        isFalse,
      );
    });
  });

  group('playerCodecErrorFinalMessage', () {
    test('maps TrueHD to user-facing copy', () {
      expect(
        playerCodecErrorFinalMessage(
          "Failed to initialize a decoder for codec 'truehd'.",
        ),
        contains('音频格式'),
      );
    });
  });
}
