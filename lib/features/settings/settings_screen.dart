import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import 'package:go_router/go_router.dart';

import '../../app/app_info.dart';
import '../../app/routes.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/settings/app_settings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/image_pick.dart';
import '../../core/utils/validators.dart';
import '../../data/repositories/auth_repository.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/feedback.dart';
import '../auth/auth_widgets.dart';
import 'profile_controller.dart';

/// "Me" tab: profile, language, theme, account actions.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final settings = ref.watch(appSettingsProvider);

    return Scaffold(
      appBar: AppBar(title: Text(t.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          const _ProfileCard(),
          const SizedBox(height: 8),
          _SectionHeader(t.settingsLanguage),
          ListTile(
            leading: const Icon(Icons.translate),
            title: Text(t.settingsLanguage),
            subtitle: Text(settings.locale == null ? t.settingsLanguageSystem : localeLabel(settings.locale!)),
            onTap: () => _pickLanguage(context, ref, settings.locale),
          ),
          _SectionHeader(t.settingsTheme),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<ThemeMode>(
              segments: [
                ButtonSegment(value: ThemeMode.system, label: Text(t.themeSystem), icon: const Icon(Icons.brightness_auto)),
                ButtonSegment(value: ThemeMode.light, label: Text(t.themeLight), icon: const Icon(Icons.light_mode)),
                ButtonSegment(value: ThemeMode.dark, label: Text(t.themeDark), icon: const Icon(Icons.dark_mode)),
              ],
              selected: {settings.themeMode},
              onSelectionChanged: (s) => ref.read(appSettingsProvider.notifier).setThemeMode(s.first),
            ),
          ),
          const SizedBox(height: 8),
          _SectionHeader(t.settingsSignInMethods),
          const _SignInMethods(),
          _SectionHeader(t.settingsAccount),
          ListTile(
            leading: const Icon(Icons.logout),
            title: Text(t.settingsLogout),
            onTap: () async {
              final ok = await confirmDialog(context,
                  title: t.settingsLogout, message: t.settingsLogoutConfirm, confirmLabel: t.settingsLogout);
              if (ok) await ref.read(authRepositoryProvider).logout();
            },
          ),
          ListTile(
            leading: Icon(Icons.delete_forever, color: Theme.of(context).colorScheme.error),
            title: Text(t.settingsDeleteAccount, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () => _deleteAccount(context, ref),
          ),
          _SectionHeader(t.settingsAbout),
          ListTile(
            leading: const Icon(Icons.school_outlined),
            title: Text(t.settingsTutorial),
            onTap: () => context.push(Routes.welcome),
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(t.appName),
            subtitle: Text(t.settingsVersion(appVersion)),
          ),
        ],
      ),
    );
  }

  Future<void> _pickLanguage(BuildContext context, WidgetRef ref, Locale? current) async {
    final t = context.l10n;
    // A sentinel distinguishes "System default" (null) from "dialog dismissed".
    const system = Locale('und');
    final chosen = await showDialog<Locale>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(t.settingsLanguage),
        children: [
          RadioGroup<Locale>(
            groupValue: current ?? system,
            onChanged: (v) => Navigator.pop(ctx, v),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<Locale>(value: system, title: Text(t.settingsLanguageSystem)),
                for (final l in supportedAppLocales) RadioListTile<Locale>(value: l, title: Text(localeLabel(l))),
              ],
            ),
          ),
        ],
      ),
    );
    if (chosen == null) return;
    await ref.read(appSettingsProvider.notifier).setLocale(chosen == system ? null : chosen);
  }

  Future<void> _deleteAccount(BuildContext context, WidgetRef ref) async {
    final t = context.l10n;
    final ok = await showDialog<bool>(context: context, builder: (_) => const _DeleteAccountDialog());
    if (ok != true || !context.mounted) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    final overlay = navigator.overlay!;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Expanded(child: Text(t.settingsDeleting)),
          ]),
        ),
      ),
    );
    try {
      // Straight to Supabase: no wait for the analysis server to wake up.
      await ref.read(authRepositoryProvider).deleteAccount();
      navigator.pop();
      showToast(overlay, t.settingsDeleted);
      // The session is cleared; the router goes to Login.
    } catch (_) {
      navigator.pop();
      showToast(overlay, t.errGeneric, kind: ToastKind.error);
    }
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );
}

class _ProfileCard extends ConsumerStatefulWidget {
  const _ProfileCard();

  @override
  ConsumerState<_ProfileCard> createState() => _ProfileCardState();
}

class _ProfileCardState extends ConsumerState<_ProfileCard> {
  bool _uploading = false;

  Future<void> _changeAvatar() async {
    final t = context.l10n;
    try {
      final img = await ImagePick.pick(ImageSource.gallery);
      if (img == null) return;
      setState(() => _uploading = true);
      await ref.read(profileProvider.notifier).setAvatar(img.bytes, img.filename);
    } on ImagePickFailure catch (e) {
      if (mounted) showSnack(context, e.text(t), error: true);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _editName(String? current) async {
    final t = context.l10n;
    final name = await showDialog<String>(context: context, builder: (_) => _NameDialog(initial: current ?? ''));
    if (name == null) return;
    try {
      await ref.read(profileProvider.notifier).setName(name);
      if (mounted) showSnack(context, t.profileNameSaved);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final profile = ref.watch(profileProvider);
    final email = ref.watch(currentSessionProvider)?.user.email ?? '';
    final p = profile.value;
    final name = p?.displayName;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Semantics(
                button: true,
                label: t.profileChangePhoto,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _uploading ? null : _changeAvatar,
                  child: Stack(
                    children: [
                      CircleAvatar(
                        radius: 36,
                        backgroundImage: p?.avatarUrl == null ? null : NetworkImage(p!.avatarUrl!),
                        child: p?.avatarUrl == null
                            ? Text(_initial(name, email), style: theme.textTheme.headlineSmall)
                            : null,
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: CircleAvatar(
                          radius: 12,
                          backgroundColor: theme.colorScheme.primary,
                          child: _uploading
                              ? const SizedBox.square(
                                  dimension: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.camera_alt, size: 14, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (name == null || name.isEmpty) ? (_googleName(ref) ?? email.split('@').first) : name,
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(email, style: theme.textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (profile.hasError)
                      Text(t.apiError(profile.error!), style: TextStyle(color: theme.colorScheme.error, fontSize: 12)),
                  ],
                ),
              ),
              IconButton(
                tooltip: t.profileName,
                icon: const Icon(Icons.edit_outlined),
                // Always available: a slow or failed profile load must not lock editing.
                onPressed: () => _editName(name),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Name from the Google account, for users who have not set their own.
  static String? _googleName(WidgetRef ref) {
    final meta = ref.read(currentSessionProvider)?.user.userMetadata ?? const {};
    final v = meta['full_name'] ?? meta['name'];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  static String _initial(String? name, String email) {
    final source = (name != null && name.isNotEmpty) ? name : email;
    return source.isEmpty ? '?' : source.characters.first.toUpperCase();
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initial});
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return AlertDialog(
      title: Text(t.profileName),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 50,
        decoration: InputDecoration(hintText: t.profileNameHint),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t.actionCancel)),
        FilledButton(onPressed: () => Navigator.pop(context, _controller.text), child: Text(t.actionSave)),
      ],
    );
  }
}

class _ChangePasswordDialog extends ConsumerStatefulWidget {
  const _ChangePasswordDialog({this.firstPassword = false});

  /// Google-only account: "Set a password" instead of "Change password".
  final bool firstPassword;

  @override
  ConsumerState<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends ConsumerState<_ChangePasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;
  bool _tried = false;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final t = context.l10n;
    setState(() => _tried = true);
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).changePassword(_password.text);
      if (!mounted) return;
      ref.invalidate(signInMethodsProvider);
      Navigator.pop(context);
      showSnack(context, t.settingsPasswordChanged);
    } on AuthFailure catch (e) {
      if (mounted) setState(() => _error = e.text(t));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return AlertDialog(
      title: Text(widget.firstPassword ? t.settingsSetPassword : t.settingsChangePassword),
      content: Form(
        key: _formKey,
        autovalidateMode: _tried ? AutovalidateMode.onUserInteraction : AutovalidateMode.disabled,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PasswordField(
              controller: _password,
              label: t.settingsNewPassword,
              newPassword: true,
              showStrength: true,
              helper: t.authPasswordRule,
              textInputAction: TextInputAction.next,
              validator: (v) => Validators.password(t, v),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _confirm,
              obscureText: true,
              decoration: InputDecoration(labelText: t.authConfirmPassword),
              validator: (v) => v != _password.text ? t.valPasswordMismatch : null,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(t.actionCancel)),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(t.actionSave),
        ),
      ],
    );
  }
}

/// Requires typing DELETE, so the account is never removed by a stray tap.
class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final error = Theme.of(context).colorScheme.error;
    return AlertDialog(
      icon: Icon(Icons.warning_amber_rounded, color: error),
      title: Text(t.settingsDeleteAccount),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(t.settingsDeleteWarning),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(hintText: t.settingsDeleteTypeHint),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t.actionCancel)),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: error),
          onPressed: _controller.text.trim() == 'DELETE' ? () => Navigator.pop(context, true) : null,
          child: Text(t.actionDelete),
        ),
      ],
    );
  }
}

/// How the signed-in account can log in, e.g. a Google user can add a password here.
final signInMethodsProvider = FutureProvider<SignInMethods?>((ref) {
  final email = ref.watch(currentSessionProvider.select((s) => s?.user.email));
  if (email == null) return null;
  return ref.read(authRepositoryProvider).signInMethods(email);
});

class _SignInMethods extends ConsumerWidget {
  const _SignInMethods();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final methods = ref.watch(signInMethodsProvider).value;
    // Unknown (offline): assume a password exists, as before.
    final hasPassword = methods?.hasPassword ?? true;
    final hasGoogle = methods?.hasGoogle ?? false;

    Widget status(bool on, String yes, String no) => Text(
          on ? yes : no,
          style: TextStyle(color: on ? StatusColours.good : scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
        );

    return Column(children: [
      ListTile(
        leading: const Icon(Icons.email_outlined),
        title: Text(t.methodPassword),
        subtitle: Text(hasPassword ? t.settingsChangePassword : t.settingsSetPasswordHint),
        trailing: status(hasPassword, t.methodSet, t.methodNotSet),
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) => _ChangePasswordDialog(firstPassword: !hasPassword),
        ),
      ),
      ListTile(
        leading: const SizedBox.square(dimension: 24, child: Padding(
          padding: EdgeInsets.all(2),
          child: CustomPaint(painter: GoogleLogoPainter()),
        )),
        title: Text(t.methodGoogle),
        subtitle: hasGoogle ? null : Text(t.methodNotLinked),
        trailing: status(hasGoogle, t.methodLinked, ''),
      ),
    ]);
  }
}
