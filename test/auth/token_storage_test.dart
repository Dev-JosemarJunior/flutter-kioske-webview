import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_webview/auth/auth_session.dart';
import 'package:kiosk_webview/auth/token_storage.dart';

void main() {
  group('TokenStorage', () {
    late MemorySecureKeyValueStore memory;
    late TokenStorage storage;

    setUp(() {
      memory = MemorySecureKeyValueStore();
      storage = TokenStorage(store: memory);
    });

    test('save / restore / clear', () async {
      final session = AuthSession(
        idToken: 'id.jwt',
        refreshToken: 'refresh.tok',
        graphAccessToken: 'graph.tok',
        expiresAt: DateTime.utc(2026, 8, 1),
      );

      await storage.save(session);
      final restored = await storage.restore();

      expect(restored, isNotNull);
      expect(restored!.idToken, 'id.jwt');
      expect(restored.refreshToken, 'refresh.tok');
      expect(restored.graphAccessToken, 'graph.tok');
      expect(restored.expiresAt, DateTime.utc(2026, 8, 1));

      await storage.clear();
      expect(await storage.restore(), isNull);
      expect(memory.snapshot, isEmpty);
    });

    test('restore returns null when incomplete', () async {
      await memory.write(key: TokenStorage.keyIdToken, value: 'only-id');
      expect(await storage.restore(), isNull);
    });

    test('save without graph clears graph key', () async {
      await storage.save(
        const AuthSession(
          idToken: 'id',
          refreshToken: 'rt',
          graphAccessToken: 'g',
        ),
      );
      await storage.save(
        const AuthSession(idToken: 'id2', refreshToken: 'rt2'),
      );

      final restored = await storage.restore();
      expect(restored!.graphAccessToken, isNull);
      expect(memory.snapshot.containsKey(TokenStorage.keyGraphToken), isFalse);
    });
  });
}
