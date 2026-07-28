import 'dart:convert';

import 'package:webview_flutter/webview_flutter.dart';

import '../auth/auth_session.dart';
import '../config/app_config.dart';

/// Injects native session into the WebView for SPA `/tv` (cookie + localStorage).
///
/// Cookie is HttpOnly-style via [WebViewCookieManager] (never JS).
/// SPA keys match Angular `AuthService` localStorage.
class SessionInjector {
  SessionInjector({
    required AppConfig config,
    WebViewCookieManager? cookieManager,
  })  : _config = config,
        _cookieManager = cookieManager;

  final AppConfig _config;
  WebViewCookieManager? _cookieManager;

  WebViewCookieManager get _cookies =>
      _cookieManager ??= WebViewCookieManager();

  /// Host for `portal_auth_refresh` — API origin, not the portal SPA host.
  static String apiCookieDomain(String apiBaseUrl) {
    final uri = Uri.parse(apiBaseUrl);
    if (uri.host.isEmpty) {
      throw FormatException('API base URL has no host: $apiBaseUrl');
    }
    return uri.host;
  }

  /// Portal SPA host where `localStorage` must be written.
  static String portalHost(String portalBaseUrl) {
    final uri = Uri.parse(portalBaseUrl);
    if (uri.host.isEmpty) {
      throw FormatException('Portal base URL has no host: $portalBaseUrl');
    }
    return uri.host;
  }

  WebViewCookie buildRefreshCookie(AuthSession session) {
    return WebViewCookie(
      name: AuthSession.refreshCookieName,
      value: session.refreshToken,
      domain: apiCookieDomain(_config.apiBaseUrl),
      path: AuthSession.refreshCookiePath,
    );
  }

  /// JS that sets SPA Bearer / Graph keys (values JSON-escaped).
  String buildLocalStorageScript(AuthSession session) {
    final idKey = jsonEncode(AuthSession.spaIdTokenKey);
    final graphKey = jsonEncode(AuthSession.spaGraphTokenKey);
    final idVal = jsonEncode(session.idToken);
    final graphVal = jsonEncode(session.graphAccessToken ?? '');
    return '''
(function() {
  try {
    localStorage.setItem($idKey, $idVal);
    localStorage.setItem($graphKey, $graphVal);
  } catch (e) {}
})();
''';
  }

  /// Patches `fetch` to notify Flutter on API 401 (native login, never MS SSO).
  String buildAuthExpiredHookScript({String channelName = 'PortalTvBridge'}) {
    final channel = jsonEncode(channelName);
    return '''
(function() {
  if (window.__portalTvAuthHook) return;
  window.__portalTvAuthHook = true;
  var channelName = $channel;
  var notify = function() {
    try {
      if (window[channelName] && window[channelName].postMessage) {
        window[channelName].postMessage('auth_expired');
      }
    } catch (e) {}
  };
  var origFetch = window.fetch;
  if (typeof origFetch === 'function') {
    window.fetch = function() {
      return origFetch.apply(this, arguments).then(function(res) {
        if (res && res.status === 401) notify();
        return res;
      });
    };
  }
  var XO = window.XMLHttpRequest;
  if (XO) {
    var open = XO.prototype.open;
    var send = XO.prototype.send;
    XO.prototype.open = function(method, url) {
      this.__portalTvUrl = url;
      return open.apply(this, arguments);
    };
    XO.prototype.send = function() {
      var xhr = this;
      xhr.addEventListener('load', function() {
        if (xhr.status === 401) notify();
      });
      return send.apply(this, arguments);
    };
  }
})();
''';
  }

  Future<void> injectRefreshCookie(AuthSession session) async {
    await _cookies.setCookie(buildRefreshCookie(session));
  }

  Future<void> injectLocalStorage(
    WebViewController controller,
    AuthSession session,
  ) async {
    await controller.runJavaScript(buildLocalStorageScript(session));
  }

  Future<void> injectAuthExpiredHook(WebViewController controller) async {
    await controller.runJavaScript(buildAuthExpiredHookScript());
  }
}
