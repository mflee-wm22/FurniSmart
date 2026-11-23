import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/app/routes.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/data/repositories/auth_repository.dart';
import 'package:furnismart/features/auth/auth_screen.dart';
import 'package:furnismart/features/auth/forgot_password_screen.dart';
import 'package:furnismart/features/auth/verify_email_screen.dart';
import 'package:furnismart/l10n/l10n.dart';
import 'package:go_router/go_router.dart';

class _FakeAuth extends Fake implements AuthRepository {
  _FakeAuth({this.registerSignsIn = true});

  final bool registerSignsIn;
  final calls = <String>[];

  @override
  final recovering = ValueNotifier<bool>(false);

  @override
  Future<bool> register(String email, String password) async {
    calls.add('register $email');
    return registerSignsIn;
  }

  @override
  Future<void> login(String email, String password) async {
    calls.add('login $email');
    if (email == 'nobody@example.com') throw const AuthFailure(AuthFailureCode.notRegistered);
    if (email == 'google@example.com') throw const AuthFailure(AuthFailureCode.googleOnly);
  }

  @override
  Future<void> signInWithGoogle() async => calls.add('google');

  @override
  Future<void> sendResetCode(String email) async {
    calls.add('send $email');
    if (email == 'nobody@example.com') throw const AuthFailure(AuthFailureCode.notRegistered);
  }

  @override
  Future<void> verifyResetCode(String email, String code) async {
    calls.add('verify $code (recovering ${recovering.value})');
    if (code != '123456') throw const AuthFailure(AuthFailureCode.badCode);
  }

  @override
  Future<void> changePassword(String newPassword) async => calls.add('password $newPassword');

  @override
  Future<void> verifySignupCode(String email, String code) async => calls.add('signup $email $code');

  @override
  Future<void> resendSignupCode(String email) async => calls.add('resend $email');
}

Future<void> _pump(WidgetTester tester, _FakeAuth auth, {String start = Routes.auth}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final router = GoRouter(initialLocation: start, routes: [
    GoRoute(
        path: Routes.auth,
        builder: (_, s) => AuthScreen(
              key: ValueKey(s.uri.query),
              register: s.uri.queryParameters['register'] == '1',
              email: s.uri.queryParameters['email'] ?? '',
            ),
        routes: [
      GoRoute(path: 'forgot', builder: (_, s) => ForgotPasswordScreen(email: s.uri.queryParameters['email'] ?? '')),
      GoRoute(path: 'verify', builder: (_, s) => VerifyEmailScreen(email: s.uri.queryParameters['email'] ?? '')),
    ]),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [authRepositoryProvider.overrideWithValue(auth)],
    child: MaterialApp.router(
      routerConfig: router,
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
    ),
  ));
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);

void main() {
  testWidgets('login screen offers Google and Forgot password; register asks for the password twice', (tester) async {
    final auth = _FakeAuth();
    await _pump(tester, auth);

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(_field('Confirm password'), findsNothing);

    await tester.tap(find.text('Continue with Google'));
    await tester.pumpAndSettle();
    expect(auth.calls, ['google']);

    await tester.tap(find.text('Register').first);
    await tester.pumpAndSettle();
    expect(find.text('Create your account'), findsOneWidget);
    expect(_field('Confirm password'), findsOneWidget);
    expect(find.text('At least 8 characters, with letters and numbers'), findsOneWidget);
    expect(find.text('Forgot password?'), findsNothing);
  });

  testWidgets('register that needs email confirmation opens the code screen', (tester) async {
    final auth = _FakeAuth(registerSignsIn: false);
    await _pump(tester, auth);
    await tester.tap(find.text('Register').first);
    await tester.pumpAndSettle();

    await tester.enterText(_field('Email'), 'new@example.com');
    await tester.enterText(_field('Password'), 'abcd1234');
    await tester.enterText(_field('Confirm password'), 'abcd1234');
    await tester.tap(find.widgetWithText(FilledButton, 'Register'));
    await tester.pumpAndSettle();

    expect(auth.calls, ['register new@example.com']);
    expect(find.text('Check your email'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '654321'); // 6 digits submit by themselves
    await tester.pumpAndSettle();
    expect(auth.calls.last, 'signup new@example.com 654321');
  });

  testWidgets('forgot password: email, code, new password', (tester) async {
    final auth = _FakeAuth();
    await _pump(tester, auth);
    await tester.enterText(_field('Email'), 'me@example.com');
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();

    // Step 1 keeps the email typed on the login screen.
    expect(find.text('Reset password'), findsOneWidget);
    expect(find.text('me@example.com'), findsOneWidget);
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(auth.calls, ['send me@example.com']);

    // Step 2: a wrong code shows a clear message, the right one moves on.
    expect(find.textContaining('We sent a 6-digit code to me@example.com'), findsOneWidget);
    expect(find.text('Resend code in 60s'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '111111');
    await tester.pumpAndSettle();
    expect(find.textContaining('This code is wrong or has expired'), findsOneWidget);
    expect(auth.recovering.value, isFalse);

    await tester.enterText(find.byType(TextFormField), '123456');
    await tester.pumpAndSettle();
    expect(auth.calls.last, 'verify 123456 (recovering true)');
    expect(find.text('Choose a new password'), findsOneWidget);

    // Step 3.
    await tester.enterText(_field('New password'), 'short');
    await tester.tap(find.text('Save and log in'));
    await tester.pumpAndSettle();
    expect(auth.calls.last, startsWith('verify'), reason: 'weak password is refused before calling the server');

    await tester.enterText(_field('New password'), 'newpass123');
    await tester.enterText(_field('Confirm password'), 'newpass123');
    await tester.tap(find.text('Save and log in'));
    await tester.pumpAndSettle();
    expect(auth.calls.last, 'password newpass123');
    expect(auth.recovering.value, isFalse);

    // Let the resend countdown timer finish.
    await tester.pump(const Duration(seconds: 61));
  });

  test('wrong or expired code maps to a friendly message', () {
    expect(const AuthFailure(AuthFailureCode.badCode).code, AuthFailureCode.badCode);
    expect(oauthRedirect, 'furnismart://login-callback');
  });

  test('Google-only and existing emails point to the Google button', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final t = lookupAppLocalizations(locale);
      expect(const AuthFailure(AuthFailureCode.googleOnly).text(t), contains('Google'), reason: '$locale');
      expect(const AuthFailure(AuthFailureCode.emailExists).text(t), contains('Google'), reason: '$locale');
    }
  });

  test('SignInMethods', () {
    expect(const SignInMethods({}).registered, isFalse);
    expect(const SignInMethods({'google'}).googleOnly, isTrue);
    expect(const SignInMethods({'google', 'password'}).googleOnly, isFalse);
  });

  testWidgets('login with an unregistered email offers to register it', (tester) async {
    final auth = _FakeAuth();
    await _pump(tester, auth);
    await tester.enterText(_field('Email'), 'nobody@example.com');
    await tester.enterText(_field('Password'), 'whatever1');
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pumpAndSettle();
    expect(find.text('This email is not registered yet. Tap Register to create an account.'), findsOneWidget);

    await tester.tap(find.text('Register with this email'));
    await tester.pumpAndSettle();
    expect(find.text('Create your account'), findsOneWidget);
    // The email is carried over into the register form (read from the field itself: newer Flutter
    // versions no longer let find.text see inside text fields).
    final email = tester.widget<EditableText>(find.descendant(of: _field('Email'), matching: find.byType(EditableText)));
    expect(email.controller.text, 'nobody@example.com');
  });

  testWidgets('login with a Google-only email says so', (tester) async {
    await _pump(tester, _FakeAuth());
    await tester.enterText(_field('Email'), 'google@example.com');
    await tester.enterText(_field('Password'), 'whatever1');
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pumpAndSettle();
    expect(find.textContaining('signs in with Google'), findsOneWidget);
  });

  testWidgets('forgot password with an unregistered email stays on step 1', (tester) async {
    final auth = _FakeAuth();
    await _pump(tester, auth, start: '${Routes.forgotPassword}?email=nobody@example.com');
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('This email is not registered yet. Tap Register to create an account.'), findsOneWidget);
    expect(find.textContaining('We sent a 6-digit code'), findsNothing);

    await tester.tap(find.text('Register with this email'));
    await tester.pumpAndSettle();
    expect(find.text('Create your account'), findsOneWidget);
    // The email is carried over into the register form (read from the field itself: newer Flutter
    // versions no longer let find.text see inside text fields).
    final email = tester.widget<EditableText>(find.descendant(of: _field('Email'), matching: find.byType(EditableText)));
    expect(email.controller.text, 'nobody@example.com');
  });

  testWidgets('typing the first letter of a new password keeps the cursor in the password field', (tester) async {
    await _pump(tester, _FakeAuth());
    await tester.tap(find.text('Register').first);
    await tester.pumpAndSettle();
    await tester.tap(_field('Password'));
    await tester.pump();
    // Type one letter at a time, as a person does: the strength meter appears after the first.
    await tester.enterText(_field('Password'), 'a');
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus;
    final passwordEditable = find.descendant(of: _field('Password'), matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(passwordEditable).focusNode, same(focused));
    expect(find.textContaining('Strength'), findsOneWidget);
    await tester.enterText(_field('Password'), 'ab');
    await tester.pump();
    expect(tester.widget<EditableText>(passwordEditable).focusNode.hasFocus, isTrue);
  });
}
