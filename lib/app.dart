import 'dart:async';

import 'package:flutter/material.dart';

import 'auth/auth_repository.dart';
import 'auth/auth_session.dart';
import 'config/app_config.dart';
import 'ui/login_screen.dart';
import 'ui/splash_screen.dart';
import 'ui/tv_dashboard_screen.dart';

enum _AppPhase { splash, login, authenticated }

/// App shell: Splash → Login (Device Code) → TvDashboard WebView `/tv`.
class PortalTvApp extends StatefulWidget {
  const PortalTvApp({
    super.key,
    required this.config,
    this.authRepository,
  });

  final AppConfig config;

  /// Optional inject for tests; otherwise created and owned by this widget.
  final AuthRepository? authRepository;

  @override
  State<PortalTvApp> createState() => _PortalTvAppState();
}

class _PortalTvAppState extends State<PortalTvApp> {
  late final AuthRepository _auth;
  late final bool _ownsAuth;
  _AppPhase _phase = _AppPhase.splash;
  AuthSession? _session;

  @override
  void initState() {
    super.initState();
    _ownsAuth = widget.authRepository == null;
    _auth = widget.authRepository ?? AuthRepository(config: widget.config);
  }

  @override
  void dispose() {
    if (_ownsAuth) {
      _auth.dispose();
    }
    super.dispose();
  }

  void _goLogin() {
    setState(() {
      _phase = _AppPhase.login;
      _session = null;
    });
  }

  void _goAuthenticated(AuthSession session) {
    setState(() {
      _session = session;
      _phase = _AppPhase.authenticated;
    });
  }

  Future<void> _signOut() async {
    await _auth.clearSession();
    if (!mounted) return;
    _goLogin();
  }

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
      home: switch (_phase) {
        _AppPhase.splash => SplashScreen(
            authRepository: _auth,
            onAuthenticated: _goAuthenticated,
            onNeedLogin: _goLogin,
          ),
        _AppPhase.login => LoginScreen(
            authRepository: _auth,
            config: widget.config,
            onAuthenticated: _goAuthenticated,
          ),
        _AppPhase.authenticated => TvDashboardScreen(
            config: widget.config,
            authRepository: _auth,
            session: _session!,
            onSessionInvalid: () {
              unawaited(_signOut());
            },
          ),
      },
    );
  }
}
