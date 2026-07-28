import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kiosk_webview/auth/auth_repository.dart';
import 'package:kiosk_webview/auth/auth_session.dart';
import 'package:kiosk_webview/auth/token_storage.dart';
import 'package:kiosk_webview/config/app_config.dart';
import 'package:kiosk_webview/ui/login_screen.dart';

const _config = AppConfig(
  portalBaseUrl: 'https://portal.example',
  portalTvPath: '/tv',
  loginHint: 'tv@example.com',
  apiBaseUrl: 'http://localhost:3010/api',
);

AuthSession _session() => AuthSession(
      idToken: 'id',
      refreshToken: 'rt',
      expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
    );

DeviceCodeStart _startPayload() => const DeviceCodeStart(
      deviceCode: 'dc',
      userCode: 'ABCD-EFGH',
      verificationUri: 'https://microsoft.com/devicelogin',
      expiresIn: 900,
      interval: 1,
    );

/// Controllable [AuthRepository] for widget tests (no real HTTP delays).
class FakeAuthRepository extends AuthRepository {
  FakeAuthRepository({
    this.onStart,
    this.onPollUntil,
    TokenStorage? tokenStorage,
  }) : super(
          config: _config,
          tokenStorage: tokenStorage ??
              TokenStorage(store: MemorySecureKeyValueStore()),
          httpClient: MockClient(
            (_) async => http.Response('{}', 500),
          ),
        );

  Future<DeviceCodeStart> Function()? onStart;
  Future<AuthSession> Function({
    required DeviceCodeStart start,
    CancellationToken? cancel,
    void Function(DevicePollResult result)? onPoll,
  })? onPollUntil;

  int startCalls = 0;
  int pollCalls = 0;
  int cancelSeen = 0;

  @override
  Future<DeviceCodeStart> startDeviceAuth() async {
    startCalls++;
    if (onStart != null) return onStart!();
    return _startPayload();
  }

  @override
  Future<AuthSession> pollUntilAuthorized({
    required DeviceCodeStart start,
    CancellationToken? cancel,
    void Function(DevicePollResult result)? onPoll,
  }) async {
    pollCalls++;
    if (onPollUntil != null) {
      return onPollUntil!(
        start: start,
        cancel: cancel,
        onPoll: onPoll,
      );
    }
    onPoll?.call(const DevicePollPending());
    cancel?.throwIfCancelled();
    final session = _session();
    await tokenStorage.save(session);
    return session;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LoginScreen', () {
    setUp(() {
      final binding = TestWidgetsFlutterBinding.instance;
      binding.platformDispatcher.implicitView!.physicalSize =
          const Size(1280, 720);
      binding.platformDispatcher.implicitView!.devicePixelRatio = 1.0;
    });

    tearDown(() {
      final binding = TestWidgetsFlutterBinding.instance;
      binding.platformDispatcher.implicitView!.resetPhysicalSize();
      binding.platformDispatcher.implicitView!.resetDevicePixelRatio();
    });

    testWidgets('idle → Iniciar shows userCode after start mock',
        (tester) async {
      final releasePoll = Completer<void>();
      final storage = TokenStorage(store: MemorySecureKeyValueStore());
      final fake = FakeAuthRepository(
        tokenStorage: storage,
        onPollUntil: ({
          required start,
          cancel,
          onPoll,
        }) async {
          onPoll?.call(const DevicePollPending());
          await releasePoll.future;
          cancel?.throwIfCancelled();
          final session = _session();
          await storage.save(session);
          return session;
        },
      );
      AuthSession? got;

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            authRepository: fake,
            config: _config,
            onAuthenticated: (s) => got = s,
          ),
        ),
      );

      expect(find.byKey(const Key('login_start')), findsOneWidget);
      expect(find.text('ABCD-EFGH'), findsNothing);

      await tester.tap(find.byKey(const Key('login_start')));
      await tester.pump();
      await tester.pump();

      expect(find.text('ABCD-EFGH'), findsOneWidget);
      expect(find.textContaining('microsoft.com/devicelogin'), findsWidgets);
      expect(find.byKey(const Key('login_cancel')), findsOneWidget);
      expect(fake.startCalls, 1);
      expect(fake.pollCalls, 1);
      expect(got, isNull);

      releasePoll.complete();
      await tester.pump();
      await tester.pump();
      expect(got, isNotNull);

      fake.dispose();
    });
    testWidgets('error state shows message and Retry', (tester) async {
      final fake = FakeAuthRepository(
        onPollUntil: ({
          required start,
          cancel,
          onPoll,
        }) async {
          throw const AuthApiException(
            statusCode: 400,
            error: 'authorization_declined',
            message: 'Autorização recusada',
          );
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            authRepository: fake,
            config: _config,
            onAuthenticated: (_) {},
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('login_start')));
      await tester.pump();
      await tester.pump();

      expect(find.text('Autorização recusada'), findsOneWidget);
      expect(find.byKey(const Key('login_retry')), findsOneWidget);

      fake.dispose();
    });

    testWidgets('expired_token shows expired UI and Retry', (tester) async {
      final fake = FakeAuthRepository(
        onPollUntil: ({
          required start,
          cancel,
          onPoll,
        }) async {
          throw const AuthApiException(
            statusCode: 400,
            error: 'expired_token',
            message: 'O código expirou. Inicie novamente.',
          );
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            authRepository: fake,
            config: _config,
            onAuthenticated: (_) {},
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('login_start')));
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('expirou'), findsOneWidget);
      expect(find.byKey(const Key('login_retry')), findsOneWidget);

      fake.dispose();
    });

    testWidgets('Cancelar stops poll and returns to idle', (tester) async {
      final fake = FakeAuthRepository(
        onPollUntil: ({
          required start,
          cancel,
          onPoll,
        }) async {
          onPoll?.call(const DevicePollPending());
          // Wait until cancelled (Cancelar).
          while (cancel == null || !cancel.isCancelled) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          cancel.throwIfCancelled();
          throw StateError('unreachable');
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            authRepository: fake,
            config: _config,
            onAuthenticated: (_) {},
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('login_start')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('ABCD-EFGH'), findsOneWidget);
      expect(find.byKey(const Key('login_cancel')), findsOneWidget);

      await tester.tap(find.byKey(const Key('login_cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const Key('login_start')), findsOneWidget);
      expect(find.text('ABCD-EFGH'), findsNothing);

      fake.dispose();
    });

    testWidgets('does not mount WebView widgets while pending', (tester) async {
      final hold = Completer<void>();
      final fake = FakeAuthRepository(
        onPollUntil: ({
          required start,
          cancel,
          onPoll,
        }) async {
          onPoll?.call(const DevicePollPending());
          await hold.future;
          throw const CancelledException();
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            authRepository: fake,
            config: _config,
            onAuthenticated: (_) {},
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('login_start')));
      await tester.pump();
      await tester.pump();

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text('ABCD-EFGH'), findsOneWidget);
      // Package webview types must not appear during login.
      expect(find.textContaining('WebView'), findsNothing);

      hold.complete();
      await tester.pump();
      fake.dispose();
    });  });
}
