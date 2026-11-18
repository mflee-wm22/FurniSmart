import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/network/server_status.dart';
import '../features/analysis/current_analysis_controller.dart';
import '../core/theme/app_theme.dart';
import '../l10n/l10n.dart';

/// Main Dashboard: bottom navigation across the four RSW3 modules plus "Me".
/// Labels are one short word so they never wrap; a long press shows what the tab does.
class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  @override
  void initState() {
    super.initState();
    // Reopen the room the user was working on last time (it is saved, see RoomAnalysisScreen).
    Future.microtask(() async {
      try {
        await ref.read(currentAnalysisProvider.notifier).restoreLast();
      } catch (_) {
        // Not signed in yet, or offline: start with no room, as before.
      }
    });
  }

  StatefulNavigationShell get navigationShell => widget.navigationShell;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final banner = const {ServerState.waking, ServerState.wokeUp, ServerState.offline}
        .contains(ref.watch(serverStatusProvider));
    return Scaffold(
      body: Column(children: [
        const _ServerBanner(),
        // The banner already sits under the status bar. The Builder matters: it reads the
        // Scaffold's own MediaQuery, where the keyboard is already accounted for. Using this
        // widget's outer context brought the keyboard height back, so the tab's Scaffold made room
        // for it a second time (a blank gap as tall as the keyboard when typing the room size).
        Expanded(
          child: Builder(
            builder: (inner) => MediaQuery.removePadding(context: inner, removeTop: banner, child: navigationShell),
          ),
        ),
      ]),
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

/// Thin strip under the status bar while the free-tier server starts (or is unreachable).
class _ServerBanner extends ConsumerWidget {
  const _ServerBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(serverStatusProvider);
    final (Widget? icon, String? text, Color? bg, Color? fg) = switch (state) {
      ServerState.waking => (
          const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          t.serverWaking,
          scheme.secondaryContainer,
          scheme.onSecondaryContainer,
        ),
      ServerState.wokeUp => (
          const Icon(Icons.check_circle, size: 18, color: StatusColours.good),
          t.serverReady,
          scheme.secondaryContainer,
          scheme.onSecondaryContainer,
        ),
      ServerState.offline => (
          Icon(Icons.cloud_off, size: 18, color: scheme.onErrorContainer),
          t.serverOffline,
          scheme.errorContainer,
          scheme.onErrorContainer,
        ),
      _ => (null, null, null, null),
    };
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      child: text == null
          ? const SizedBox(width: double.infinity)
          : Material(
              color: bg,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Row(children: [
                    icon!,
                    const SizedBox(width: 12),
                    Expanded(child: Text(text, style: TextStyle(color: fg, fontSize: 13))),
                    if (state == ServerState.offline)
                      TextButton(
                        onPressed: () => ref.read(serverStatusProvider.notifier).check(),
                        child: Text(t.actionRetry),
                      ),
                  ]),
                ),
              ),
            ),
    );
  }
}
