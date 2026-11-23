import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/providers.dart';
import '../../core/utils/validators.dart';
import '../../data/repositories/auth_repository.dart';
import '../../l10n/l10n.dart';
import 'auth_widgets.dart';

/// Login and Register on one screen (RSW3 UD4 steps 1-2, FR10, FR11),
/// plus Google sign-in and the way into "Forgot password".
class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key, this.register = false, this.email = ''});

  /// Open on the Register tab (from "Forgot password" when the email has no account).
  final bool register;
  final String email;

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  late bool _isRegister = widget.register;
  bool _busy = false;
  bool _googleBusy = false;
  String? _error;
  AuthFailureCode? _errorCode;
  bool _tried = false; // after the first try, errors update while typing

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    setState(() => _tried = true);
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
      _errorCode = null;
    });
    final auth = ref.read(authRepositoryProvider);
    try {
      if (_isRegister) {
        final signedIn = await auth.register(_email.text, _password.text);
        // Email confirmation on: Supabase emailed a 6-digit code.
        if (!signedIn && mounted) {
          context.push(Uri(path: Routes.verifyEmail, queryParameters: {'email': _email.text.trim()}).toString());
        }
      } else {
        await auth.login(_email.text, _password.text);
      }
      // On success the router redirects to the dashboard automatically.
    } on AuthFailure catch (e) {
      if (!mounted) return;
      if (e.code == AuthFailureCode.emailNotConfirmed) {
        // Signed up earlier but never entered the code: send a new one.
        await auth.resendSignupCode(_email.text).catchError((_) {});
        if (mounted) context.push(Uri(path: Routes.verifyEmail, queryParameters: {'email': _email.text.trim()}).toString());
      } else {
        setState(() {
          _error = e.text(context.l10n);
          _errorCode = e.code;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _google() async {
    setState(() {
      _googleBusy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).signInWithGoogle();
    } on AuthFailure catch (e) {
      if (mounted) setState(() => _error = e.text(context.l10n));
    } finally {
      // The browser is open now; the router takes over when the session arrives.
      if (mounted) setState(() => _googleBusy = false);
    }
  }

  void _setMode(bool register) {
    if (register == _isRegister) return;
    setState(() {
      _isRegister = register;
      _error = null;
      _errorCode = null;
      _tried = false;
    });
    // reset() clears the error messages; newer Flutter versions also empty the fields, so what
    // the user typed is put back (switching to Register keeps the email).
    final email = _email.text, password = _password.text;
    _formKey.currentState?.reset();
    _email.text = email;
    _password.text = password;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final busy = _busy || _googleBusy;
    return AuthScaffold(
      title: _isRegister ? t.authCreateTitle : t.authWelcomeBack,
      subtitle: _isRegister ? t.authCreateSub : t.authLoginSub,
      child: Form(
        key: _formKey,
        autovalidateMode: _tried ? AutovalidateMode.onUserInteraction : AutovalidateMode.disabled,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text(t.authLogin), icon: const Icon(Icons.login)),
                  ButtonSegment(value: true, label: Text(t.authRegister), icon: const Icon(Icons.person_add_alt)),
                ],
                selected: {_isRegister},
                showSelectedIcon: false,
                onSelectionChanged: busy ? null : (s) => _setMode(s.first),
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: t.authEmail, prefixIcon: const Icon(Icons.email_outlined)),
                validator: (v) => Validators.email(t, v),
              ),
              const SizedBox(height: 16),
              PasswordField(
                key: ValueKey('password-$_isRegister'),
                controller: _password,
                label: t.authPassword,
                newPassword: _isRegister,
                showStrength: _isRegister,
                helper: _isRegister ? t.authPasswordRule : null,
                textInputAction: _isRegister ? TextInputAction.next : TextInputAction.done,
                onSubmitted: _isRegister ? null : (_) => _submit(),
                validator: (v) => _isRegister ? Validators.password(t, v) : Validators.loginPassword(t, v),
              ),
              if (_isRegister) ...[
                const SizedBox(height: 16),
                PasswordField(
                  controller: _confirm,
                  label: t.authConfirmPassword,
                  newPassword: true,
                  onSubmitted: (_) => _submit(),
                  validator: (v) => v != _password.text ? t.valPasswordMismatch : null,
                ),
              ] else
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: busy
                        ? null
                        : () => context.push(Uri(
                              path: Routes.forgotPassword,
                              queryParameters: {if (_email.text.trim().isNotEmpty) 'email': _email.text.trim()},
                            ).toString()),
                    child: Text(t.authForgot),
                  ),
                ),
              if (_error != null) AuthError(_error!),
              if (_errorCode == AuthFailureCode.notRegistered)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _setMode(true),
                    icon: const Icon(Icons.person_add_alt),
                    label: Text(t.authRegisterThisEmail),
                  ),
                ),
              SizedBox(height: _isRegister || _error != null ? 20 : 4),
              BusyButton(label: _isRegister ? t.authRegister : t.authLogin, busy: _busy, onPressed: _submit),
              const OrDivider(),
              GoogleButton(onPressed: _google, busy: _googleBusy),
              const SizedBox(height: 8),
              TextButton(
                onPressed: busy ? null : () => _setMode(!_isRegister),
                child: Text(_isRegister ? t.authSwitchToLogin : t.authSwitchToRegister),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
