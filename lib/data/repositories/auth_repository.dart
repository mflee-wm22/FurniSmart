import 'package:supabase_flutter/supabase_flutter.dart';

import '../../l10n/l10n.dart';

enum AuthFailureCode { emailExists, invalidCredentials, emailNotConfirmed, weakPassword, rateLimited, network, other }

/// Login/register failure (RSW3 UD4 A1/A2). Screens show [text] in the user's language.
class AuthFailure implements Exception {
  const AuthFailure(this.code, [this.serverMessage = '']);
  final AuthFailureCode code;

  /// Supabase's own English message, used only for codes we do not map.
  final String serverMessage;

  String text(AppLocalizations t) => switch (code) {
        AuthFailureCode.emailExists => t.authErrEmailExists,
        AuthFailureCode.invalidCredentials => t.authErrInvalidCredentials,
        AuthFailureCode.emailNotConfirmed => t.authErrEmailNotConfirmed,
        AuthFailureCode.weakPassword => t.authErrWeakPassword,
        AuthFailureCode.rateLimited => t.authErrRateLimited,
        AuthFailureCode.network => t.authErrNetwork,
        AuthFailureCode.other => serverMessage.isEmpty ? t.errGeneric : serverMessage,
      };

  @override
  String toString() => 'AuthFailure($code)';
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
        throw const AuthFailure(AuthFailureCode.emailExists);
      }
      return res.session != null;
    } on AuthException catch (e) {
      throw _failure(e);
    }
  }

  Future<void> login(String email, String password) async {
    try {
      await _auth.signInWithPassword(email: email.trim(), password: password);
    } on AuthException catch (e) {
      throw _failure(e);
    }
  }

  Future<void> logout() async {
    try {
      await _auth.signOut();
    } on AuthException {
      // Even if the server call fails, the local session is cleared.
    }
  }

  AuthFailure _failure(AuthException e) {
    final code = e.code ?? '';
    final text = e.message.toLowerCase();
    if (code == 'user_already_exists' || code == 'email_exists' || text.contains('already registered')) {
      return const AuthFailure(AuthFailureCode.emailExists);
    }
    if (code == 'invalid_credentials' || text.contains('invalid login credentials')) {
      return const AuthFailure(AuthFailureCode.invalidCredentials);
    }
    if (code == 'email_not_confirmed') return const AuthFailure(AuthFailureCode.emailNotConfirmed);
    if (code == 'weak_password') return const AuthFailure(AuthFailureCode.weakPassword);
    if (code == 'over_email_send_rate_limit' || code == 'over_request_rate_limit') {
      return const AuthFailure(AuthFailureCode.rateLimited);
    }
    if (e is AuthRetryableFetchException) return const AuthFailure(AuthFailureCode.network);
    return AuthFailure(AuthFailureCode.other, e.message);
  }

  /// Settings > Change password.
  Future<void> changePassword(String newPassword) async {
    try {
      await _auth.updateUser(UserAttributes(password: newPassword));
    } on AuthException catch (e) {
      throw _failure(e);
    }
  }
}
