import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../auth/auth_repository.dart';
import '../auth/auth_session.dart';
import '../config/app_config.dart';
import '../webview/session_injector.dart';
import '../webview/tv_webview.dart';

/// Authenticated kiosk shell: SessionInjector + WebView `/tv` only.
///
/// WebView mounts only after a fresh session is ensured. Never opens Microsoft SSO.
class TvDashboardScreen extends StatefulWidget {
  const TvDashboardScreen({
    super.key,
    required this.config,
    required this.authRepository,
    required this.session,
    required this.onSessionInvalid,
    this.networkRetryDelay = const Duration(seconds: 15),
  });

  final AppConfig config;
  final AuthRepository authRepository;
  final AuthSession session;
  final VoidCallback onSessionInvalid;
  final Duration networkRetryDelay;

  @override
  State<TvDashboardScreen> createState() => _TvDashboardScreenState();
}

class _TvDashboardScreenState extends State<TvDashboardScreen>
    with WidgetsBindingObserver {
  late AuthSession _session;
  WebViewController? _controller;
  SessionInjector? _injector;

  bool _preparing = true;
  bool _storageInjected = false;
  bool _loadingTv = false;
  bool _reachedTv = false;
  String _status = 'Preparando sessão…';
  Timer? _retryTimer;

  @override
  void initState() {
    super.initState();
    _session = widget.session;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Landscape / immersive / wakelock are owned by main(); keep observer for future.
  }

  Future<void> _bootstrap() async {
    try {
      setState(() {
        _preparing = true;
        _status = 'Preparando sessão…';
      });

      var session = _session;
      if (session.isExpired() || session.isNearExpiry()) {
        setState(() => _status = 'Renovando sessão…');
        session = await widget.authRepository.refreshSession(session.refreshToken);
      }

      if (!mounted) return;
      _session = session;

      final injector = SessionInjector(config: widget.config);
      await injector.injectRefreshCookie(session);

      if (!mounted) return;

      final controller = await createTvWebViewController(
        config: widget.config,
        onPageFinished: _onPageFinished,
        onWebResourceError: _onWebResourceError,
        onBridgeMessage: _onBridgeMessage,
      );

      if (!mounted) return;

      setState(() {
        _injector = injector;
        _controller = controller;
        _preparing = false;
        _status = 'Carregando dashboard…';
        _storageInjected = false;
        _loadingTv = false;
        _reachedTv = false;
      });

      // First load on portal origin so localStorage lands on the SPA host.
      await controller.loadRequest(Uri.parse(widget.config.portalBaseUrl));
    } catch (_) {
      if (!mounted) return;
      await widget.authRepository.clearSession();
      if (!mounted) return;
      widget.onSessionInvalid();
    }
  }

  void _onBridgeMessage(String message) {
    if (message == 'auth_expired') {
      unawaited(_handleAuthExpired());
    }
  }

  Future<void> _handleAuthExpired() async {
    _retryTimer?.cancel();
    await widget.authRepository.clearSession();
    if (!mounted) return;
    widget.onSessionInvalid();
  }

  Future<void> _onPageFinished(String url) async {
    final controller = _controller;
    final injector = _injector;
    if (controller == null || injector == null) {
      return;
    }

    final uri = Uri.tryParse(url);
    if (uri == null) {
      return;
    }

    final portal = SessionInjector.portalHost(widget.config.portalBaseUrl)
        .toLowerCase();
    if (uri.host.toLowerCase() != portal) {
      return;
    }

    if (!_storageInjected) {
      try {
        await injector.injectLocalStorage(controller, _session);
        await injector.injectAuthExpiredHook(controller);
        _storageInjected = true;
      } catch (error) {
        debugPrint('Falha ao injetar localStorage: $error');
        return;
      }

      if (_loadingTv) {
        return;
      }
      _loadingTv = true;
      try {
        await controller.loadRequest(Uri.parse(widget.config.tvUrl));
      } finally {
        _loadingTv = false;
      }
      return;
    }

    final path = uri.path.isEmpty ? '/' : uri.path;
    if (path == '/tv' || path.startsWith('/tv/')) {
      _reachedTv = true;
      _retryTimer?.cancel();
      if (mounted) {
        setState(() => _status = '');
      }
    }
  }

  void _onWebResourceError(WebResourceError error) {
    debugPrint('Erro WebView: ${error.description}');
    _scheduleRetry();
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (!mounted) return;
    setState(() => _status = 'Falha de rede. Tentando novamente…');
    _retryTimer = Timer(widget.networkRetryDelay, () {
      final controller = _controller;
      if (controller == null || !mounted) {
        return;
      }
      if (_reachedTv || _storageInjected) {
        unawaited(controller.loadRequest(Uri.parse(widget.config.tvUrl)));
      } else {
        unawaited(controller.loadRequest(Uri.parse(widget.config.portalBaseUrl)));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final showWebView = !_preparing && controller != null;

    return Scaffold(
      backgroundColor: const Color(0xFF081E5B),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (showWebView) WebViewWidget(controller: controller),
          if (_preparing || _status.isNotEmpty)
            ColoredBox(
              color: showWebView
                  ? Colors.black.withValues(alpha: 0.45)
                  : const Color(0xFF081E5B),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 48,
                      height: 48,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: Color(0xFF2B76F7),
                      ),
                    ),
                    if (_status.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 48),
                        child: Text(
                          _status,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.9),
                            fontSize: 22,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
