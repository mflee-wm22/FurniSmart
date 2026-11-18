import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../l10n/l10n.dart';

/// Shared layout for the login, register, reset-password and verify screens:
/// a soft brown header with the logo, then the form on a rounded sheet.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({super.key, required this.title, required this.subtitle, required this.child, this.onBack});

  final String title;
  final String subtitle;
  final Widget child;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [scheme.primaryContainer, scheme.surface],
            stops: const [0, 0.45],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: onBack == null
                          ? const SizedBox(height: 48)
                          : IconButton(
                              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                              icon: const Icon(Icons.arrow_back),
                              onPressed: onBack,
                            ),
                    ),
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          shape: BoxShape.circle,
                          boxShadow: [BoxShadow(color: scheme.shadow.withValues(alpha: 0.12), blurRadius: 16, offset: const Offset(0, 6))],
                        ),
                        child: Image.asset('assets/logo/logo.png', width: 72, height: 72, semanticLabel: context.l10n.appName),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(context.l10n.appName,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700, letterSpacing: 0.5)),
                    const SizedBox(height: 20),
                    Card(
                      elevation: 0,
                      color: scheme.surfaceContainerLow,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(title, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
                            const SizedBox(height: 4),
                            Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                            const SizedBox(height: 20),
                            child,
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Error line shown above the main button.
class AuthError extends StatelessWidget {
  const AuthError(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.error_outline, color: scheme.onErrorContainer, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(color: scheme.onErrorContainer))),
      ]),
    );
  }
}

/// Main button with a spinner while [busy].
class BusyButton extends StatelessWidget {
  const BusyButton({super.key, required this.label, required this.busy, required this.onPressed});
  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: busy ? null : onPressed,
        child: busy ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text(label),
      );
}

/// Password field with a show/hide eye.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.validator,
    this.helper,
    this.newPassword = false,
    this.onSubmitted,
    this.textInputAction = TextInputAction.done,
    this.showStrength = false,
  });

  /// Show a weak / fair / strong meter while typing (for new passwords).
  final bool showStrength;
  final TextEditingController controller;
  final String label;
  final String? helper;
  final FormFieldValidator<String>? validator;
  final bool newPassword;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction textInputAction;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    if (widget.showStrength) widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final field = _field(context);
    if (!widget.showStrength) return field;
    // Always the same Column, with the meter hidden while empty: changing the widget tree around
    // the text field on the first letter made Flutter rebuild it and the focus jumped away.
    final empty = widget.controller.text.isEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      field,
      AnimatedSize(
        duration: const Duration(milliseconds: 150),
        child: empty
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.only(top: 6),
                child: PasswordStrengthMeter(password: widget.controller.text),
              ),
      ),
    ]);
  }

  Widget _field(BuildContext context) {
    final t = context.l10n;
    return TextFormField(
      controller: widget.controller,
      obscureText: _obscure,
      autofillHints: [widget.newPassword ? AutofillHints.newPassword : AutofillHints.password],
      textInputAction: widget.textInputAction,
      onFieldSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        labelText: widget.label,
        helperText: widget.helper,
        helperMaxLines: 2,
        prefixIcon: const Icon(Icons.lock_outline),
        suffixIcon: IconButton(
          tooltip: _obscure ? t.authShowPassword : t.authHidePassword,
          icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
      ),
      validator: widget.validator,
    );
  }
}

/// 0 = weak, 1 = fair, 2 = strong. Length counts most; mixing kinds of characters helps.
int passwordStrength(String p) {
  var points = 0;
  if (p.length >= 8) points++;
  if (p.length >= 12) points++;
  if (RegExp(r'[A-Za-z]').hasMatch(p) && RegExp(r'\d').hasMatch(p)) points++;
  if (RegExp(r'[a-z]').hasMatch(p) && RegExp(r'[A-Z]').hasMatch(p)) points++;
  if (RegExp(r'[^A-Za-z0-9]').hasMatch(p)) points++;
  return points <= 2 ? 0 : (points == 3 ? 1 : 2);
}

/// Three bars and a word: weak (red), fair (orange), strong (green).
class PasswordStrengthMeter extends StatelessWidget {
  const PasswordStrengthMeter({super.key, required this.password});
  final String password;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final level = passwordStrength(password);
    final colour = [StatusColours.danger, StatusColours.warning, StatusColours.good][level];
    final word = [t.pwWeak, t.pwFair, t.pwStrong][level];
    final off = Theme.of(context).colorScheme.outlineVariant;
    return Row(children: [
      for (var i = 0; i < 3; i++) ...[
        Expanded(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: 4,
            decoration: BoxDecoration(color: i <= level ? colour : off, borderRadius: BorderRadius.circular(2)),
          ),
        ),
        const SizedBox(width: 4),
      ],
      const SizedBox(width: 4),
      Text(t.pwStrength(word), style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colour)),
    ]);
  }
}

/// One field for the 6-digit email code, with wide letter spacing so it reads like boxes.
class CodeField extends StatelessWidget {
  const CodeField({super.key, required this.controller, this.onCompleted});
  final TextEditingController controller;
  final VoidCallback? onCompleted;

  static const length = 6;

  static bool isValid(String? v) => v != null && RegExp(r'^\d{6}$').hasMatch(v.trim());

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return TextFormField(
      controller: controller,
      autofocus: true,
      keyboardType: TextInputType.number,
      autofillHints: const [AutofillHints.oneTimeCode],
      textAlign: TextAlign.center,
      maxLength: length,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      style: Theme.of(context).textTheme.headlineSmall?.copyWith(letterSpacing: 12, fontWeight: FontWeight.w600),
      decoration: InputDecoration(labelText: t.authCodeLabel, counterText: '', hintText: '------'),
      onChanged: (v) {
        if (v.length == length) onCompleted?.call();
      },
      validator: (v) => isValid(v) ? null : t.authCodeInvalid,
    );
  }
}

/// "Resend code" that is disabled for [seconds] after each send.
class ResendCodeButton extends StatefulWidget {
  const ResendCodeButton({super.key, required this.onResend, this.seconds = 60});
  final Future<bool> Function() onResend;
  final int seconds;

  @override
  State<ResendCodeButton> createState() => _ResendCodeButtonState();
}

class _ResendCodeButtonState extends State<ResendCodeButton> {
  Timer? _timer;
  late int _left = widget.seconds;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _timer?.cancel();
    setState(() => _left = widget.seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() => _left--);
      if (_left <= 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _resend() async {
    setState(() => _sending = true);
    final sent = await widget.onResend();
    if (!mounted) return;
    setState(() => _sending = false);
    if (sent) _start();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final waiting = _left > 0;
    return TextButton.icon(
      onPressed: waiting || _sending ? null : _resend,
      icon: const Icon(Icons.refresh),
      label: Text(waiting ? t.authResendIn(_left) : t.authResend),
    );
  }
}

/// "Continue with Google" button with the four-colour G.
class GoogleButton extends StatelessWidget {
  const GoogleButton({super.key, required this.onPressed, required this.busy});
  final VoidCallback onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: busy ? null : onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.surface,
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        icon: busy
            ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const SizedBox.square(dimension: 20, child: CustomPaint(painter: GoogleLogoPainter())),
        label: Text(context.l10n.authGoogle),
      );
}

class GoogleLogoPainter extends CustomPainter {
  const GoogleLogoPainter();

  static const _blue = Color(0xFF4285F4);
  static const _green = Color(0xFF34A853);
  static const _yellow = Color(0xFFFBBC05);
  static const _red = Color(0xFFEA4335);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final stroke = s * 0.2;
    final c = Offset(size.width / 2, size.height / 2);
    final r = (s - stroke) / 2;
    final rect = Rect.fromCircle(center: c, radius: r);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    double rad(double deg) => deg * math.pi / 180;
    // Angles start at 3 o'clock and go clockwise.
    canvas.drawArc(rect, rad(-140), rad(100), false, paint..color = _red);
    canvas.drawArc(rect, rad(135), rad(85), false, paint..color = _yellow);
    canvas.drawArc(rect, rad(45), rad(90), false, paint..color = _green);
    canvas.drawArc(rect, rad(0), rad(45), false, paint..color = _blue);
    // The bar of the G.
    canvas.drawRect(Rect.fromLTRB(c.dx, c.dy - stroke / 2, c.dx + r + stroke / 2, c.dy + stroke / 2), Paint()..color = _blue);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// "——— or ———"
class OrDivider extends StatelessWidget {
  const OrDivider({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(children: [
          const Expanded(child: Divider()),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(context.l10n.authOr, style: Theme.of(context).textTheme.bodySmall),
          ),
          const Expanded(child: Divider()),
        ]),
      );
}
