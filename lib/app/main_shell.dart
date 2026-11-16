import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../l10n/l10n.dart';

/// Main Dashboard: bottom navigation across the four RSW3 modules plus "Me".
/// Labels are one short word so they never wrap; a long press shows what the tab does.
class MainShell extends StatelessWidget {
  const MainShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: (i) => navigationShell.goBranch(i, initialLocation: i == navigationShell.currentIndex),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.photo_camera_outlined),
            selectedIcon: const Icon(Icons.photo_camera),
            label: t.navAnalyse,
            tooltip: t.navAnalyseHint,
          ),
          NavigationDestination(
            icon: const Icon(Icons.auto_awesome_outlined),
            selectedIcon: const Icon(Icons.auto_awesome),
            label: t.navRecommend,
            tooltip: t.navRecommendHint,
          ),
          NavigationDestination(
            icon: const Icon(Icons.chair_outlined),
            selectedIcon: const Icon(Icons.chair),
            label: t.navCheck,
            tooltip: t.navCheckHint,
          ),
          NavigationDestination(
            icon: const Icon(Icons.bookmarks_outlined),
            selectedIcon: const Icon(Icons.bookmarks),
            label: t.navHistory,
            tooltip: t.navHistoryHint,
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            selectedIcon: const Icon(Icons.person),
            label: t.navMe,
            tooltip: t.navMeHint,
          ),
        ],
      ),
    );
  }
}
