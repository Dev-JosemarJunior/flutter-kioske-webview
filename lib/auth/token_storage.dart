import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'auth_session.dart';

/// Minimal KV used by [TokenStorage] (real or in-memory for tests).
abstract class SecureKeyValueStore {
  Future<void> write({required String key, required String? value});
  Future<String?> read({required String key});
  Future<void> delete({required String key});
}

class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  FlutterSecureKeyValueStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<void> write({required String key, required String? value}) {
    if (value == null) {
      return _storage.delete(key: key);
    }
    return _storage.write(key: key, value: value);
  }

  @override
  Future<String?> read({required String key}) => _storage.read(key: key);

  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);
}

/// In-memory store for unit tests (no platform channel).
class MemorySecureKeyValueStore implements SecureKeyValueStore {
  final Map<String, String> _data = {};

  Map<String, String> get snapshot => Map.unmodifiable(_data);

  @override
  Future<void> write({required String key, required String? value}) async {
    if (value == null) {
      _data.remove(key);
    } else {
      _data[key] = value;
    }
  }

  @override
  Future<String?> read({required String key}) async => _data[key];

  @override
  Future<void> delete({required String key}) async {
    _data.remove(key);
  }
}

/// Secure per-device persistence for [AuthSession].
///
/// Never logs token values.
class TokenStorage {
  TokenStorage({SecureKeyValueStore? store})
      : _store = store ?? FlutterSecureKeyValueStore();

  static const String keyIdToken = 'portal_tv_id_token';
  static const String keyRefreshToken = 'portal_tv_refresh_token';
  static const String keyGraphToken = 'portal_tv_graph_token';
  static const String keyExpiresAt = 'portal_tv_expires_at';

  final SecureKeyValueStore _store;

  Future<void> save(AuthSession session) async {
    await _store.write(key: keyIdToken, value: session.idToken);
    await _store.write(key: keyRefreshToken, value: session.refreshToken);
    if (session.graphAccessToken != null &&
        session.graphAccessToken!.isNotEmpty) {
      await _store.write(
        key: keyGraphToken,
        value: session.graphAccessToken,
      );
    } else {
      await _store.delete(key: keyGraphToken);
    }
    if (session.expiresAt != null) {
      await _store.write(
        key: keyExpiresAt,
        value: session.expiresAt!.toUtc().toIso8601String(),
      );
    } else {
      await _store.delete(key: keyExpiresAt);
    }
  }

  Future<AuthSession?> restore() async {
    final idToken = await _store.read(key: keyIdToken);
    final refreshToken = await _store.read(key: keyRefreshToken);
    if (idToken == null ||
        idToken.isEmpty ||
        refreshToken == null ||
        refreshToken.isEmpty) {
      return null;
    }

    final graph = await _store.read(key: keyGraphToken);
    final expiresRaw = await _store.read(key: keyExpiresAt);
    DateTime? expiresAt;
    if (expiresRaw != null && expiresRaw.isNotEmpty) {
      expiresAt = DateTime.tryParse(expiresRaw)?.toUtc();
    }

    return AuthSession(
      idToken: idToken,
      refreshToken: refreshToken,
      graphAccessToken: (graph == null || graph.isEmpty) ? null : graph,
      expiresAt: expiresAt,
    );
  }

  Future<void> clear() async {
    await Future.wait([
      _store.delete(key: keyIdToken),
      _store.delete(key: keyRefreshToken),
      _store.delete(key: keyGraphToken),
      _store.delete(key: keyExpiresAt),
    ]);
  }
}
