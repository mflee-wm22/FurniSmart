import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Typed access to the values in the project-root `.env` file.
///
/// `.env` is bundled into the app as an asset, so it must only contain values
/// that are safe to ship to every user's phone: the Supabase URL, the
/// Supabase *publishable* key and the backend URL. Never put a service-role
/// key or any other secret here.
class Env {
  Env._();

  static Future<void> load() async {
    await dotenv.load(fileName: '.env');
    // Fail on start-up with a clear message instead of a confusing error later.
    for (final key in const ['SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY', 'API_BASE_URL']) {
      final value = dotenv.maybeGet(key)?.trim() ?? '';
      if (value.isEmpty || value.contains('YOUR-')) {
        throw StateError('Missing $key in .env (copy .env.example to .env and fill it in).');
      }
    }
  }

  static String get supabaseUrl => _get('SUPABASE_URL');
  static String get supabasePublishableKey => _get('SUPABASE_PUBLISHABLE_KEY');

  /// FastAPI backend base URL without a trailing slash,
  /// e.g. https://furnismart-api.onrender.com
  static String get apiBaseUrl => _get('API_BASE_URL').replaceAll(RegExp(r'/+$'), '');

  static String _get(String key) => dotenv.get(key).trim();
}
