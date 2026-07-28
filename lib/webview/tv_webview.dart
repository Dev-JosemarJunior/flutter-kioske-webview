import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../config/app_config.dart';
import 'session_injector.dart';

const String kPortalTvBridgeChannel = 'PortalTvBridge';

/// Whether [host] is a Microsoft login / SSO host (must never be used).
bool isMicrosoftAuthHost(String host) {
  final value = host.toLowerCase();
  return value.contains('login.microsoftonline.com') ||
      value.contains('login.live.com') ||
      value.contains('login.microsoft.com') ||
      value.contains('microsoftonline.com') ||
      value.contains('msauth.net');
}

/// Kiosk navigation: portal + API hosts only; block Microsoft SSO hosts.
NavigationDecision decideTvNavigation({
  required String url,
  required AppConfig config,
}) {
  final uri = Uri.tryParse(url);
  if (uri == null) {
    return NavigationDecision.prevent;
  }

  final scheme = uri.scheme.toLowerCase();
  if (scheme == 'about' || scheme == 'data' || scheme == 'blob') {
    return NavigationDecision.navigate;
  }

  final host = uri.host.toLowerCase();
  if (host.isEmpty) {
    return NavigationDecision.prevent;
  }

  if (isMicrosoftAuthHost(host)) {
    return NavigationDecision.prevent;
  }

  final portal = SessionInjector.portalHost(config.portalBaseUrl).toLowerCase();
  final api = SessionInjector.apiCookieDomain(config.apiBaseUrl).toLowerCase();
  if (host == portal || host == api) {
    return NavigationDecision.navigate;
  }

  return NavigationDecision.prevent;
}

/// Creates a JS-enabled [WebViewController] for `/tv` (call only after auth OK).
Future<WebViewController> createTvWebViewController({
  required AppConfig config,
  required void Function(String url) onPageFinished,
  required void Function(WebResourceError error) onWebResourceError,
  required void Function(String message) onBridgeMessage,
  Color backgroundColor = const Color(0xFF081E5B),
}) async {
  late final WebViewController controller;
  controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(backgroundColor)
    ..addJavaScriptChannel(
      kPortalTvBridgeChannel,
      onMessageReceived: (JavaScriptMessage message) {
        onBridgeMessage(message.message);
      },
    )
    ..setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) => decideTvNavigation(
          url: request.url,
          config: config,
        ),
        onPageFinished: onPageFinished,
        onWebResourceError: onWebResourceError,
      ),
    );

  await configureAndroidTvWebView(controller);
  return controller;
}

Future<void> configureAndroidTvWebView(WebViewController controller) async {
  if (controller.platform is! AndroidWebViewController) {
    return;
  }

  final androidController = controller.platform as AndroidWebViewController;
  await androidController.setMediaPlaybackRequiresUserGesture(false);

  final cookieManager = WebViewCookieManager();
  if (cookieManager.platform is AndroidWebViewCookieManager) {
    await (cookieManager.platform as AndroidWebViewCookieManager)
        .setAcceptThirdPartyCookies(androidController, true);
  }
}
