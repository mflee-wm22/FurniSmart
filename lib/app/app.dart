import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/network/server_status.dart';
import '../core/providers.dart';
import '../core/settings/app_settings.dart';
import '../core/theme/app_theme.dart';
import '../l10n/l10n.dart';
import '../shared/widgets/feedback.dart';
import 'router.dart';

class FurniSmartApp extends ConsumerStatefulWidget {
  const FurniSmartApp({super.key});

  @override
  ConsumerState<FurniSmartApp> createState() => _FurniSmartAppState();
}

/// Lets code outside a Scaffold (the welcome message) show a snack bar.
final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

class _FurniSmartAppState extends ConsumerState<FurniSmartApp> {
  StreamSubscription<AuthState>? _authSub;

  @override
  void initState() {
    super.initState();
    // Wake the free-tier Render server while the user is still logging in or
    // picking a photo, so the first analysis is not slowed by a cold start.
    ref.read(serverStatusProvider);
    _authSub = ref.read(authRepositoryProvider).authStateChanges.listen(_onAuth);
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  /// "Welcome back, Lee!" after every login; "Account created. Welcome, Lee!"
  /// the first time a new account signs in (email code or Google).
  Future<void> _onAuth(AuthState event) async {
    if (event.event != AuthChangeEvent.signedIn) return;
    final auth = ref.read(authRepositoryProvider);
    final user = event.session?.user;
    if (user == null || auth.recovering.value) return; // reset password shows its own message
    final prefs = ref.read(sharedPreferencesProvider);
    final greeted = prefs.getStringList(_greetedKey) ?? const [];
    final created = DateTime.tryParse(user.createdAt);
    final isNew = !greeted.contains(user.id) &&
        created != null &&
        DateTime.now().toUtc().difference(created.toUtc()) < const Duration(minutes: 15);
    if (!greeted.contains(user.id)) await prefs.setStringList(_greetedKey, [...greeted, user.id]);
    final name = await auth.greetingName();
    // Let the router move from Login to the app first, so the message lands on the new screen.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final navigator = rootNavigatorKey.currentState;
    final context = rootNavigatorKey.currentContext;
    if (navigator == null || context == null || !context.mounted || name.isEmpty) return;
    final t = context.l10n;
    showToast(navigator.overlay!, isNew ? t.welcomeNew(name) : t.welcomeBack(name));
  }

  static const _greetedKey = 'auth.greeted';

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    return MaterialApp.router(
      scaffoldMessengerKey: scaffoldMessengerKey,
      onGenerateTitle: (context) => context.l10n.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: settings.themeMode,
      locale: settings.locale, // null = follow the phone
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: ref.watch(routerProvider),
    );
  }
}
