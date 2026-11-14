import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/theme/app_theme.dart';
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
    return MaterialApp.router(
      title: 'FurniSmart',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
