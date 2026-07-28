import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import 'auth_session.dart';
import 'token_storage.dart';

/// Device Code start payload from `POST /auth/device/start`.
class DeviceCodeStart {
  const DeviceCodeStart({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUri,
    required this.expiresIn,
    required this.interval,
    this.verificationUriComplete,
  });

  final String deviceCode;
  final String userCode;
  final String verificationUri;
  final String? verificationUriComplete;
  final int expiresIn;
  final int interval;

  factory DeviceCodeStart.fromJson(Map<String, dynamic> json) {
    final deviceCode = json['deviceCode'] as String?;
    final userCode = json['userCode'] as String?;
    final verificationUri = json['verificationUri'] as String?;
    final expiresIn = _asInt(json['expiresIn']);
    final interval = _asInt(json['interval']) ?? 5;

    if (deviceCode == null ||
        deviceCode.isEmpty ||
        userCode == null ||
        userCode.isEmpty ||
        verificationUri == null ||
        verificationUri.isEmpty ||
        expiresIn == null) {
      throw const FormatException('invalid device/start payload');
    }

    final complete = json['verificationUriComplete'] as String?;
    return DeviceCodeStart(
      deviceCode: deviceCode,
      userCode: userCode,
      verificationUri: verificationUri,
      verificationUriComplete:
          (complete == null || complete.isEmpty) ? null : complete,
      expiresIn: expiresIn,
      interval: interval < 1 ? 5 : interval,
    );
  }
}

sealed class DevicePollResult {
  const DevicePollResult();
}

class DevicePollPending extends DevicePollResult {
  const DevicePollPending({this.slowDown = false});

  final bool slowDown;
}

class DevicePollAuthorized extends DevicePollResult {
  const DevicePollAuthorized(this.session);

  final AuthSession session;
}

class DevicePollTerminalError extends DevicePollResult {
  const DevicePollTerminalError({
    required this.error,
    required this.message,
  });

  final String error;
  final String message;
}

/// Calls Nest Device Code endpoints. Never logs device codes or tokens.
class AuthRepository {
  AuthRepository({
    required AppConfig config,
    TokenStorage? tokenStorage,
    http.Client? httpClient,
  })  : _config = config,
        _tokenStorage = tokenStorage ?? TokenStorage(),
        _http = httpClient ?? http.Client(),
        _ownsClient = httpClient == null;

  final AppConfig _config;
  final TokenStorage _tokenStorage;
  final http.Client _http;
  final bool _ownsClient;

  TokenStorage get tokenStorage => _tokenStorage;

  void dispose() {
    if (_ownsClient) {
      _http.close();
    }
  }

  Future<DeviceCodeStart> startDeviceAuth() async {
    final response = await _http.post(
      _config.authUri('/auth/device/start'),
      headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
    );

    final body = _decodeJsonObject(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AuthApiException(
        statusCode: response.statusCode,
        error: body['error'] as String? ?? 'start_failed',
        message: body['message'] as String? ?? 'Falha ao iniciar Device Code',
      );
    }

    return DeviceCodeStart.fromJson(body);
  }

  Future<DevicePollResult> pollDeviceAuth(String deviceCode) async {
    final response = await _http.post(
      _config.authUri('/auth/device/poll'),
      headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'deviceCode': deviceCode}),
    );

    final body = _decodeJsonObject(response.body);

    if (response.statusCode >= 400) {
      return DevicePollTerminalError(
        error: body['error'] as String? ?? 'poll_failed',
        message: body['message'] as String? ?? 'Falha no poll do Device Code',
      );
    }

    final status = body['status'] as String?;
    switch (status) {
      case 'pending':
        return const DevicePollPending();
      case 'slow_down':
        return const DevicePollPending(slowDown: true);
      case 'authorized':
        return DevicePollAuthorized(AuthSession.fromAuthorizedPayload(body));
      default:
        if (body['error'] is String) {
          return DevicePollTerminalError(
            error: body['error'] as String,
            message: body['message'] as String? ?? 'Autorização encerrada',
          );
        }
        return const DevicePollTerminalError(
          error: 'unknown_status',
          message: 'Resposta de poll inesperada',
        );
    }
  }

  /// Polls until authorized, terminal error, expiry, or [cancel] fires.
  ///
  /// Honors start [interval] and doubles wait on `slow_down` (capped).
  Future<AuthSession> pollUntilAuthorized({
    required DeviceCodeStart start,
    CancellationToken? cancel,
    void Function(DevicePollResult result)? onPoll,
  }) async {
    final deadline = DateTime.now().add(Duration(seconds: start.expiresIn));
    var waitSeconds = start.interval;

    while (true) {
      cancel?.throwIfCancelled();
      if (DateTime.now().isAfter(deadline)) {
        throw const AuthApiException(
          statusCode: 400,
          error: 'expired_token',
          message: 'O código expirou. Inicie novamente.',
        );
      }

      await Future<void>.delayed(Duration(seconds: waitSeconds));
      cancel?.throwIfCancelled();

      final result = await pollDeviceAuth(start.deviceCode);
      onPoll?.call(result);

      switch (result) {
        case DevicePollPending(:final slowDown):
          if (slowDown) {
            waitSeconds = (waitSeconds * 2).clamp(start.interval, 60);
          } else {
            waitSeconds = start.interval;
          }
        case DevicePollAuthorized(:final session):
          await _tokenStorage.save(session);
          return session;
        case DevicePollTerminalError(:final error, :final message):
          throw AuthApiException(
            statusCode: 400,
            error: error,
            message: message,
          );
      }
    }
  }

  Future<AuthSession> refreshSession(String refreshToken) async {
    final response = await _http.post(
      _config.authUri('/auth/device/refresh'),
      headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'refreshToken': refreshToken}),
    );

    final body = _decodeJsonObject(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AuthApiException(
        statusCode: response.statusCode,
        error: body['error'] as String? ?? 'refresh_failed',
        message: body['message'] as String? ?? 'Falha ao renovar sessão',
      );
    }

    final idToken = body['idToken'] as String?;
    if (idToken == null || idToken.isEmpty) {
      throw const FormatException('refresh payload missing idToken');
    }

    final newRefresh = body['refreshToken'] as String?;
    final graph = body['graphAccessToken'] as String?;
    final expiresIn = _asInt(body['expiresIn']);

    final session = AuthSession(
      idToken: idToken,
      refreshToken:
          (newRefresh == null || newRefresh.isEmpty) ? refreshToken : newRefresh,
      graphAccessToken: (graph == null || graph.isEmpty) ? null : graph,
      expiresAt: expiresIn == null
          ? null
          : DateTime.now().toUtc().add(Duration(seconds: expiresIn)),
    );

    await _tokenStorage.save(session);
    return session;
  }

  Future<AuthSession?> restoreSession() => _tokenStorage.restore();

  Future<void> clearSession() => _tokenStorage.clear();

  Map<String, dynamic> _decodeJsonObject(String raw) {
    if (raw.trim().isEmpty) {
      return <String, dynamic>{};
    }
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }
    return <String, dynamic>{};
  }
}

class AuthApiException implements Exception {
  const AuthApiException({
    required this.statusCode,
    required this.error,
    required this.message,
  });

  final int statusCode;
  final String error;
  final String message;

  @override
  String toString() => 'AuthApiException($error)';
}

/// Simple cancel signal for [AuthRepository.pollUntilAuthorized].
class CancellationToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
  }

  void throwIfCancelled() {
    if (_cancelled) {
      throw const CancelledException();
    }
  }
}

class CancelledException implements Exception {
  const CancelledException();

  @override
  String toString() => 'CancelledException';
}

int? _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value);
  }
  return null;
}
