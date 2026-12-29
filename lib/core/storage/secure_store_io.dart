import 'dart:io' show Platform;

import 'package:flutter/services.dart' show MethodChannel;

import 'secure_store.dart';
import 'windows_dpapi_store.dart';

/// Platform channel bridge to Android's KeyStore-backed [AndroidSecureStore].
class MethodChannelSecureStore implements SecureKeyValueStore {
  MethodChannelSecureStore([
    MethodChannel? channel,
  ]) : _channel = channel ?? const MethodChannel('media_client/secure_storage');

  final MethodChannel _channel;

  @override
  Future<String?> read(String key) =>
      _channel.invokeMethod<String>('read', <String, Object>{'key': key});

  @override
  Future<void> write(String key, String value) => _channel.invokeMethod<void>(
        'write',
        <String, Object>{'key': key, 'value': value},
      );

  @override
  Future<void> delete(String key) =>
      _channel.invokeMethod<void>('delete', <String, Object>{'key': key});
}

SecureKeyValueStore? createPlatformSecureStore() {
  if (Platform.isWindows) {
    return WindowsDpapiSecureStore();
  }
  if (Platform.isAndroid) {
    return MethodChannelSecureStore();
  }
  return null;
}
