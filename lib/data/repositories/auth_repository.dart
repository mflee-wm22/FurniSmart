import 'package:supabase_flutter/supabase_flutter.dart';

/// Thrown with a message that can be shown to the user (RSW3 UD4 A1/A2).
class AuthFailure implements Exception {
  const AuthFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Register / login / logout through Supabase Auth (FR10, FR11).
class AuthRepository {
  AuthRepository(this._auth);

  final GoTrueClient _auth;

  Session? get currentSession => _auth.currentSession;
  Stream<AuthState> get authStateChanges => _auth.onAuthStateChange;

  /// Returns true when the user is signed in immediately, false when Supabase
  /// requires email confirmation first.
  Future<bool> register(String email, String password) async {
    try {
      final res = await _auth.signUp(email: email.trim(), password: password);
      // With email confirmation on, Supabase returns a user with no identities
      // for an address that is already registered (to prevent enumeration).
      final identities = res.user?.identities;
      if (res.user != null && identities != null && identities.isEmpty) {
        throw const AuthFailure('An account with this email already exists.');
      }
      return res.session != null;
    } on AuthException catch (e) {
      throw AuthFailure(_message(e));
    }
  }

  Future<void> login(String email, String password) async {
    try {
      await _auth.signInWithPassword(email: email.trim(), password: password);
    } on AuthException catch (e) {
      throw AuthFailure(_message(e));
    }
  }

  Future<void> logout() async {
    try {
      await _auth.signOut();
    } on AuthException {
      // Even if the server call fails, the local session is cleared.
    }
  }

  String _message(AuthException e) {
    final code = e.code ?? '';
    final text = e.message.toLowerCase();
    if (code == 'user_already_exists' || code == 'email_exists' || text.contains('already registered')) {
      return 'An account with this email already exists.';
    }
    if (code == 'invalid_credentials' || text.contains('invalid login credentials')) {
      return 'Invalid email or password';
    }
    if (code == 'email_not_confirmed') {
      return 'Please confirm your email first. Check your inbox for the link.';
    }
    if (code == 'weak_password') {
      return 'Password is too weak. Use at least 8 characters with letters and numbers.';
    }
    if (code == 'over_email_send_rate_limit' || code == 'over_request_rate_limit') {
      return 'Too many attempts. Please wait a minute and try again.';
    }
    if (e is AuthRetryableFetchException) {
      return 'Cannot reach the server. Please check your connection and retry.';
    }
    return e.message;
  }
}
