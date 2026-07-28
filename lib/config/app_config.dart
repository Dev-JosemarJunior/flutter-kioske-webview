import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Runtime config from `.env` (no secrets committed).
class AppConfig {
  const AppConfig({
    required this.portalBaseUrl,
    required this.portalTvPath,
    required this.loginHint,
    required this.apiBaseUrl,
  });

  static const String defaultPortalBaseUrl =
      'https://portal-diario.gruposolucaoecia.com.br';
  static const String defaultTvPath = '/tv';
  static const String defaultLoginHint = 'robertomello@gscia.com.br';
  static const String defaultApiBaseUrl = 'http://localhost:3010/api';

  final String portalBaseUrl;
  final String portalTvPath;
  final String loginHint;

  /// Base for Nest routes (`…/api`). Device endpoints live under `/auth/device/*`.
  final String apiBaseUrl;

  factory AppConfig.fromEnv([Map<String, String>? env]) {
    final source = env ?? Map<String, String>.from(dotenv.env);
    final portalBase = _trimOr(
      source['PORTAL_BASE_URL'],
      defaultPortalBaseUrl,
    );
    final tvPath = _normalizePath(
      _trimOr(source['PORTAL_TV_PATH'], defaultTvPath),
    );
    final hint = _trimOr(source['LOGIN_HINT'], defaultLoginHint);
    final apiBase = _trimTrailingSlash(
      _trimOr(source['API_BASE_URL'], defaultApiBaseUrl),
    );

    return AppConfig(
      portalBaseUrl: _trimTrailingSlash(portalBase),
      portalTvPath: tvPath,
      loginHint: hint,
      apiBaseUrl: apiBase,
    );
  }

  String get tvUrl => '$portalBaseUrl$portalTvPath';

  Uri authUri(String path) {
    final normalized = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$apiBaseUrl$normalized');
  }

  static String _trimOr(String? value, String fallback) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return fallback;
    }
    return trimmed;
  }

  static String _trimTrailingSlash(String value) {
    if (value.length > 1 && value.endsWith('/')) {
      return value.substring(0, value.length - 1);
    }
    return value;
  }

  static String _normalizePath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      return defaultTvPath;
    }
    return trimmed.startsWith('/') ? trimmed : '/$trimmed';
  }
}
