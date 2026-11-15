import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/settings/app_settings.dart';
import '../core/theme/app_theme.dart';
import '../l10n/l10n.dart';
import 'router.dart';

class FurniSmartApp extends ConsumerStatefulWidget {
  const FurniSmartApp({super.key});

  @override
  ConsumerState<FurniSmartApp> createState() => _FurniSmartAppState();
}

class _FurniSmartAppState extends ConsumerState<FurniSmartApp> {
  @override
  void initState() {
    super.initState();
    // Wake the free-tier Render server while the user is still logging in or
    // picking a photo, so the first analysis is not slowed by a cold start.
    ref.read(furniSmartRepositoryProvider).wakeUpServer();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    return MaterialApp.router(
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
