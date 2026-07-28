import 'package:flutter/material.dart';

import '../auth/auth_session.dart';

/// Temporary post-auth shell until T-K3 mounts WebView `/tv`.
class AuthenticatedPlaceholder extends StatelessWidget {
  const AuthenticatedPlaceholder({
    super.key,
    required this.session,
    this.onSignOut,
  });

  final AuthSession session;
  final VoidCallback? onSignOut;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF081E5B),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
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
                      fontSize: 40,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Sessão autenticada',
                    textAlign: TextAlign.center,
                    key: Key('authenticated_placeholder'),
                    style: TextStyle(
                      color: Color(0xFF2B76F7),
                      fontSize: 28,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Dashboard WebView chega em T-K3',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.75),
                      fontSize: 20,
                    ),
                  ),
                  if (onSignOut != null) ...[
                    const SizedBox(height: 32),
                    SizedBox(
                      height: 64,
                      width: 280,
                      child: OutlinedButton(
                        autofocus: true,
                        onPressed: onSignOut,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white70, width: 2),
                          minimumSize: const Size(280, 64),
                        ),
                        child: const Text(
                          'Sair',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
