import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

const String _defaultPortalBaseUrl =
    'https://portal-diario.gruposolucaoecia.com.br';
const String _defaultTvPath = '/tv';
const String _defaultLoginHint = 'robertomello@gscia.com.br';

enum _KioskPhase {
  /// Tela 100% Flutter (sem WebView) — único jeito confiável no Fire Stick.
  portalLogin,

  /// Carregando portal / disparando SSO.
  launchingSso,

  /// Tela Microsoft: WebView recebe o controle para senha/MFA.
  microsoftAuth,

  /// Dashboard TV autenticado.
  tvDashboard,
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  await dotenv.load(fileName: '.env');

  runApp(const KioskApp());
}

class KioskApp extends StatelessWidget {
  const KioskApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Portal Diário TV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF081E5B),
          primary: const Color(0xFF081E5B),
          secondary: const Color(0xFF2B76F7),
          surface: Colors.white,
        ),
        scaffoldBackgroundColor: const Color(0xFF081E5B),
        useMaterial3: true,
      ),
      home: const WebviewPage(),
    );
  }
}

class WebviewPage extends StatefulWidget {
  const WebviewPage({super.key});

  @override
  State<WebviewPage> createState() => _WebviewPageState();
}

class _WebviewPageState extends State<WebviewPage> with WidgetsBindingObserver {
  late final String _portalBaseUrl;
  late final String _portalHost;
  late final String _loginUrl;
  late final String _tvUrl;
  late final String _loginHint;
  late final FocusNode _rootFocus;

  WebViewController? _controller;

  Timer? _retryTimer;
  Timer? _authPollTimer;
  Timer? _ssoClickTimer;
  bool _navigatingToTv = false;
  bool _returningFromMicrosoft = false;
  bool _reachedTv = false;
  bool _webviewReady = false;
  bool _microsoftClickAttempted = false;
  String? _lastHost;
  _KioskPhase _phase = _KioskPhase.portalLogin;
  String _statusMessage = 'Pressione OK no controle para entrar';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    _rootFocus = FocusNode(debugLabel: 'kiosk-root-focus');

    _portalBaseUrl =
        (dotenv.env['PORTAL_BASE_URL'] ?? _defaultPortalBaseUrl).trim();
    _portalHost = Uri.parse(_portalBaseUrl).host;
    _loginUrl =
        _portalBaseUrl.endsWith('/') ? _portalBaseUrl : '$_portalBaseUrl/';
    final tvPath = (dotenv.env['PORTAL_TV_PATH'] ?? _defaultTvPath).trim();
    _tvUrl = '$_portalBaseUrl${tvPath.startsWith('/') ? tvPath : '/$tvPath'}';
    _loginHint = (dotenv.env['LOGIN_HINT'] ?? _defaultLoginHint).trim();

    // Captura D-pad/OK no nível do engine — funciona mesmo no Fire OS.
    HardwareKeyboard.instance.addHandler(_onHardwareKey);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rootFocus.requestFocus();
    });
  }

  bool _onHardwareKey(KeyEvent event) {
    // Só intercepta na tela Flutter de login. Depois libera as teclas
    // para o WebView (senha Microsoft).
    if (_phase != _KioskPhase.portalLogin) {
      return false;
    }
    if (event is! KeyDownEvent) {
      return false;
    }

    final key = event.logicalKey;
    final isActivate = key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA ||
        key == LogicalKeyboardKey.accept ||
        key == LogicalKeyboardKey.mediaPlayPause;

    if (!isActivate) {
      return false;
    }

    unawaited(_beginLoginFlow());
    return true;
  }

  Future<void> _beginLoginFlow() async {
    if (_phase != _KioskPhase.portalLogin) {
      return;
    }

    setState(() {
      _phase = _KioskPhase.launchingSso;
      _statusMessage = 'Abrindo login Microsoft…';
      _microsoftClickAttempted = false;
    });

    await _ensureWebView();
    await _controller!.loadRequest(Uri.parse(_loginUrl));
  }

  Future<void> _ensureWebView() async {
    if (_controller != null) {
      setState(() => _webviewReady = true);
      return;
    }

    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF081E5B))
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _onNavigationRequest,
          onPageFinished: _onPageFinished,
          onUrlChange: (change) {
            final url = change.url;
            if (url != null) {
              unawaited(_handleUrl(url));
            }
          },
          onWebResourceError: (error) {
            debugPrint('Erro ao carregar página: ${error.description}');
            _scheduleRetry();
          },
        ),
      );

    _controller = controller;
    await _configureAndroidWebView(controller);

    if (!mounted) {
      return;
    }
    setState(() => _webviewReady = true);
  }

  Future<void> _configureAndroidWebView(WebViewController controller) async {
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

  NavigationDecision _onNavigationRequest(NavigationRequest request) {
    final uri = Uri.tryParse(request.url);
    if (uri == null || _loginHint.isEmpty || _controller == null) {
      return NavigationDecision.navigate;
    }

    if (!_isMicrosoftHost(uri.host)) {
      return NavigationDecision.navigate;
    }

    if (uri.queryParameters.containsKey('login_hint')) {
      return NavigationDecision.navigate;
    }

    final params = Map<String, String>.from(uri.queryParameters);
    params['login_hint'] = _loginHint;
    final redirected = uri.replace(queryParameters: params);
    unawaited(_controller!.loadRequest(redirected));
    return NavigationDecision.prevent;
  }

  Future<void> _onPageFinished(String url) async {
    debugPrint('Página carregada: $url');
    await _handleUrl(url);
    await _tryPrefillMicrosoftLogin(url);
    await _maybeContinueAfterPortalLoad(url);
  }

  Future<void> _handleUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || _navigatingToTv) {
      return;
    }

    final host = uri.host.toLowerCase();
    final previousHost = _lastHost;
    _lastHost = host;

    if (_isMicrosoftHost(host)) {
      _returningFromMicrosoft = true;
      _stopAuthPoll();
      _ssoClickTimer?.cancel();
      if (mounted) {
        setState(() {
          _phase = _KioskPhase.microsoftAuth;
          _statusMessage =
              'Digite a senha com o teclado na tela ou pela Alexa';
        });
      }
      return;
    }

    if (host != _portalHost) {
      return;
    }

    final path = uri.path.isEmpty ? '/' : uri.path;
    final isTv = path == '/tv' || path.startsWith('/tv/');
    if (isTv) {
      _returningFromMicrosoft = false;
      _reachedTv = true;
      _stopAuthPoll();
      if (mounted) {
        setState(() => _phase = _KioskPhase.tvDashboard);
      }
      return;
    }

    final cameFromMicrosoft = _returningFromMicrosoft ||
        (previousHost != null && _isMicrosoftHost(previousHost));

    final isAuthCallback = path.startsWith('/auth') ||
        path.startsWith('/redirect') ||
        path.startsWith('/callback') ||
        uri.hasQuery ||
        uri.fragment.isNotEmpty;

    if (cameFromMicrosoft || isAuthCallback) {
      await _goToTv();
    }
  }

  Future<void> _maybeContinueAfterPortalLoad(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.host.toLowerCase() != _portalHost ||
        _controller == null) {
      return;
    }

    final path = uri.path.isEmpty ? '/' : uri.path;
    if (path == '/tv' || path.startsWith('/tv/')) {
      return;
    }

    _authPollTimer?.cancel();
    var attempts = 0;
    _authPollTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      attempts += 1;
      if (attempts > 20 || _reachedTv || _navigatingToTv) {
        timer.cancel();
        return;
      }

      try {
        final result = await _controller!.runJavaScriptReturningResult('''
          (function() {
            var text = (document.body && document.body.innerText) || '';
            var hasLoginCta = /entrar com microsoft/i.test(text);
            var hasMsal = Object.keys(localStorage || {}).some(function(k) {
              return k.toLowerCase().indexOf('msal') !== -1;
            });
            if (hasLoginCta) return 'LOGIN';
            if (hasMsal) return 'AUTH';
            return 'UNKNOWN';
          })();
        ''');

        final status = result.toString().replaceAll('"', '');
        if (status == 'AUTH') {
          timer.cancel();
          await _goToTv();
        } else if (status == 'LOGIN') {
          timer.cancel();
          await _clickMicrosoftLoginButton();
        }
      } catch (error) {
        debugPrint('Falha ao detectar estado do portal: $error');
      }
    });
  }

  Future<void> _clickMicrosoftLoginButton() async {
    if (_controller == null || _microsoftClickAttempted) {
      return;
    }
    _microsoftClickAttempted = true;

    if (mounted) {
      setState(() => _statusMessage = 'Redirecionando para Microsoft…');
    }

    try {
      final result = await _controller!.runJavaScriptReturningResult('''
        (function() {
          function visible(el) {
            if (!el) return false;
            var style = window.getComputedStyle(el);
            return style.display !== 'none' &&
              style.visibility !== 'hidden' &&
              el.offsetParent !== null;
          }
          var candidates = Array.prototype.slice.call(
            document.querySelectorAll('a, button, [role="button"]')
          );
          var el = candidates.find(function(node) {
            var text = (node.innerText || node.textContent || '').trim();
            return visible(node) && /microsoft|entrar|sign in|login/i.test(text);
          });
          if (!el) return 'NOT_FOUND';
          el.focus();
          el.click();
          return 'CLICKED';
        })();
      ''');

      final status = result.toString().replaceAll('"', '');
      debugPrint('Click Microsoft: $status');

      if (status != 'CLICKED') {
        _microsoftClickAttempted = false;
        if (mounted) {
          setState(() {
            _phase = _KioskPhase.portalLogin;
            _webviewReady = false;
            _statusMessage =
                'Não achei o botão de login. Pressione OK para tentar de novo';
          });
        }
      } else {
        // Se o redirect demorar, tenta de novo uma vez.
        _ssoClickTimer?.cancel();
        _ssoClickTimer = Timer(const Duration(seconds: 4), () {
          if (_phase == _KioskPhase.launchingSso) {
            _microsoftClickAttempted = false;
            unawaited(_clickMicrosoftLoginButton());
          }
        });
      }
    } catch (error) {
      debugPrint('Falha ao clicar login Microsoft: $error');
      _microsoftClickAttempted = false;
      if (mounted) {
        setState(() {
          _phase = _KioskPhase.portalLogin;
          _webviewReady = false;
          _statusMessage = 'Falha ao abrir login. Pressione OK para tentar';
        });
      }
    }
  }

  Future<void> _goToTv() async {
    if (_navigatingToTv || _reachedTv || _controller == null) {
      return;
    }

    _returningFromMicrosoft = false;
    _navigatingToTv = true;
    _stopAuthPoll();
    _ssoClickTimer?.cancel();
    try {
      debugPrint('Navegando para $_tvUrl');
      await _controller!.loadRequest(Uri.parse(_tvUrl));
      _reachedTv = true;
      if (mounted) {
        setState(() => _phase = _KioskPhase.tvDashboard);
      }
    } finally {
      _navigatingToTv = false;
    }
  }

  void _stopAuthPoll() {
    _authPollTimer?.cancel();
    _authPollTimer = null;
  }

  bool _isMicrosoftHost(String host) {
    final value = host.toLowerCase();
    return value.contains('login.microsoftonline.com') ||
        value.contains('login.live.com') ||
        value.contains('login.microsoft.com') ||
        value.contains('microsoftonline.com') ||
        value.contains('msauth.net');
  }

  Future<void> _tryPrefillMicrosoftLogin(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !_isMicrosoftHost(uri.host) ||
        _loginHint.isEmpty ||
        _controller == null) {
      return;
    }

    final escapedEmail =
        _loginHint.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
    try {
      await _controller!.runJavaScript('''
        (function() {
          var email = '$escapedEmail';
          var emailInput = document.querySelector(
            'input[type="email"], input[name="loginfmt"], input#i0116'
          );
          if (emailInput) {
            emailInput.focus();
            emailInput.value = email;
            emailInput.dispatchEvent(new Event('input', { bubbles: true }));
            emailInput.dispatchEvent(new Event('change', { bubbles: true }));
          }
          var passwordInput = document.querySelector(
            'input[type="password"], input[name="passwd"], input#i0118'
          );
          if (passwordInput) {
            passwordInput.focus();
          }
        })();
      ''');
    } catch (error) {
      debugPrint('Falha ao pré-preencher e-mail Microsoft: $error');
    }
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(seconds: 15), () {
      if (_reachedTv && _controller != null) {
        _controller!.loadRequest(Uri.parse(_tvUrl));
        return;
      }
      if (mounted) {
        setState(() {
          _phase = _KioskPhase.portalLogin;
          _webviewReady = false;
          _statusMessage =
              'Falha de rede. Pressione OK no controle para tentar de novo';
        });
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WakelockPlus.enable();
      if (_phase == _KioskPhase.portalLogin) {
        _rootFocus.requestFocus();
      }
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _retryTimer?.cancel();
    _ssoClickTimer?.cancel();
    _stopAuthPoll();
    _rootFocus.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showFlutterLogin = _phase == _KioskPhase.portalLogin ||
        _phase == _KioskPhase.launchingSso;
    final showWebView = _webviewReady &&
        (_phase == _KioskPhase.launchingSso ||
            _phase == _KioskPhase.microsoftAuth ||
            _phase == _KioskPhase.tvDashboard);
    final showMicrosoftHint = _phase == _KioskPhase.microsoftAuth;

    return Scaffold(
      backgroundColor: const Color(0xFF081E5B),
      body: Focus(
        focusNode: _rootFocus,
        autofocus: true,
        canRequestFocus: showFlutterLogin,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // WebView só entra na árvore depois do OK — assim o D-pad
            // não é engolido pelo Platform View no Fire Stick.
            if (showWebView) WebViewWidget(controller: _controller!),
            if (showFlutterLogin) _buildLoginScreen(context),
            if (showMicrosoftHint) _buildMicrosoftHint(),
          ],
        ),
      ),
    );
  }

  Widget _buildLoginScreen(BuildContext context) {
    final launching = _phase == _KioskPhase.launchingSso;

    return Material(
      color: const Color(0xFF081E5B),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 48),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text(
                    'Portal Diário TV',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 42,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Conta: $_loginHint',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 22,
                    ),
                  ),
                  const SizedBox(height: 40),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFF2B76F7),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white, width: 3),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF2B76F7).withValues(alpha: 0.45),
                          blurRadius: 24,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: launching ? null : _beginLoginFlow,
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 460,
                          height: 80,
                          child: Center(
                            child: launching
                                ? const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      SizedBox(
                                        width: 26,
                                        height: 26,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 3,
                                          color: Colors.white,
                                        ),
                                      ),
                                      SizedBox(width: 16),
                                      Text(
                                        'Aguarde…',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 26,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  )
                                : const Text(
                                    'OK — Entrar com Microsoft',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 26,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    _statusMessage,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.8),
                      fontSize: 18,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMicrosoftHint() {
    return Positioned(
      left: 24,
      right: 24,
      bottom: 24,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.75),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Text(
              _statusMessage,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
          ),
        ),
      ),
    );
  }
}
