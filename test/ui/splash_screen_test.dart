import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kiosk_webview/auth/auth_repository.dart';
import 'package:kiosk_webview/auth/auth_session.dart';
import 'package:kiosk_webview/auth/token_storage.dart';
import 'package:kiosk_webview/config/app_config.dart';
import 'package:kiosk_webview/ui/splash_screen.dart';

const _config = AppConfig(
  portalBaseUrl: 'https://portal.example',
  portalTvPath: '/tv',
  loginHint: 'tv@example.com',
  apiBaseUrl: 'http://localhost:3010/api',
);

class FakeSplashAuthRepository extends AuthRepository {
  FakeSplashAuthRepository({
    this.restoreResult,
    this.refreshResult,
    this.refreshError,
    TokenStorage? tokenStorage,
  }) : super(
          config: _config,
          tokenStorage: tokenStorage ??
              TokenStorage(store: MemorySecureKeyValueStore()),
          httpClient: MockClient(
            (_) async => http.Response('{}', 500),
          ),
        );

  AuthSession? restoreResult;
  AuthSession? refreshResult;
  Object? refreshError;
  int refreshCalls = 0;
  int clearCalls = 0;

  @override
  Future<AuthSession?> restoreSession() async => restoreResult;

  @override
  Future<AuthSession> refreshSession(String refreshToken) async {
    refreshCalls++;
    final err = refreshError;
    if (err != null) {
      throw err;
    }
    final session = refreshResult ??
        AuthSession(
          idToken: 'new-id',
          refreshToken: refreshToken,
          expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
        );
    await tokenStorage.save(session);
    return session;
  }

  @override
  Future<void> clearSession() async {
    clearCalls++;
    await super.clearSession();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SplashScreen', () {
    testWidgets('no session → onNeedLogin', (tester) async {
      final fake = FakeSplashAuthRepository(restoreResult: null);
      var login = false;
      var auth = false;

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            authRepository: fake,
            onAuthenticated: (_) => auth = true,
            onNeedLogin: () => login = true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(login, isTrue);
      expect(auth, isFalse);
      fake.dispose();
    });

    testWidgets('valid session → onAuthenticated without refresh',
        (tester) async {
      final session = AuthSession(
        idToken: 'id',
        refreshToken: 'rt',
        expiresAt: DateTime.now().toUtc().add(const Duration(hours: 2)),
      );
      final fake = FakeSplashAuthRepository(restoreResult: session);
      AuthSession? got;
      var login = false;

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            authRepository: fake,
            onAuthenticated: (s) => got = s,
            onNeedLogin: () => login = true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(got?.idToken, 'id');
      expect(login, isFalse);
      expect(fake.refreshCalls, 0);
      fake.dispose();
    });

    testWidgets('near expiry → refresh then onAuthenticated', (tester) async {
      final session = AuthSession(
        idToken: 'old',
        refreshToken: 'rt',
        expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 2)),
      );
      final fake = FakeSplashAuthRepository(
        restoreResult: session,
        refreshResult: AuthSession(
          idToken: 'fresh',
          refreshToken: 'rt2',
          expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
        ),
      );
      AuthSession? got;

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            authRepository: fake,
            onAuthenticated: (s) => got = s,
            onNeedLogin: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(fake.refreshCalls, 1);
      expect(got?.idToken, 'fresh');
      fake.dispose();
    });

    testWidgets('refresh failure → clear + onNeedLogin', (tester) async {
      final session = AuthSession(
        idToken: 'old',
        refreshToken: 'rt',
        expiresAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
      );
      final fake = FakeSplashAuthRepository(
        restoreResult: session,
        refreshError: const AuthApiException(
          statusCode: 401,
          error: 'invalid_grant',
          message: 'refresh failed',
        ),
      );
      var login = false;

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            authRepository: fake,
            onAuthenticated: (_) {},
            onNeedLogin: () => login = true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(login, isTrue);
      expect(fake.clearCalls, 1);
      fake.dispose();
    });
  });
}
