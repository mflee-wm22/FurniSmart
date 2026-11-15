import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../l10n/l10n.dart';

/// Main Dashboard: bottom navigation across the four RSW3 modules plus "Me".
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
              label: t.navAnalyse),
          NavigationDestination(
              icon: const Icon(Icons.lightbulb_outline), selectedIcon: const Icon(Icons.lightbulb), label: t.navRecommend),
          NavigationDestination(
              icon: const Icon(Icons.compare_outlined), selectedIcon: const Icon(Icons.compare), label: t.navCheck),
          NavigationDestination(
              icon: const Icon(Icons.history_outlined), selectedIcon: const Icon(Icons.history), label: t.navHistory),
          NavigationDestination(
              icon: const Icon(Icons.person_outline), selectedIcon: const Icon(Icons.person), label: t.navMe),
        ],
      ),
    );
  }
}
