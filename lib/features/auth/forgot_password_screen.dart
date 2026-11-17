import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/providers.dart';
import '../../core/utils/validators.dart';
import '../../data/repositories/auth_repository.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/feedback.dart';
import 'auth_widgets.dart';

/// Forgot password in three steps: email -> 6-digit code from the email -> new password.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key, this.email = ''});
  final String email;

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

enum _Step { email, code, password }

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  _Step _step = _Step.email;
  bool _busy = false;
  String? _error;
  AuthFailureCode? _errorCode;
  bool _tried = false;

  late final AuthRepository _auth = ref.read(authRepositoryProvider);

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    // Left before saving a new password: let the router take a signed-in user into the app.
    if (_auth.recovering.value) Future.microtask(() => _auth.recovering.value = false);
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    FocusScope.of(context).unfocus();
    setState(() => _tried = true);
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
      _errorCode = null;
    });
    try {
      await action();
    } on AuthFailure catch (e) {
      if (mounted) {
        setState(() {
          _error = e.text(context.l10n);
          _errorCode = e.code;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() => _run(() async {
        await _auth.sendResetCode(_email.text);
        if (mounted) setState(() => _step = _Step.code);
      });

  Future<bool> _resend() async {
    try {
      await _auth.sendResetCode(_email.text);
      if (mounted) showSnack(context, context.l10n.authCodeResent);
      return true;
    } on AuthFailure catch (e) {
      if (mounted) setState(() => _error = e.text(context.l10n));
      return false;
    }
  }

  Future<void> _verify() => _run(() async {
        _auth.recovering.value = true; // the code signs the user in; stay here
        try {
          await _auth.verifyResetCode(_email.text, _code.text);
        } catch (_) {
          _auth.recovering.value = false;
          rethrow;
        }
        if (mounted) setState(() => _step = _Step.password);
      });

  Future<void> _save() => _run(() async {
        await _auth.changePassword(_password.text);
        if (!mounted) return;
        showSnack(context, context.l10n.authPasswordReset);
        _auth.recovering.value = false; // router now moves to the app
      });

  void _back() {
    if (_busy) return;
    if (_step == _Step.code) {
      setState(() {
        _step = _Step.email;
        _error = null;
        _code.clear();
      });
    } else if (context.canPop()) {
      context.pop();
    } else {
      context.go(Routes.auth);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final (title, subtitle) = switch (_step) {
      _Step.email => (t.authResetTitle, t.authResetIntro),
      _Step.code => (t.authResetTitle, t.authCodeSent(_email.text.trim())),
      _Step.password => (t.authNewPasswordTitle, t.authPasswordRule),
    };
    return PopScope(
      canPop: _step == _Step.email && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step == _Step.code) _back();
      },
      child: AuthScaffold(
        title: title,
        subtitle: subtitle,
        onBack: _step == _Step.password ? null : _back,
        child: Form(
          key: _formKey,
          autovalidateMode: _tried ? AutovalidateMode.onUserInteraction : AutovalidateMode.disabled,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StepDots(
                labels: [t.authStepEmail, t.authStepCode, t.authStepPassword],
                current: _step.index,
              ),
              const SizedBox(height: 20),
              ...switch (_step) {
                _Step.email => [
                    TextFormField(
                      controller: _email,
                      autofocus: _email.text.isEmpty,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _sendCode(),
                      decoration: InputDecoration(labelText: t.authEmail, prefixIcon: const Icon(Icons.email_outlined)),
                      validator: (v) => Validators.email(t, v),
                    ),
                    if (_error != null) AuthError(_error!),
                    if (_errorCode == AuthFailureCode.notRegistered)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => context.go(Uri(
                            path: Routes.auth,
                            queryParameters: {'register': '1', 'email': _email.text.trim()},
                          ).toString()),
                          icon: const Icon(Icons.person_add_alt),
                          label: Text(t.authRegisterThisEmail),
                        ),
                      ),
                    const SizedBox(height: 20),
                    BusyButton(label: t.authSendCode, busy: _busy, onPressed: _sendCode),
                  ],
                _Step.code => [
                    CodeField(controller: _code, onCompleted: _verify),
                    if (_error != null) AuthError(_error!),
                    const SizedBox(height: 20),
                    BusyButton(label: t.authVerifyCode, busy: _busy, onPressed: _verify),
                    const SizedBox(height: 4),
                    ResendCodeButton(onResend: _resend),
                    TextButton(onPressed: _busy ? null : _back, child: Text(t.authChangeEmail)),
                  ],
                _Step.password => [
                    Text(_email.text.trim(), style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    PasswordField(
                      controller: _password,
                      label: t.authNewPassword,
                      newPassword: true,
                      showStrength: true,
                      textInputAction: TextInputAction.next,
                      validator: (v) => Validators.password(t, v),
                    ),
                    const SizedBox(height: 16),
                    PasswordField(
                      controller: _confirm,
                      label: t.authConfirmPassword,
                      newPassword: true,
                      onSubmitted: (_) => _save(),
                      validator: (v) => v != _password.text ? t.valPasswordMismatch : null,
                    ),
                    if (_error != null) AuthError(_error!),
                    const SizedBox(height: 20),
                    BusyButton(label: t.authSaveNewPassword, busy: _busy, onPressed: _save),
                  ],
              },
            ],
          ),
        ),
      ),
    );
  }
}

/// Three numbered dots joined by lines, the current one filled.
class StepDots extends StatelessWidget {
  const StepDots({super.key, required this.labels, required this.current});
  final List<String> labels;
  final int current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final children = <Widget>[];
    for (var i = 0; i < labels.length; i++) {
      final done = i < current;
      final active = i == current;
      if (i > 0) {
        children.add(Expanded(
          child: Container(
            height: 2,
            margin: const EdgeInsets.only(bottom: 18),
            color: i <= current ? scheme.primary : scheme.outlineVariant,
          ),
        ));
      }
      children.add(Column(mainAxisSize: MainAxisSize.min, children: [
        CircleAvatar(
          radius: 13,
          backgroundColor: done || active ? scheme.primary : scheme.surfaceContainerHighest,
          foregroundColor: done || active ? scheme.onPrimary : scheme.onSurfaceVariant,
          child: done ? const Icon(Icons.check, size: 16) : Text('${i + 1}', style: const TextStyle(fontSize: 13)),
        ),
        const SizedBox(height: 4),
        Text(labels[i],
            style: theme.textTheme.labelSmall?.copyWith(
                color: active ? scheme.primary : scheme.onSurfaceVariant, fontWeight: active ? FontWeight.w600 : null)),
      ]));
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: children);
  }
}
