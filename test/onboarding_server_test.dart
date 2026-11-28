import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/network/server_status.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/core/settings/app_settings.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/onboarding/onboarding_screen.dart';
import 'package:furnismart/l10n/l10n.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepo extends Fake implements FurniSmartRepository {
  _FakeRepo(this.answer);
  final Completer<bool> answer;

  @override
  Future<bool> wakeUpServer() => answer.future;
}

void main() {
  testWidgets('tutorial: 5 pages, then remembered as done and the tips shown again', (tester) async {
    SharedPreferences.setMockInitialValues({'tip.layout': true});
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(initialLocation: '/welcome', routes: [
      GoRoute(path: '/welcome', builder: (_, _) => const OnboardingScreen()),
      GoRoute(path: '/analysis', builder: (_, _) => const Text('home')),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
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

    expect(find.text('What FurniSmart does'), findsOneWidget);
    for (final title in ['Photograph your room', 'Plan it, see it in 3D', 'Pick a style and colours', 'Check and share']) {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('Next'), findsNothing);
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();

    expect(find.text('home'), findsOneWidget);
    expect(prefs.getBool(OnboardingScreen.doneKey), isTrue);
    expect(prefs.getBool('tip.layout'), isNull);
  });

  test('server status: quiet when fast, "waking" when slow, "offline" on failure', () async {
    Future<(ProviderContainer, Completer<bool>)> start() async {
      final answer = Completer<bool>();
      final c = ProviderContainer(overrides: [furniSmartRepositoryProvider.overrideWithValue(_FakeRepo(answer))]);
      c.listen(serverStatusProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      return (c, answer);
    }

    // Fast answer: straight to ready, no banner.
    var (c, answer) = await start();
    expect(c.read(serverStatusProvider), ServerState.checking);
    answer.complete(true);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(serverStatusProvider), ServerState.ready);
    c.dispose();

    // Slow answer: "waking", then "wokeUp" (Server ready), then ready.
    (c, answer) = await start();
    await Future<void>.delayed(ServerStatus.slowAfter + const Duration(milliseconds: 100));
    expect(c.read(serverStatusProvider), ServerState.waking);
    answer.complete(true);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(serverStatusProvider), ServerState.wokeUp);
    c.dispose();

    // No answer.
    (c, answer) = await start();
    answer.complete(false);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(serverStatusProvider), ServerState.offline);
    c.dispose();
  });
}
