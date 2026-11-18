import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/app/main_shell.dart';
import 'package:furnismart/core/network/server_status.dart';
import 'package:furnismart/l10n/l10n.dart';
import 'package:go_router/go_router.dart';

class _Ready extends ServerStatus {
  @override
  ServerState build() => ServerState.ready;
}

void main() {
  testWidgets('the keyboard shrinks a tab once, not twice (no blank gap above it)', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);   // 360 x 780 dp
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final bodyKey = GlobalKey();
    final router = GoRouter(initialLocation: '/a', routes: [
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => MainShell(navigationShell: shell),
        branches: [
          for (final p in ['a', 'b', 'c', 'd', 'e'])
            StatefulShellBranch(routes: [
              GoRoute(
                path: '/$p',
                builder: (_, _) => Scaffold(
                  appBar: AppBar(title: const Text('Ideas')),
                  body: SizedBox.expand(key: p == 'a' ? bodyKey : null, child: const TextField()),
                ),
              ),
            ]),
        ],
      ),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [serverStatusProvider.overrideWith(_Ready.new)],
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
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);   // a 300 dp keyboard
    await tester.pumpAndSettle();
    final body = tester.getRect(find.byKey(bodyKey));
    // The page reaches down to the top of the keyboard: 780 - 300 = 480 dp, no blank gap.
    expect(body.bottom, closeTo(480, 1));
  });
}
