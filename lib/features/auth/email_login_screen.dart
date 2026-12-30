import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/providers.dart';
import '../../core/supabase/auth_service.dart';
import '../../core/widgets/app_page.dart';

/// Two steps on one screen: email → the link in it, or its code. Signing in
/// swaps the gate underneath this route, so on success it just pops.
class EmailLoginScreen extends ConsumerStatefulWidget {
  const EmailLoginScreen({super.key});

  @override
  ConsumerState<EmailLoginScreen> createState() => _EmailLoginScreenState();
}

class _EmailLoginScreenState extends ConsumerState<EmailLoginScreen> {
  final _emailController = TextEditingController();
  final _codeController = TextEditingController();

  /// Null while still on the email step.
  String? _sentTo;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _sendEmail() async {
    final email = _emailController.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }
    await _run(() async {
      await ref.read(authServiceProvider).sendSignInEmail(email);
      _codeController.clear();
      setState(() => _sentTo = email);
    });
  }

  Future<void> _verify() async {
    final code = _codeController.text.trim();
    // Supabase's default is 6 digits; the project can raise it to 10.
    if (code.length < 6) {
      setState(() => _error = 'Enter the code from the email.');
      return;
    }
    await _run(
      () => ref.read(authServiceProvider).verifyEmailCode(_sentTo!, code),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sentTo = _sentTo;

    // By link or by code, this is how either ends.
    ref.listen(currentUserIdProvider, (_, userId) {
      if (userId != null) Navigator.of(context).pop();
    });
    ref.listen(authStateProvider, (_, state) {
      final message = AuthService.linkErrorMessage(state.error);
      if (message != null) setState(() => _error = message);
    });

    return AppPage(
      title: const Text('Email'),
      children: [
        if (sentTo == null) ...[
          const PageIntro(
            "We'll email you a sign-in link. New here? This creates your "
            'account.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            autofocus: true,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Email'),
            onSubmitted: (_) => _sendEmail(),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _sendEmail,
            child: Text(_busy ? 'Sending…' : 'Send email'),
          ),
        ] else ...[
          PageIntro(
            'We sent an email to $sentTo. Open the link in it on this phone. '
            'If it has a code instead, enter that here.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _codeController,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 10,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Code',
              counterText: '',
            ),
            onSubmitted: (_) => _verify(),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _verify,
            child: Text(_busy ? 'Checking…' : 'Sign in'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _busy ? null : _sendEmail,
            child: const Text('Send a new email'),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _sentTo = null;
                    _error = null;
                  }),
            child: const Text('Use a different email'),
          ),
        ],
        if (_error != null) ...[const SizedBox(height: 16), ErrorText(_error!)],
      ],
    );
  }
}
