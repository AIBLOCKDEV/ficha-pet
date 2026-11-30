import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  final FlutterSecureStorage _storage;

  const FlutterSecureKeyValueStore([
    this._storage = const FlutterSecureStorage(
      aOptions: AndroidOptions.defaultOptions,
    ),
  ]);

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class InMemorySecureKeyValueStore implements SecureKeyValueStore {
  final Map<String, String> _data = {};

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }
}

class SecureSessionStorage {
  static const String _tokenKey = 'fp_auth_token_v2';
  static const String _activeUserKey = 'fp_active_user_id_v2';
  static const String _verifierPrefix = 'fp_offline_verifier_v2_';
  static const int _pbkdf2Iterations = 10000;
  static const int _derivedKeyLength = 32;

  final SecureKeyValueStore _store;
  final Random _random = Random.secure();

  SecureSessionStorage({SecureKeyValueStore? store})
      : _store = store ?? const FlutterSecureKeyValueStore();

  Future<void> saveToken(String? token) async {
    if (token == null || token.isEmpty) {
      await _store.delete(_tokenKey);
    } else {
      await _store.write(_tokenKey, token);
    }
  }

  Future<String?> readToken() => _store.read(_tokenKey);

  Future<void> saveActiveUserId(String? userId) async {
    if (userId == null || userId.isEmpty) {
      await _store.delete(_activeUserKey);
    } else {
      await _store.write(_activeUserKey, userId);
    }
  }

  Future<String?> readActiveUserId() => _store.read(_activeUserKey);

  Future<void> saveOfflineVerifier(String userId, String password) async {
    final salt = Uint8List.fromList(
      List<int>.generate(16, (_) => _random.nextInt(256)),
    );
    final hash = _pbkdf2Sha256(
      utf8.encode(password),
      salt,
      _pbkdf2Iterations,
      _derivedKeyLength,
    );
    final payload = json.encode({
      'salt': base64Encode(salt),
      'hash': base64Encode(hash),
      'iter': _pbkdf2Iterations,
    });
    await _store.write('$_verifierPrefix$userId', payload);
  }

  Future<bool> verifyOfflinePassword(String userId, String password) async {
    final raw = await _store.read('$_verifierPrefix$userId');
    if (raw == null || raw.isEmpty) return false;
    try {
      final map = json.decode(raw) as Map<String, dynamic>;
      final salt = base64Decode(map['salt'] as String);
      final expected = base64Decode(map['hash'] as String);
      final iterations = (map['iter'] as num?)?.toInt() ?? _pbkdf2Iterations;
      final actual = _pbkdf2Sha256(
        utf8.encode(password),
        salt,
        iterations,
        expected.length,
      );
      return _constantTimeEquals(actual, expected);
    } catch (_) {
      return false;
    }
  }

  Future<void> clearUserCredentials(String userId) async {
    await _store.delete('$_verifierPrefix$userId');
    final active = await readActiveUserId();
    if (active == userId) {
      await saveActiveUserId(null);
      await saveToken(null);
    }
  }

  static Uint8List _pbkdf2Sha256(
    List<int> passwordBytes,
    List<int> salt,
    int iterations,
    int keyLength,
  ) {
    final hmac = Hmac(sha256, passwordBytes);
    final blockCount = (keyLength + 31) ~/ 32;
    final out = BytesBuilder();

    for (var block = 1; block <= blockCount; block++) {
      final blockSalt = Uint8List(salt.length + 4)
        ..setRange(0, salt.length, salt)
        ..[salt.length] = (block >> 24) & 0xff
        ..[salt.length + 1] = (block >> 16) & 0xff
        ..[salt.length + 2] = (block >> 8) & 0xff
        ..[salt.length + 3] = block & 0xff;

      var u = Uint8List.fromList(hmac.convert(blockSalt).bytes);
      final t = Uint8List.fromList(u);

      for (var i = 1; i < iterations; i++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (var j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      out.add(t);
    }

    return Uint8List.sublistView(out.toBytes(), 0, keyLength);
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
