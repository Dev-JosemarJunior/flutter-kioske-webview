import 'package:flutter/material.dart';

import '../auth/auth_repository.dart';
import '../auth/auth_session.dart';
import '../config/app_config.dart';

enum LoginPhase {
  idle,
  loading,
  pending,
  slowDown,
  error,
  expired,
  success,
}

/// TV-first Device Code login. No WebView in the tree.
class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.authRepository,
    required this.config,
    required this.onAuthenticated,
  });

  final AuthRepository authRepository;
  final AppConfig config;
  final void Function(AuthSession session) onAuthenticated;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  LoginPhase _phase = LoginPhase.idle;
  DeviceCodeStart? _start;
  String? _errorMessage;
  CancellationToken? _cancel;
  bool _busy = false;

  static const Color _primary = Color(0xFF081E5B);
  static const Color _accent = Color(0xFF2B76F7);

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _startFlow() async {
    if (_busy) return;
    _busy = true;
    _cancel?.cancel();
    final cancel = CancellationToken();
    _cancel = cancel;

    setState(() {
      _phase = LoginPhase.loading;
      _start = null;
      _errorMessage = null;
    });

    try {
      final start = await widget.authRepository.startDeviceAuth();
      if (!mounted || !identical(_cancel, cancel) || cancel.isCancelled) {
        return;
      }

      setState(() {
        _start = start;
        _phase = LoginPhase.pending;
      });

      final session = await widget.authRepository.pollUntilAuthorized(
        start: start,
        cancel: cancel,
        onPoll: (result) {
          if (!mounted || !identical(_cancel, cancel) || cancel.isCancelled) {
            return;
          }
          switch (result) {
            case DevicePollPending(:final slowDown):
              setState(() {
                _phase =
                    slowDown ? LoginPhase.slowDown : LoginPhase.pending;
              });
            case DevicePollAuthorized():
              break;
            case DevicePollTerminalError():
              break;
          }
        },
      );

      if (!mounted || !identical(_cancel, cancel) || cancel.isCancelled) {
        return;
      }
      setState(() => _phase = LoginPhase.success);
      widget.onAuthenticated(session);
    } on CancelledException {
      if (!mounted || !identical(_cancel, cancel)) return;
      setState(() {
        _phase = LoginPhase.idle;
        _start = null;
        _errorMessage = null;
      });
    } on AuthApiException catch (e) {
      if (!mounted || !identical(_cancel, cancel)) return;
      setState(() {
        _phase =
            e.error == 'expired_token' ? LoginPhase.expired : LoginPhase.error;
        _errorMessage = e.message;
      });
    } catch (e) {
      if (!mounted || !identical(_cancel, cancel)) return;
      setState(() {
        _phase = LoginPhase.error;
        _errorMessage = 'Falha inesperada. Tente novamente.';
      });
    } finally {
      if (identical(_cancel, cancel)) {
        _busy = false;
      }
    }
  }

  void _cancelFlow() {
    final cancel = _cancel;
    cancel?.cancel();
    _busy = false;
    setState(() {
      _phase = LoginPhase.idle;
      _start = null;
      _errorMessage = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _primary,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight - 48),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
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
                        const SizedBox(height: 8),
                        Text(
                          'Login Device Code',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _accent,
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (widget.config.loginHint.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text(
                            'Conta sugerida: ${widget.config.loginHint}',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.7),
                              fontSize: 20,
                            ),
                          ),
                        ],
                        const SizedBox(height: 28),
                        _buildBody(),
                        const SizedBox(height: 16),
                        _buildActions(),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildBody() {
    switch (_phase) {
      case LoginPhase.idle:
        return const _StatusMessage(
          'Pressione Iniciar e autorize no celular em microsoft.com/devicelogin',
        );
      case LoginPhase.loading:
        return const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 48,
              height: 48,
              child: CircularProgressIndicator(color: _accent, strokeWidth: 3),
            ),
            SizedBox(height: 20),
            _StatusMessage('Obtendo código…'),
          ],
        );
      case LoginPhase.pending:
      case LoginPhase.slowDown:
        final start = _start;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              start?.userCode ?? '—',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 64,
                fontWeight: FontWeight.w800,
                letterSpacing: 4,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              start?.verificationUri ?? 'https://microsoft.com/devicelogin',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _accent,
                fontSize: 26,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (start?.verificationUriComplete != null) ...[
              const SizedBox(height: 12),
              Text(
                start!.verificationUriComplete!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: 18,
                ),
              ),
            ],
            const SizedBox(height: 24),
            _StatusMessage(
              _phase == LoginPhase.slowDown
                  ? 'Aguardando… (servidor pediu intervalo maior)'
                  : 'Aguardando autorização no celular…',
            ),
            const SizedBox(height: 16),
            const SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(color: _accent, strokeWidth: 3),
            ),
          ],
        );
      case LoginPhase.error:
        return _StatusMessage(
          _errorMessage ?? 'Não foi possível autenticar.',
          emphasize: true,
        );
      case LoginPhase.expired:
        return _StatusMessage(
          _errorMessage ?? 'O código expirou. Inicie novamente.',
          emphasize: true,
        );
      case LoginPhase.success:
        return const _StatusMessage('Autenticado. Abrindo painel…');
    }
  }

  Widget _buildActions() {
    switch (_phase) {
      case LoginPhase.idle:
        return _TvButton(
          key: const Key('login_start'),
          label: 'Iniciar',
          autofocus: true,
          primary: true,
          onPressed: _startFlow,
        );
      case LoginPhase.loading:
        return const SizedBox(height: 64);
      case LoginPhase.pending:
      case LoginPhase.slowDown:
        return _TvButton(
          key: const Key('login_cancel'),
          label: 'Cancelar',
          autofocus: true,
          primary: false,
          onPressed: _cancelFlow,
        );
      case LoginPhase.error:
      case LoginPhase.expired:
        return _TvButton(
          key: const Key('login_retry'),
          label: 'Tentar novamente',
          autofocus: true,
          primary: true,
          onPressed: _startFlow,
        );
      case LoginPhase.success:
        return const SizedBox(height: 64);
    }
  }
}

class _StatusMessage extends StatelessWidget {
  const _StatusMessage(this.text, {this.emphasize = false});

  final String text;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(
        color: emphasize
            ? const Color(0xFFFFB4A8)
            : Colors.white.withValues(alpha: 0.9),
        fontSize: 22,
        height: 1.35,
        fontWeight: emphasize ? FontWeight.w600 : FontWeight.w400,
      ),
    );
  }
}

class _TvButton extends StatelessWidget {
  const _TvButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.primary,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool primary;
  final bool autofocus;

  static const Color _accent = Color(0xFF2B76F7);

  @override
  Widget build(BuildContext context) {
    final child = Text(
      label,
      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
    );

    if (primary) {
      return SizedBox(
        height: 64,
        width: 320,
        child: FilledButton(
          autofocus: autofocus,
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: _accent,
            foregroundColor: Colors.white,
            minimumSize: const Size(320, 64),
          ),
          child: child,
        ),
      );
    }

    return SizedBox(
      height: 64,
      width: 320,
      child: OutlinedButton(
        autofocus: autofocus,
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: const BorderSide(color: Colors.white70, width: 2),
          minimumSize: const Size(320, 64),
        ),
        child: child,
      ),
    );
  }
}
