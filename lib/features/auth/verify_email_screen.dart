import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/providers.dart';
import '../../data/repositories/auth_repository.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/feedback.dart';
import 'auth_widgets.dart';

/// After sign-up when the Supabase project asks for email confirmation:
/// the user types the 6-digit code from the email. Success signs them in.
class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key, required this.email});
  final String email;

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  final _formKey = GlobalKey<FormState>();
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).verifySignupCode(widget.email, _code.text);
      // Signed in: the router opens the app.
    } on AuthFailure catch (e) {
      if (mounted) setState(() => _error = e.text(context.l10n));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _resend() async {
    try {
      await ref.read(authRepositoryProvider).resendSignupCode(widget.email);
      if (mounted) showSnack(context, context.l10n.authCodeResent);
      return true;
    } on AuthFailure catch (e) {
      if (mounted) setState(() => _error = e.text(context.l10n));
      return false;
    }
  }

  void _back() => context.canPop() ? context.pop() : context.go(Routes.auth);

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return AuthScaffold(
      title: t.authVerifyTitle,
      subtitle: '${t.authCodeSent(widget.email)} ${t.authVerifyIntro}',
      onBack: _busy ? null : _back,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.mark_email_unread_outlined, size: 48),
            const SizedBox(height: 16),
            CodeField(controller: _code, onCompleted: _verify),
            if (_error != null) AuthError(_error!),
            const SizedBox(height: 20),
            BusyButton(label: t.authVerify, busy: _busy, onPressed: _verify),
            const SizedBox(height: 4),
            ResendCodeButton(onResend: _resend),
            TextButton(onPressed: _busy ? null : _back, child: Text(t.authBackToLogin)),
          ],
        ),
      ),
    );
  }
}
