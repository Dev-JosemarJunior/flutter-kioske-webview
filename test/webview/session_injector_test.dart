import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_webview/auth/auth_session.dart';
import 'package:kiosk_webview/config/app_config.dart';
import 'package:kiosk_webview/webview/session_injector.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  const config = AppConfig(
    portalBaseUrl: 'https://portal.example',
    portalTvPath: '/tv',
    loginHint: 'tv@example.com',
    apiBaseUrl: 'https://api.example.com/api',
  );

  AuthSession session({
    String id = 'id-token-abc',
    String refresh = 'refresh-token-xyz',
    String? graph = 'graph-token',
  }) {
    return AuthSession(
      idToken: id,
      refreshToken: refresh,
      graphAccessToken: graph,
      expiresAt: DateTime.utc(2099, 1, 1),
    );
  }

  group('SessionInjector cookie builders', () {
    test('apiCookieDomain uses API host only', () {
      expect(
        SessionInjector.apiCookieDomain('https://api.example.com/api'),
        'api.example.com',
      );
      expect(
        SessionInjector.apiCookieDomain('http://localhost:3010/api'),
        'localhost',
      );
    });

    test('portalHost uses SPA host', () {
      expect(
        SessionInjector.portalHost('https://portal.example'),
        'portal.example',
      );
    });

    test('buildRefreshCookie matches AUTH_REFRESH_COOKIE contract', () {
      final injector = SessionInjector(config: config);
      final cookie = injector.buildRefreshCookie(session());

      expect(cookie, isA<WebViewCookie>());
      expect(cookie.name, AuthSession.refreshCookieName);
      expect(cookie.name, 'portal_auth_refresh');
      expect(cookie.value, 'refresh-token-xyz');
      expect(cookie.domain, 'api.example.com');
      expect(cookie.path, AuthSession.refreshCookiePath);
      expect(cookie.path, '/api/auth');
    });
  });

  group('SessionInjector localStorage JS', () {
    test('buildLocalStorageScript sets SPA keys with escaped values', () {
      final injector = SessionInjector(config: config);
      final script = injector.buildLocalStorageScript(
        session(id: 'tok"en', graph: null),
      );

      expect(script, contains('portal_diario_ad_token'));
      expect(script, contains('portal_diario_graph_token'));
      expect(script, contains('localStorage.setItem'));
      // JSON-encoded id token (quotes escaped)
      expect(script, contains(r'tok\"en'));
      // Empty graph when null
      expect(script, contains('""'));
    });

    test('buildLocalStorageScript includes graph token when present', () {
      final injector = SessionInjector(config: config);
      final script = injector.buildLocalStorageScript(session());
      expect(script, contains('graph-token'));
    });

    test('buildAuthExpiredHookScript posts auth_expired on 401', () {
      final injector = SessionInjector(config: config);
      final script = injector.buildAuthExpiredHookScript();
      expect(script, contains('PortalTvBridge'));
      expect(script, contains('auth_expired'));
      expect(script, contains('401'));
    });
  });
}
