import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_webview/config/app_config.dart';
import 'package:kiosk_webview/webview/tv_webview.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  const config = AppConfig(
    portalBaseUrl: 'https://portal.example',
    portalTvPath: '/tv',
    loginHint: 'tv@example.com',
    apiBaseUrl: 'https://api.example.com/api',
  );

  group('decideTvNavigation', () {
    test('allows portal and API hosts', () {
      expect(
        decideTvNavigation(
          url: 'https://portal.example/tv',
          config: config,
        ),
        NavigationDecision.navigate,
      );
      expect(
        decideTvNavigation(
          url: 'https://api.example.com/api/auth/refresh',
          config: config,
        ),
        NavigationDecision.navigate,
      );
    });

    test('blocks Microsoft SSO hosts', () {
      expect(
        decideTvNavigation(
          url: 'https://login.microsoftonline.com/common/oauth2/v2.0/authorize',
          config: config,
        ),
        NavigationDecision.prevent,
      );
      expect(isMicrosoftAuthHost('login.microsoftonline.com'), isTrue);
    });

    test('blocks unrelated hosts', () {
      expect(
        decideTvNavigation(
          url: 'https://evil.example/phish',
          config: config,
        ),
        NavigationDecision.prevent,
      );
    });

    test('allows about:blank', () {
      expect(
        decideTvNavigation(url: 'about:blank', config: config),
        NavigationDecision.navigate,
      );
    });
  });
}
