import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/providers.dart';
import '../core/settings/app_settings.dart';
import '../features/analysis/room_analysis_screen.dart';
import '../features/auth/auth_screen.dart';
import '../features/auth/forgot_password_screen.dart';
import '../features/auth/verify_email_screen.dart';
import '../features/compatibility/compatibility_screen.dart';
import '../features/history/history_screen.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/recommendations/recommendations_screen.dart';
import '../features/settings/settings_screen.dart';
import 'main_shell.dart';
import 'routes.dart';

/// The app's top navigator; its overlay shows the top notifications (showToast).
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Signed-out users can only see /auth; signed-in users never see /auth.
final routerProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(authRepositoryProvider);
  final refresh = _StreamListenable(auth.authStateChanges);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: Routes.analysis,
    refreshListenable: Listenable.merge([refresh, auth.recovering]),
    redirect: (context, state) {
      if (state.matchedLocation == Routes.welcome) return null;
      if (!(ref.read(sharedPreferencesProvider).getBool(OnboardingScreen.doneKey) ?? false)) return Routes.welcome;
      final signedIn = auth.currentSession != null;
      final atAuth = state.matchedLocation.startsWith(Routes.auth);
      if (!signedIn) return atAuth ? null : Routes.auth;
      // The reset code signs the user in; stay until the new password is saved.
      if (auth.recovering.value && state.matchedLocation == Routes.forgotPassword) return null;
      if (atAuth) return Routes.analysis;
      return null;
    },
    routes: [
      GoRoute(path: Routes.welcome, builder: (_, _) => const OnboardingScreen()),
      GoRoute(
          path: Routes.auth,
          builder: (_, s) => AuthScreen(
                // A new key, so "Register with this email" from Forgot password re-opens on the Register tab.
                key: ValueKey(s.uri.query),
                register: s.uri.queryParameters['register'] == '1',
                email: s.uri.queryParameters['email'] ?? '',
              ),
          routes: [
        GoRoute(path: 'forgot', builder: (_, s) => ForgotPasswordScreen(email: s.uri.queryParameters['email'] ?? '')),
        GoRoute(path: 'verify', builder: (_, s) => VerifyEmailScreen(email: s.uri.queryParameters['email'] ?? '')),
      ]),
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => MainShell(navigationShell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: Routes.analysis, builder: (_, _) => const RoomAnalysisScreen())]),
          StatefulShellBranch(
              routes: [
            GoRoute(
              path: Routes.recommendations,
              builder: (_, s) => RecommendationsScreen(
                openLayout: s.uri.queryParameters['tab'] == 'layout' ? s.uri.queryParameters['at'] : null,
              ),
            ),
          ]),
          StatefulShellBranch(
              routes: [GoRoute(path: Routes.compatibility, builder: (_, _) => const CompatibilityScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: Routes.history, builder: (_, _) => const HistoryScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: Routes.settings, builder: (_, _) => const SettingsScreen())]),
        ],
      ),
    ],
  );
});

class _StreamListenable extends ChangeNotifier {
  _StreamListenable(Stream<dynamic> stream) {
    _sub = stream.listen((_) => notifyListeners());
  }
  late final StreamSubscription<dynamic> _sub;

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}
