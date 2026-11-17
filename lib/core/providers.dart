import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/repositories/auth_repository.dart';
import '../data/repositories/furnismart_repository.dart';
import 'network/api_client.dart';

/// Pass to `ProviderScope(retry: ...)`: never retry a failed provider by itself.
Duration? noAutomaticRetry(int retryCount, Object error) => null;

/// Dependency wiring for the whole app. Tests override these providers.
final supabaseAuthProvider = Provider<GoTrueClient>((ref) => Supabase.instance.client.auth);

final authRepositoryProvider = Provider<AuthRepository>((ref) => AuthRepository(ref.watch(supabaseAuthProvider), Supabase.instance.client));

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient(ref.watch(supabaseAuthProvider)));

final furniSmartRepositoryProvider =
    Provider<FurniSmartRepository>((ref) => FurniSmartRepository(ref.watch(apiClientProvider)));

/// Emits on every login, logout and token refresh.
final authStateProvider = StreamProvider<AuthState>((ref) => ref.watch(authRepositoryProvider).authStateChanges);

final currentSessionProvider = Provider<Session?>((ref) {
  ref.watch(authStateProvider);
  return ref.watch(authRepositoryProvider).currentSession;
});
