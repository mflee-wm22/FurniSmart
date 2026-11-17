import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/network/api_exception.dart';
import 'package:furnismart/features/auth/auth_widgets.dart';
import 'package:furnismart/l10n/l10n.dart';
import 'package:furnismart/shared/widgets/feedback.dart';

Widget _app(Widget home) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: home,
    );

void main() {
  testWidgets('notifications appear at the top, by kind, and go away by themselves', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(_app(Scaffold(body: Builder(builder: (c) {
      ctx = c;
      return const SizedBox.expand();
    }))));

    showSnack(ctx, 'Saved.');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Saved.'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(tester.getTopLeft(find.text('Saved.')).dy, lessThan(120));   // at the top, not the bottom

    showSnack(ctx, 'Wrong password', error: true);   // replaces the first one
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Saved.'), findsNothing);
    expect(find.byIcon(Icons.error_rounded), findsOneWidget);

    await tester.pumpAndSettle();                    // errors stay ~5 s, then leave
    expect(find.text('Wrong password'), findsNothing);

    showSnack(ctx, 'Making the report...', info: true);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.info_rounded), findsOneWidget);
    await tester.tap(find.text('Making the report...'));   // tap closes it
    await tester.pump();
    expect(find.text('Making the report...'), findsNothing);
  });

  test('password strength: weak, fair, strong', () {
    expect(passwordStrength('abc12345'), 0);
    expect(passwordStrength('abcdef123456'), 1);
    expect(passwordStrength('Abcdef12345!'), 2);
  });

  test('errors say what really went wrong', () async {
    final t = await AppLocalizations.delegate.load(const Locale('en'));
    expect(t.apiError(ApiException.serviceUnavailable), t.errOffline);
    expect(t.apiError(ApiException.timedOut), t.errTimeout);
    // The server answered 503 (restarting): not the user's connection.
    expect(t.apiError(ApiException.fromResponse(503, null)), t.errService);
    expect(t.apiError(ApiException.fromResponse(422, {'error': {'code': 'VALIDATION_ERROR', 'message': 'x'}})),
        t.errInvalidInput);
  });

  testWidgets('the strength meter shows while typing a new password', (tester) async {
    final c = TextEditingController();
    await tester.pumpWidget(_app(Scaffold(body: PasswordField(controller: c, label: 'Password', showStrength: true))));
    expect(find.textContaining('Strength'), findsNothing);
    await tester.enterText(find.byType(TextFormField), 'Abcdef12345!');
    await tester.pump();
    expect(find.text('Strength: strong'), findsOneWidget);
  });
}
