import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_webview/auth/auth_session.dart';

void main() {
  group('AuthSession', () {
    test('fromAuthorizedPayload maps tokens and expiresIn', () {
      final now = DateTime.utc(2026, 7, 28, 12);
      final session = AuthSession.fromAuthorizedPayload(
        {
          'status': 'authorized',
          'idToken': 'id.jwt',
          'graphAccessToken': 'graph.tok',
          'refreshToken': 'refresh.tok',
          'expiresIn': 3600,
        },
        now: now,
      );

      expect(session.idToken, 'id.jwt');
      expect(session.refreshToken, 'refresh.tok');
      expect(session.graphAccessToken, 'graph.tok');
      expect(session.expiresAt, now.add(const Duration(seconds: 3600)));
    });

    test('isNearExpiry respects threshold', () {
      final now = DateTime.utc(2026, 7, 28, 12);
      final session = AuthSession(
        idToken: 'id',
        refreshToken: 'rt',
        expiresAt: now.add(const Duration(minutes: 3)),
      );

      expect(
        session.isNearExpiry(now: now, threshold: const Duration(minutes: 5)),
        isTrue,
      );
      expect(
        session.isExpired(now: now),
        isFalse,
      );
    });

    test('storage round-trip', () {
      final session = AuthSession(
        idToken: 'id',
        refreshToken: 'rt',
        graphAccessToken: 'g',
        expiresAt: DateTime.utc(2026, 7, 28, 15),
      );

      final restored = AuthSession.fromStorageMap(session.toStorageMap());
      expect(restored.idToken, session.idToken);
      expect(restored.refreshToken, session.refreshToken);
      expect(restored.graphAccessToken, session.graphAccessToken);
      expect(restored.expiresAt, session.expiresAt);
    });

    test('SPA and cookie constants match contract', () {
      expect(AuthSession.spaIdTokenKey, 'portal_diario_ad_token');
      expect(AuthSession.spaGraphTokenKey, 'portal_diario_graph_token');
      expect(AuthSession.refreshCookieName, 'portal_auth_refresh');
      expect(AuthSession.refreshCookiePath, '/api/auth');
    });
  });
}
