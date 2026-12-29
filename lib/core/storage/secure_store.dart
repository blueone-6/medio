import 'secure_store_stub.dart'
    if (dart.library.io) 'secure_store_io.dart' as platform;

/// Minimal key-value interface backed by OS-level encrypted storage
/// (Windows DPAPI via Crypt32.dll, Android KeyStore AES-256-GCM).
abstract interface class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Creates the native OS-backed [SecureKeyValueStore] for the current platform,
/// or returns `null` when the platform has no native implementation.
SecureKeyValueStore? createPlatformSecureStore() =>
    platform.createPlatformSecureStore();
