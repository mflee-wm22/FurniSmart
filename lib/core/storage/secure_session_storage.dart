import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Stores the Supabase session (access + refresh token) in the platform
/// keystore (Android Keystore / iOS Keychain) instead of SharedPreferences,
/// as required by RSW3 Section 4.4.1 "Secure Client Storage".
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage();

  static const _key = 'furnismart.supabase.session';
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() => _storage.containsKey(key: _key);

  @override
  Future<String?> accessToken() => _storage.read(key: _key);

  @override
  Future<void> persistSession(String persistSessionString) =>
      _storage.write(key: _key, value: persistSessionString);

  @override
  Future<void> removePersistedSession() => _storage.delete(key: _key);
}
