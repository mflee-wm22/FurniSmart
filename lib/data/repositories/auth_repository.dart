import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../l10n/l10n.dart';

/// Where Supabase sends the browser back after Google sign-in. Also listed in
/// AndroidManifest.xml and in the Supabase project's redirect URL allow list.
const oauthRedirect = 'furnismart://login-callback';

/// Storage bucket for room and product photos (same as the backend's setting).
const imageBucket = 'furnismart-images';

/// Result of [AuthRepository.signInMethods].
class SignInMethods {
  const SignInMethods(this.values);
  final Set<String> values;

  bool get registered => values.isNotEmpty;
  bool get hasPassword => values.contains('password');
  bool get hasGoogle => values.contains('google');
  bool get unconfirmed => values.contains('unconfirmed');

  /// Signed up with Google only, never set a FurniSmart password.
  bool get googleOnly => hasGoogle && !hasPassword;
}

enum AuthFailureCode {
  emailExists,
  invalidCredentials,
  emailNotConfirmed,
  weakPassword,
  rateLimited,
  network,
  badCode,
  googleFailed,
  notRegistered,
  googleOnly,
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
        AuthFailureCode.notRegistered => t.authErrNotRegistered,
        AuthFailureCode.googleOnly => t.authErrGoogleOnly,
        AuthFailureCode.other => serverMessage.isEmpty ? t.errGeneric : serverMessage,
      };

  @override
  String toString() => 'AuthFailure($code)';
}

/// Register / login / logout through Supabase Auth (FR10, FR11).
class AuthRepository {
  AuthRepository(this._auth, [this._client]);

  final GoTrueClient _auth;

  /// Database + storage access for [signInMethods] and [deleteAccount].
  final SupabaseClient? _client;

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
      final failure = _failure(e);
      if (failure.code != AuthFailureCode.invalidCredentials) throw failure;
      // Say *why*: no account, a Google-only account, or just a wrong password.
      final methods = await signInMethods(email);
      if (methods != null && !methods.registered) throw const AuthFailure(AuthFailureCode.notRegistered);
      if (methods != null && methods.googleOnly) throw const AuthFailure(AuthFailureCode.googleOnly);
      throw failure;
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
    // Supabase answers "sent" even when no account exists (so nobody can probe
    // emails), which left users waiting for a code that never comes.
    final methods = await signInMethods(email);
    if (methods != null && !methods.registered) throw const AuthFailure(AuthFailureCode.notRegistered);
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

  /// How [email] can sign in: a subset of {password, google, unconfirmed}.
  /// Empty = no account uses this email. Null = could not check (offline):
  /// callers then fall back to the generic message.
  Future<SignInMethods?> signInMethods(String email) async {
    final client = _client;
    if (client == null) return null;
    try {
      final res = await client.rpc<List<dynamic>>('email_sign_in_methods', params: {'p_email': email.trim()});
      return SignInMethods(res.cast<String>().toSet());
    } catch (_) {
      return null;
    }
  }

  /// Deletes the account straight through Supabase (photos first, then the
  /// account; database rows cascade). Does not wait for the analysis server,
  /// which may be asleep, so it takes about a second.
  ///
  /// Does not sign out: the caller closes its progress dialog first and then
  /// calls [logout]. Signing out here made the router swap to Login while the
  /// dialog was open, so the caller's pop() then removed the Login page and
  /// left a black screen.
  Future<void> deleteAccount() async {
    final client = _client!;
    final uid = _auth.currentUser?.id;
    if (uid == null) return;
    final rooms = await client.from('room_analyses').select('image_path');
    final checks = await client.from('compatibility_checks').select('product_image_path');
    final photos = await client.from('room_photos').select('image_path');
    final paths = <String>[
      for (final r in rooms) r['image_path'] as String,
      for (final c in checks) c['product_image_path'] as String,
      for (final p in photos) p['image_path'] as String,
    ];
    for (var i = 0; i < paths.length; i += 100) {
      await client.storage.from(imageBucket).remove(paths.sublist(i, (i + 100).clamp(0, paths.length)));
    }
    try {
      await client.storage.from('avatars').remove(['$uid/avatar.jpg']);
    } catch (_) {
      // No avatar.
    }
    await client.rpc<void>('delete_my_account');
  }

  /// Name for "Welcome, ...": the profile name, else the Google name, else the email.
  Future<String> greetingName() async {
    final user = _auth.currentUser;
    if (user == null) return '';
    try {
      final rows = await _client?.from('profiles').select('display_name').limit(1);
      final name = (rows == null || rows.isEmpty) ? null : rows.first['display_name'] as String?;
      if (name != null && name.trim().isNotEmpty) return name.trim();
    } catch (_) {
      // Offline: fall back below.
    }
    final meta = user.userMetadata ?? const {};
    for (final key in const ['full_name', 'name']) {
      final v = meta[key];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    return user.email ?? '';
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
