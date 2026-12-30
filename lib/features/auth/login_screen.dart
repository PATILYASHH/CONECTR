import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/supabase/auth_service.dart';
import '../../core/widgets/app_page.dart';
import 'email_login_screen.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  bool _launching = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // A link that failed may be what started the app.
    _error = AuthService.linkErrorMessage(ref.read(authStateProvider).error);
  }

  Future<void> _signInWithGoogle() async {
    setState(() {
      _launching = true;
      _error = null;
    });
    try {
      await ref.read(authServiceProvider).signInWithGoogle();
    } catch (e) {
      final message = AuthService.googleErrorMessage(e);
      if (mounted) setState(() => _error = message.isEmpty ? null : message);
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  Future<void> _signIn() async {
    setState(() {
      _launching = true;
      _error = null;
    });
    try {
      await ref.read(authServiceProvider).signInWithGithub();
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authStateProvider, (_, state) {
      final message = AuthService.linkErrorMessage(state.error);
      if (message != null) setState(() => _error = message);
    });

    final google = ref.watch(googleAvailableProvider);
    return StepPage(
      picture: Image.asset(
        'assets/logo.png',
        height: 64,
        color: Theme.of(context).colorScheme.onSurface,
        semanticLabel: 'Connector logo',
      ),
      heading: 'Connector',
      text:
          'Your apps stay offline. Connector backs them up to '
          '${google ? 'your Google Drive, ' : ''}ExoCloud or GitHub, and '
          'syncs them across your phones.',
      error: _error,
      children: [
        if (google) ...[
          FilledButton.icon(
            onPressed: _launching ? null : _signInWithGoogle,
            icon: const Icon(Icons.account_circle_outlined),
            label: const Text('Continue with Google'),
          ),
          const SizedBox(height: 12),
        ],
        OutlinedButton.icon(
          onPressed: _launching
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const EmailLoginScreen()),
                ),
          icon: const Icon(Icons.mail_outline),
          label: const Text('Continue with email'),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _launching ? null : _signIn,
          icon: const Icon(Icons.code),
          label: const Text('Continue with GitHub'),
        ),
      ],
    );
  }
}
