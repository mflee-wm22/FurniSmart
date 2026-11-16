import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../l10n/l10n.dart';

/// Where Supabase sends the browser back after Google sign-in. Also listed in
/// AndroidManifest.xml and in the Supabase project's redirect URL allow list.
const oauthRedirect = 'furnismart://login-callback';

enum AuthFailureCode {
  emailExists,
  invalidCredentials,
  emailNotConfirmed,
  weakPassword,
  rateLimited,
  network,
  badCode,
  googleFailed,
  other,
}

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
        AuthFailureCode.badCode => t.authErrBadCode,
        AuthFailureCode.googleFailed => t.authGoogleFailed,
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

  /// Google sign-in in the browser (Supabase OAuth). Supabase sends the user back
  /// to [oauthRedirect], which the Android manifest opens in the app; the session
  /// then arrives through [authStateChanges] and the router moves on.
  Future<void> signInWithGoogle() async {
    try {
      final opened = await _auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: oauthRedirect,
        authScreenLaunchMode: LaunchMode.externalApplication,
      );
      if (!opened) throw const AuthFailure(AuthFailureCode.googleFailed);
    } on AuthException catch (e) {
      throw _failure(e);
    }
  }

  /// Set while the user is in the "forgot password" flow. Verifying the code signs
  /// the user in, and the router must not leave the screen before the new password is set.
  final recovering = ValueNotifier<bool>(false);

  /// Step 1 of "forgot password": Supabase emails a 6-digit code.
  Future<void> sendResetCode(String email) async {
    try {
      await _auth.resetPasswordForEmail(email.trim());
    } on AuthException catch (e) {
      throw _failure(e);
    }
  }

  /// Step 2: the code signs the user in for a short recovery session.
  Future<void> verifyResetCode(String email, String code) async {
    try {
      await _auth.verifyOTP(email: email.trim(), token: code.trim(), type: OtpType.recovery);
    } on AuthException catch (e) {
      throw _failure(e);
    }
  }

  /// Step 3 is [changePassword]. Afterwards the user stays logged in.

  /// When email confirmation is on, sign-up sends a 6-digit code instead of a link.
  Future<void> verifySignupCode(String email, String code) async {
    try {
      await _auth.verifyOTP(email: email.trim(), token: code.trim(), type: OtpType.email);
    } on AuthException catch (e) {
      throw _failure(e);
    }
  }

  Future<void> resendSignupCode(String email) async {
    try {
      await _auth.resend(type: OtpType.signup, email: email.trim());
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
    if (code == 'otp_expired' || code == 'invalid_otp' || text.contains('token has expired or is invalid')) {
      return const AuthFailure(AuthFailureCode.badCode);
    }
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
