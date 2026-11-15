import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/network/api_exception.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/core/settings/app_settings.dart';
import 'package:furnismart/data/models/profile.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/settings/settings_screen.dart';
import 'package:furnismart/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepo extends Fake implements FurniSmartRepository {
  _FakeRepo({this.failLoad = false});

  final bool failLoad;
  Profile current = const Profile(email: 'a@b.com', displayName: null, avatarUrl: null);
  final savedNames = <String>[];

  @override
  Future<Profile> profile() async {
    if (failLoad) throw ApiException.serviceUnavailable;
    return current;
  }

  @override
  Future<Profile> updateDisplayName(String name) async {
    savedNames.add(name);
    current = Profile(email: current.email, displayName: name.trim().isEmpty ? null : name.trim(), avatarUrl: null);
    return current;
  }
}

Future<void> _pump(WidgetTester tester, _FakeRepo repo) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      furniSmartRepositoryProvider.overrideWithValue(repo),
      currentSessionProvider.overrideWithValue(null),
    ],
    retry: noAutomaticRetry,
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const SettingsScreen(),
    ),
  ));
}

IconButton _editButton(WidgetTester tester) =>
    tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.edit_outlined));

void main() {
  testWidgets('display name can be edited and is shown afterwards', (tester) async {
    final repo = _FakeRepo();
    await _pump(tester, repo);
    await tester.pumpAndSettle();

    expect(_editButton(tester).onPressed, isNotNull);
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Man Fei');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(repo.savedNames, ['Man Fei']);
    expect(find.text('Man Fei'), findsOneWidget);
  });

  testWidgets('edit button still works when the profile could not be loaded', (tester) async {
    final repo = _FakeRepo(failLoad: true);
    await _pump(tester, repo);
    // Riverpod 3 would retry silently and keep the state "loading": look at several moments.
    for (final ms in [50, 500, 3000]) {
      await tester.pump(Duration(milliseconds: ms));
      expect(_editButton(tester).onPressed, isNotNull, reason: 'edit disabled after ${ms}ms');
    }

    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Lee');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(repo.savedNames, ['Lee']);
  });
}
