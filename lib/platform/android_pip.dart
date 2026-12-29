import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../core/player/mini_window_geometry.dart';

/// Dart bridge to Android's native Picture-in-Picture (PiP) API hosted on
/// `MainActivity` via `media_client/pip`.
///
/// Safe no-op on non-Android platforms and inside widget tests.
abstract final class AndroidPip {
  static const MethodChannel _channel = MethodChannel('media_client/pip');
  static final StreamController<bool> _pipController =
      StreamController<bool>.broadcast();
  static bool _handlerRegistered = false;
  static bool _isInPip = false;

  static bool get isInPip => _isInPip;

  static Stream<bool> get onPipModeChanged {
    _ensureHandler();
    return _pipController.stream;
  }

  static void _ensureHandler() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPipChanged') {
        final active = call.arguments == true;
        _isInPip = active;
        if (!_pipController.isClosed) {
          _pipController.add(active);
        }
      }
    });
  }

  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  /// Whether this Android device supports PiP (API 26+, FEATURE_PICTURE_IN_PICTURE,
  /// and not running on Android TV).
  static Future<bool> isSupported() async {
    if (!_isAndroid) return false;
    _ensureHandler();
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Enters Android Picture-in-Picture mode with a safely clamped aspect ratio.
  static Future<bool> enterPip({
    int? videoWidth,
    int? videoHeight,
  }) async {
    if (!_isAndroid) return false;
    _ensureHandler();
    final ratio = computeAndroidPipAspectRatio(
      videoWidth: videoWidth,
      videoHeight: videoHeight,
    );
    try {
      return await _channel.invokeMethod<bool>('enterPip', {
            'aspectWidth': ratio.width,
            'aspectHeight': ratio.height,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Enables or disables automatic PiP entry when the user leaves the app
  /// (Home gesture / button) while actively watching.
  static Future<void> setAutoEnter({
    required bool enabled,
    int? videoWidth,
    int? videoHeight,
  }) async {
    if (!_isAndroid) return;
    _ensureHandler();
    final ratio = computeAndroidPipAspectRatio(
      videoWidth: videoWidth,
      videoHeight: videoHeight,
    );
    try {
      await _channel.invokeMethod<void>('setAutoEnter', {
        'enabled': enabled,
        'aspectWidth': ratio.width,
        'aspectHeight': ratio.height,
      });
    } catch (_) {}
  }
}
