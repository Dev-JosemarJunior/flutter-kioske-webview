import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kiosk_webview/auth/auth_repository.dart';
import 'package:kiosk_webview/auth/token_storage.dart';
import 'package:kiosk_webview/config/app_config.dart';

void main() {
  const config = AppConfig(
    portalBaseUrl: 'https://portal.example',
    portalTvPath: '/tv',
    loginHint: 'tv@example.com',
    apiBaseUrl: 'http://localhost:3010/api',
  );

  group('AppConfig', () {
    test('fromEnv reads API_BASE_URL and builds auth URIs', () {
      final cfg = AppConfig.fromEnv({
        'PORTAL_BASE_URL': 'https://portal.example/',
        'PORTAL_TV_PATH': 'tv',
        'LOGIN_HINT': 'a@b.com',
        'API_BASE_URL': 'http://localhost:3010/api/',
      });

      expect(cfg.portalBaseUrl, 'https://portal.example');
      expect(cfg.portalTvPath, '/tv');
      expect(cfg.tvUrl, 'https://portal.example/tv');
      expect(cfg.apiBaseUrl, 'http://localhost:3010/api');
      expect(
        cfg.authUri('/auth/device/start').toString(),
        'http://localhost:3010/api/auth/device/start',
      );
    });
  });

  group('AuthRepository', () {
    test('startDeviceAuth maps start payload', () async {
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/auth/device/start');
        return http.Response(
          jsonEncode({
            'deviceCode': 'dc',
            'userCode': 'ABCD-EFGH',
            'verificationUri': 'https://microsoft.com/devicelogin',
            'expiresIn': 900,
            'interval': 5,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = AuthRepository(
        config: config,
        httpClient: client,
        tokenStorage: TokenStorage(store: MemorySecureKeyValueStore()),
      );

      final start = await repo.startDeviceAuth();
      expect(start.userCode, 'ABCD-EFGH');
      expect(start.interval, 5);
      expect(start.deviceCode, 'dc');
      repo.dispose();
    });

    test('pollDeviceAuth maps pending, slow_down, authorized, terminal', () async {
      final bodies = <String>[
        jsonEncode({'status': 'pending'}),
        jsonEncode({'status': 'slow_down'}),
        jsonEncode({
          'status': 'authorized',
          'idToken': 'id',
          'refreshToken': 'rt',
          'expiresIn': 60,
        }),
        jsonEncode({
          'error': 'expired_token',
          'message': 'Código expirado',
        }),
      ];
      var i = 0;

      final client = MockClient((request) async {
        expect(request.url.path, '/api/auth/device/poll');
        expect(jsonDecode(request.body)['deviceCode'], 'dc');
        final body = bodies[i++];
        final statusCode = body.contains('expired_token') ? 400 : 200;
        return http.Response(
          body,
          statusCode,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = AuthRepository(
        config: config,
        httpClient: client,
        tokenStorage: TokenStorage(store: MemorySecureKeyValueStore()),
      );

      expect(await repo.pollDeviceAuth('dc'), isA<DevicePollPending>());
      final slow = await repo.pollDeviceAuth('dc') as DevicePollPending;
      expect(slow.slowDown, isTrue);

      final auth = await repo.pollDeviceAuth('dc') as DevicePollAuthorized;
      expect(auth.session.idToken, 'id');
      expect(auth.session.refreshToken, 'rt');

      final err = await repo.pollDeviceAuth('dc') as DevicePollTerminalError;
      expect(err.error, 'expired_token');
      repo.dispose();
    });

    test('refreshSession persists new tokens', () async {
      final memory = MemorySecureKeyValueStore();
      final client = MockClient((request) async {
        expect(request.url.path, '/api/auth/device/refresh');
        expect(jsonDecode(request.body)['refreshToken'], 'old-rt');
        return http.Response(
          jsonEncode({
            'idToken': 'new-id',
            'graphAccessToken': 'new-g',
            'refreshToken': 'new-rt',
            'expiresIn': 120,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = AuthRepository(
        config: config,
        httpClient: client,
        tokenStorage: TokenStorage(store: memory),
      );

      final session = await repo.refreshSession('old-rt');
      expect(session.idToken, 'new-id');
      expect(session.refreshToken, 'new-rt');
      expect(session.graphAccessToken, 'new-g');

      final restored = await repo.restoreSession();
      expect(restored!.idToken, 'new-id');
      repo.dispose();
    });

    test('pollUntilAuthorized stops on authorized and saves session', () async {
      var polls = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/start')) {
          return http.Response('{}', 500);
        }
        polls += 1;
        if (polls == 1) {
          return http.Response(
            jsonEncode({'status': 'pending'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'status': 'authorized',
            'idToken': 'id',
            'refreshToken': 'rt',
            'expiresIn': 30,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final memory = MemorySecureKeyValueStore();
      final repo = AuthRepository(
        config: config,
        httpClient: client,
        tokenStorage: TokenStorage(store: memory),
      );

      final start = DeviceCodeStart(
        deviceCode: 'dc',
        userCode: 'CODE',
        verificationUri: 'https://microsoft.com/devicelogin',
        expiresIn: 60,
        interval: 0,
      );

      final session = await repo.pollUntilAuthorized(start: start);
      expect(session.idToken, 'id');
      expect(await repo.restoreSession(), isNotNull);
      repo.dispose();
    });

    test('pollUntilAuthorized cancels', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({'status': 'pending'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = AuthRepository(
        config: config,
        httpClient: client,
        tokenStorage: TokenStorage(store: MemorySecureKeyValueStore()),
      );

      final cancel = CancellationToken()..cancel();
      final start = DeviceCodeStart(
        deviceCode: 'dc',
        userCode: 'CODE',
        verificationUri: 'https://microsoft.com/devicelogin',
        expiresIn: 60,
        interval: 0,
      );

      await expectLater(
        repo.pollUntilAuthorized(start: start, cancel: cancel),
        throwsA(isA<CancelledException>()),
      );
      repo.dispose();
    });
  });
}
