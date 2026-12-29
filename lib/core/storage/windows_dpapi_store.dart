import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'secure_store.dart';

/// Win32 `DATA_BLOB` (`CRYPTOAPI_BLOB`) layout.
final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;

  external Pointer<Uint8> pbData;
}

typedef _LocalAllocNative = Pointer<Void> Function(Uint32 uFlags, Size uBytes);
typedef _LocalAllocDart = Pointer<Void> Function(int uFlags, int uBytes);

typedef _LocalFreeNative = Pointer<Void> Function(Pointer<Void> hMem);
typedef _LocalFreeDart = Pointer<Void> Function(Pointer<Void> hMem);

typedef _CryptProtectDataNative = Int32 Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Void> szDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  Uint32 dwFlags,
  Pointer<_DataBlob> pDataOut,
);
typedef _CryptProtectDataDart = int Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Void> szDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  int dwFlags,
  Pointer<_DataBlob> pDataOut,
);

typedef _CryptUnprotectDataNative = Int32 Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Void> ppszDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  Uint32 dwFlags,
  Pointer<_DataBlob> pDataOut,
);
typedef _CryptUnprotectDataDart = int Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Void> ppszDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  int dwFlags,
  Pointer<_DataBlob> pDataOut,
);

/// Low-level Windows DPAPI (`Crypt32.dll`) encryptor bound to the current
/// Windows user session. Zero external C++/ATL dependencies required.
class WindowsDpapiCipher {
  WindowsDpapiCipher._()
      : _kernel32 = DynamicLibrary.open('kernel32.dll'),
        _crypt32 = DynamicLibrary.open('crypt32.dll') {
    _localAlloc =
        _kernel32.lookupFunction<_LocalAllocNative, _LocalAllocDart>('LocalAlloc');
    _localFree =
        _kernel32.lookupFunction<_LocalFreeNative, _LocalFreeDart>('LocalFree');
    _cryptProtectData = _crypt32
        .lookupFunction<_CryptProtectDataNative, _CryptProtectDataDart>(
      'CryptProtectData',
    );
    _cryptUnprotectData = _crypt32
        .lookupFunction<_CryptUnprotectDataNative, _CryptUnprotectDataDart>(
      'CryptUnprotectData',
    );
  }

  static WindowsDpapiCipher? _instance;
  static WindowsDpapiCipher get instance => _instance ??= WindowsDpapiCipher._();

  static const int _lptr = 0x0040; // LMEM_FIXED | LMEM_ZEROINIT
  static const int _cryptProtectUiForbidden = 0x1;

  /// Application-scoped entropy mixed into DPAPI key derivation.
  static final Uint8List _appEntropy =
      Uint8List.fromList(utf8.encode('com.medio.app.dpapi.v1'));

  final DynamicLibrary _kernel32;
  final DynamicLibrary _crypt32;
  late final _LocalAllocDart _localAlloc;
  late final _LocalFreeDart _localFree;
  late final _CryptProtectDataDart _cryptProtectData;
  late final _CryptUnprotectDataDart _cryptUnprotectData;

  /// Encrypts [plaintext] bytes using Windows DPAPI for the current user.
  Uint8List protect(Uint8List plaintext) {
    final inBuf = _allocBytes(plaintext);
    final entropyBuf = _allocBytes(_appEntropy);
    final inBlob = _allocBlob(plaintext.length, inBuf);
    final entropyBlob = _allocBlob(_appEntropy.length, entropyBuf);
    final outBlob = _allocEmptyBlob();
    try {
      final ok = _cryptProtectData(
        inBlob,
        nullptr,
        entropyBlob,
        nullptr,
        nullptr,
        _cryptProtectUiForbidden,
        outBlob,
      );
      if (ok == 0) {
        throw StateError('DPAPI CryptProtectData failed');
      }
      final outLen = outBlob.ref.cbData;
      final outPtr = outBlob.ref.pbData;
      if (outLen <= 0 || outPtr == nullptr) {
        throw StateError('DPAPI CryptProtectData returned empty buffer');
      }
      return Uint8List.fromList(outPtr.asTypedList(outLen));
    } finally {
      if (outBlob.ref.pbData != nullptr) {
        _localFree(outBlob.ref.pbData.cast<Void>());
      }
      _localFree(outBlob.cast<Void>());
      _localFree(entropyBlob.cast<Void>());
      _localFree(inBlob.cast<Void>());
      _zeroAndFree(entropyBuf, _appEntropy.length);
      _zeroAndFree(inBuf, plaintext.length);
    }
  }

  /// Decrypts [ciphertext] bytes previously produced by [protect].
  Uint8List unprotect(Uint8List ciphertext) {
    final inBuf = _allocBytes(ciphertext);
    final entropyBuf = _allocBytes(_appEntropy);
    final inBlob = _allocBlob(ciphertext.length, inBuf);
    final entropyBlob = _allocBlob(_appEntropy.length, entropyBuf);
    final outBlob = _allocEmptyBlob();
    try {
      final ok = _cryptUnprotectData(
        inBlob,
        nullptr,
        entropyBlob,
        nullptr,
        nullptr,
        _cryptProtectUiForbidden,
        outBlob,
      );
      if (ok == 0) {
        throw StateError('DPAPI CryptUnprotectData failed');
      }
      final outLen = outBlob.ref.cbData;
      final outPtr = outBlob.ref.pbData;
      if (outPtr == nullptr) {
        throw StateError('DPAPI CryptUnprotectData returned null buffer');
      }
      final copy = Uint8List.fromList(outPtr.asTypedList(outLen));
      _zeroAndFree(outPtr, outLen);
      outBlob.ref.pbData = nullptr;
      return copy;
    } finally {
      if (outBlob.ref.pbData != nullptr) {
        _localFree(outBlob.ref.pbData.cast<Void>());
      }
      _localFree(outBlob.cast<Void>());
      _localFree(entropyBlob.cast<Void>());
      _localFree(inBlob.cast<Void>());
      _zeroAndFree(entropyBuf, _appEntropy.length);
      _localFree(inBuf.cast<Void>());
    }
  }

  Pointer<Uint8> _allocBytes(Uint8List bytes) {
    final allocSize = bytes.isEmpty ? 1 : bytes.length;
    final ptr = _localAlloc(_lptr, allocSize).cast<Uint8>();
    if (ptr == nullptr) {
      throw StateError('LocalAlloc failed ($allocSize bytes)');
    }
    if (bytes.isNotEmpty) {
      ptr.asTypedList(bytes.length).setAll(0, bytes);
    }
    return ptr;
  }

  Pointer<_DataBlob> _allocBlob(int length, Pointer<Uint8> data) {
    final blob = _allocEmptyBlob();
    blob.ref.cbData = length;
    blob.ref.pbData = data;
    return blob;
  }

  Pointer<_DataBlob> _allocEmptyBlob() {
    final ptr = _localAlloc(_lptr, sizeOf<_DataBlob>()).cast<_DataBlob>();
    if (ptr == nullptr) {
      throw StateError('LocalAlloc failed for DATA_BLOB');
    }
    return ptr;
  }

  void _zeroAndFree(Pointer<Uint8> ptr, int length) {
    if (ptr == nullptr) return;
    if (length > 0) {
      ptr.asTypedList(length).fillRange(0, length, 0);
    }
    _localFree(ptr.cast<Void>());
  }
}

/// File-backed Windows [SecureKeyValueStore] where every value is encrypted
/// with Windows DPAPI ([WindowsDpapiCipher]) and persisted atomically.
class WindowsDpapiSecureStore implements SecureKeyValueStore {
  WindowsDpapiSecureStore({
    Future<Directory> Function()? directoryProvider,
    WindowsDpapiCipher? cipher,
  })  : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory,
        _cipher = cipher ?? WindowsDpapiCipher.instance;

  static const _fileName = 'medio_secure_store.json';

  final Future<Directory> Function() _directoryProvider;
  final WindowsDpapiCipher _cipher;

  Map<String, String>? _encodedCache;
  Future<void> _opChain = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final next = _opChain.then((_) => action());
    _opChain = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<File> _storeFile() async {
    final dir = await _directoryProvider();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}${Platform.pathSeparator}$_fileName');
  }

  Future<Map<String, String>> _loadEncodedMap() async {
    final existing = _encodedCache;
    if (existing != null) return existing;

    final file = await _storeFile();
    final map = <String, String>{};
    if (await file.exists()) {
      try {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is String && v.isNotEmpty) {
              map[k] = v;
            }
          });
        }
      } catch (_) {
        // Corrupt file falls back to empty map; fresh writes overwrite cleanly.
      }
    }
    _encodedCache = map;
    return map;
  }

  Future<void> _saveEncodedMap(Map<String, String> map) async {
    final file = await _storeFile();
    if (map.isEmpty) {
      if (await file.exists()) {
        await file.delete();
      }
      return;
    }
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(map), flush: true);
    try {
      await tmp.rename(file.path);
    } on FileSystemException {
      // Windows rename can fail if destination exists on some filesystems.
      await file.writeAsString(jsonEncode(map), flush: true);
      if (await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Future<String?> read(String key) => _serialized(() async {
        final map = await _loadEncodedMap();
        final b64 = map[key];
        if (b64 == null || b64.isEmpty) return null;
        try {
          final encrypted = base64Decode(b64);
          final plain = _cipher.unprotect(Uint8List.fromList(encrypted));
          return utf8.decode(plain);
        } catch (_) {
          // Corrupted or undecryptable entry (e.g. copied from another user):
          // drop it so the app does not get stuck in a startup loop.
          map.remove(key);
          try {
            await _saveEncodedMap(map);
          } catch (_) {}
          return null;
        }
      });

  @override
  Future<void> write(String key, String value) => _serialized(() async {
        final map = await _loadEncodedMap();
        final plainBytes = Uint8List.fromList(utf8.encode(value));
        final encrypted = _cipher.protect(plainBytes);
        plainBytes.fillRange(0, plainBytes.length, 0);
        map[key] = base64Encode(encrypted);
        await _saveEncodedMap(map);
      });

  @override
  Future<void> delete(String key) => _serialized(() async {
        final map = await _loadEncodedMap();
        if (map.remove(key) != null) {
          await _saveEncodedMap(map);
        }
      });
}
