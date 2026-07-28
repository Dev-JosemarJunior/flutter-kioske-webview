import 'package:flutter/material.dart';

import '../auth/auth_repository.dart';
import '../auth/auth_session.dart';

/// Boot screen: restore secure session, refresh if needed, then route.
///
/// Never mounts a WebView.
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    required this.authRepository,
    required this.onAuthenticated,
    required this.onNeedLogin,
  });

  final AuthRepository authRepository;
  final void Function(AuthSession session) onAuthenticated;
  final VoidCallback onNeedLogin;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  String _status = 'Restaurando sessão…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  Future<void> _bootstrap() async {
    try {
      final restored = await widget.authRepository.restoreSession();
      if (!mounted) return;

      if (restored == null) {
        widget.onNeedLogin();
        return;
      }

      if (!restored.isExpired() && !restored.isNearExpiry()) {
        widget.onAuthenticated(restored);
        return;
      }

      setState(() => _status = 'Renovando sessão…');
      try {
        final refreshed =
            await widget.authRepository.refreshSession(restored.refreshToken);
        if (!mounted) return;
        widget.onAuthenticated(refreshed);
      } catch (_) {
        await widget.authRepository.clearSession();
        if (!mounted) return;
        widget.onNeedLogin();
      }
    } catch (_) {
      if (!mounted) return;
      widget.onNeedLogin();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF081E5B),
      body: SafeArea(
        child: Center(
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
              const SizedBox(height: 32),
              const SizedBox(
                width: 48,
                height: 48,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  color: Color(0xFF2B76F7),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                _status,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 22,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
