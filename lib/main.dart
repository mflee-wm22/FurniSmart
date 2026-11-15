import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'core/config/env.dart';
import 'core/providers.dart';
import 'core/settings/app_settings.dart';
import 'core/storage/secure_session_storage.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Env.load();
  final prefs = await SharedPreferences.getInstance(); // language + theme
  await Supabase.initialize(
    url: Env.supabaseUrl,
    publishableKey: Env.supabasePublishableKey,
    authOptions: FlutterAuthClientOptions(localStorage: SecureSessionStorage()),
  );
  runApp(ProviderScope(
    // Riverpod 3 retries failed providers silently, which keeps screens on a
    // spinner for a long time. Our screens show the error with a Retry button instead.
    retry: noAutomaticRetry,
    overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    child: const FurniSmartApp(),
  ));
}
