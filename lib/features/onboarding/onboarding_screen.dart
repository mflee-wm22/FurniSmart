import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/settings/app_settings.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/first_tip.dart';

/// Shown once, on the first launch (and again from Me > How to use FurniSmart): what the app is
/// for, then photo -> plan and 3D -> style and colours -> match a product and share (v1.28).
/// Finishing it shows the pages' first-time tips again.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  static const doneKey = 'onboarding.done';

  static bool isDone(WidgetRef ref) => ref.read(sharedPreferencesProvider).getBool(doneKey) ?? false;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _Page {
  const _Page(this.icon, this.title, this.body);
  final IconData icon;
  final String title;
  final String body;
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setBool(OnboardingScreen.doneKey, true);
    await FirstTip.showAllAgain(prefs);
    if (!mounted) return;
    // Opened again from the Me tab: go back there. First launch: on to login.
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(Routes.analysis); // the router sends a signed-out user to Login
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pages = [
      _Page(Icons.chair_outlined, t.obWhatTitle, t.obWhatBody),
      _Page(Icons.photo_camera_outlined, t.ob1Title, t.ob1Body),
      _Page(Icons.view_in_ar, t.ob2Title, t.ob2Body(t.layoutArrange)),
      _Page(Icons.palette_outlined, t.ob3Title, t.ob3Body),
      _Page(Icons.share_outlined, t.ob4Title, t.ob4Body(t.navCheck)),
    ];
    final last = _index == pages.length - 1;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: TextButton(onPressed: last ? null : _finish, child: Text(last ? '' : t.obSkip)),
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _controller,
                itemCount: pages.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (_, i) {
                  final p = pages[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 160,
                          height: 160,
                          decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
                          child: Icon(p.icon, size: 72, color: scheme.onPrimaryContainer),
                        ),
                        const SizedBox(height: 16),
                        Text('${i + 1} / ${pages.length}', style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary)),
                        const SizedBox(height: 16),
                        Text(p.title,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 12),
                        Text(p.body,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  );
                },
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < pages.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: i == _index ? 24 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: i == _index ? scheme.primary : scheme.outlineVariant,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: FilledButton(
                onPressed: last
                    ? _finish
                    : () => _controller.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeOut),
                child: Text(last ? t.obStart : t.obNext),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
