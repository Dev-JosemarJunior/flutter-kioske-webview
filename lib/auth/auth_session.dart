/// Persisted native session for Portal Diário TV (per device).
class AuthSession {
  const AuthSession({
    required this.idToken,
    required this.refreshToken,
    this.graphAccessToken,
    this.expiresAt,
  });

  final String idToken;
  final String refreshToken;
  final String? graphAccessToken;
  final DateTime? expiresAt;

  /// SPA `localStorage` key for API Bearer (id_token).
  static const String spaIdTokenKey = 'portal_diario_ad_token';

  /// SPA `localStorage` key for optional Graph access token.
  static const String spaGraphTokenKey = 'portal_diario_graph_token';

  /// Refresh cookie name set by API (`AUTH_REFRESH_COOKIE`).
  static const String refreshCookieName = 'portal_auth_refresh';

  /// Refresh cookie path (`AUTH_COOKIE_PATH`).
  static const String refreshCookiePath = '/api/auth';

  bool get hasGraphToken =>
      graphAccessToken != null && graphAccessToken!.isNotEmpty;

  bool isExpired({DateTime? now, Duration skew = const Duration(seconds: 30)}) {
    final expiry = expiresAt;
    if (expiry == null) {
      return false;
    }
    return (now ?? DateTime.now()).isAfter(expiry.subtract(skew));
  }

  bool isNearExpiry({
    DateTime? now,
    Duration threshold = const Duration(minutes: 5),
  }) {
    final expiry = expiresAt;
    if (expiry == null) {
      return false;
    }
    return (now ?? DateTime.now()).isAfter(expiry.subtract(threshold));
  }

  AuthSession copyWith({
    String? idToken,
    String? refreshToken,
    String? graphAccessToken,
    DateTime? expiresAt,
    bool clearGraphAccessToken = false,
    bool clearExpiresAt = false,
  }) {
    return AuthSession(
      idToken: idToken ?? this.idToken,
      refreshToken: refreshToken ?? this.refreshToken,
      graphAccessToken: clearGraphAccessToken
          ? null
          : (graphAccessToken ?? this.graphAccessToken),
      expiresAt: clearExpiresAt ? null : (expiresAt ?? this.expiresAt),
    );
  }

  Map<String, String> toStorageMap() {
    return {
      'idToken': idToken,
      'refreshToken': refreshToken,
      if (graphAccessToken != null) 'graphAccessToken': graphAccessToken!,
      if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
    };
  }

  factory AuthSession.fromStorageMap(Map<String, String> map) {
    final idToken = map['idToken'];
    final refreshToken = map['refreshToken'];
    if (idToken == null ||
        idToken.isEmpty ||
        refreshToken == null ||
        refreshToken.isEmpty) {
      throw const FormatException('AuthSession storage map is incomplete');
    }

    final expiresRaw = map['expiresAt'];
    DateTime? expiresAt;
    if (expiresRaw != null && expiresRaw.isNotEmpty) {
      expiresAt = DateTime.tryParse(expiresRaw)?.toUtc();
    }

    final graph = map['graphAccessToken'];
    return AuthSession(
      idToken: idToken,
      refreshToken: refreshToken,
      graphAccessToken: (graph == null || graph.isEmpty) ? null : graph,
      expiresAt: expiresAt,
    );
  }

  factory AuthSession.fromAuthorizedPayload(
    Map<String, dynamic> json, {
    DateTime? now,
  }) {
    final idToken = json['idToken'] as String?;
    final refreshToken = json['refreshToken'] as String?;
    if (idToken == null ||
        idToken.isEmpty ||
        refreshToken == null ||
        refreshToken.isEmpty) {
      throw const FormatException('authorized payload missing tokens');
    }

    final expiresIn = json['expiresIn'];
    DateTime? expiresAt;
    if (expiresIn is int) {
      expiresAt = (now ?? DateTime.now()).toUtc().add(Duration(seconds: expiresIn));
    } else if (expiresIn is num) {
      expiresAt =
          (now ?? DateTime.now()).toUtc().add(Duration(seconds: expiresIn.toInt()));
    }

    final graph = json['graphAccessToken'] as String?;
    return AuthSession(
      idToken: idToken,
      refreshToken: refreshToken,
      graphAccessToken: (graph == null || graph.isEmpty) ? null : graph,
      expiresAt: expiresAt,
    );
  }
}
