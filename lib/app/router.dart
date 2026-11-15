import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/providers.dart';
import '../features/analysis/room_analysis_screen.dart';
import '../features/auth/auth_screen.dart';
import '../features/compatibility/compatibility_screen.dart';
import '../features/history/history_screen.dart';
import '../features/recommendations/recommendations_screen.dart';
import '../features/settings/settings_screen.dart';
import 'main_shell.dart';
import 'routes.dart';

/// Signed-out users can only see /auth; signed-in users never see /auth.
final routerProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(authRepositoryProvider);
  final refresh = _StreamListenable(auth.authStateChanges);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: Routes.analysis,
    refreshListenable: refresh,
    redirect: (context, state) {
      final signedIn = auth.currentSession != null;
      final atAuth = state.matchedLocation == Routes.auth;
      if (!signedIn) return atAuth ? null : Routes.auth;
      if (atAuth) return Routes.analysis;
      return null;
    },
    routes: [
      GoRoute(path: Routes.auth, builder: (_, _) => const AuthScreen()),
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => MainShell(navigationShell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: Routes.analysis, builder: (_, _) => const RoomAnalysisScreen())]),
          StatefulShellBranch(
              routes: [GoRoute(path: Routes.recommendations, builder: (_, _) => const RecommendationsScreen())]),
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
