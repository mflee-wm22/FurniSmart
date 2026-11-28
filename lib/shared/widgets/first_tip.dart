import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/settings/app_settings.dart';
import '../../l10n/l10n.dart';

/// A tip that explains a page the first time it is opened (v1.28), until the user taps
/// "Got it". Seeing the tutorial again (Me > How to use FurniSmart) shows the tips again.
class FirstTip extends ConsumerStatefulWidget {
  const FirstTip({
    super.key,
    required this.id,
    required this.title,
    required this.lines,
    this.icon = Icons.lightbulb_outline,
    this.actionLabel,
    this.onAction,
  });

  /// Kept on the phone as `tip.<id>` = true once closed.
  final String id;
  final String title;
  final List<String> lines;
  final IconData icon;

  /// An optional button that does what the tip suggests (it closes the tip too).
  final String? actionLabel;
  final VoidCallback? onAction;

  static const prefix = 'tip.';

  /// Shows every tip again.
  static Future<void> showAllAgain(SharedPreferences prefs) async {
    for (final key in prefs.getKeys().where((k) => k.startsWith(prefix)).toList()) {
      await prefs.remove(key);
    }
  }

  @override
  ConsumerState<FirstTip> createState() => _FirstTipState();
}

class _FirstTipState extends ConsumerState<FirstTip> {
  late bool _hidden = _seen();

  bool _seen() {
    try {
      return ref.read(sharedPreferencesProvider).getBool('${FirstTip.prefix}${widget.id}') ?? false;
    } catch (_) {
      return true; // no settings (tests that do not care): no tip
    }
  }

  void _close() {
    setState(() => _hidden = true);
    try {
      ref.read(sharedPreferencesProvider).setBool('${FirstTip.prefix}${widget.id}', true);
    } catch (_) {/* not kept: shown again next time */}
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();
    final t = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        color: scheme.secondaryContainer,
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(widget.icon, color: scheme.onSecondaryContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(widget.title,
                    style: theme.textTheme.titleSmall?.copyWith(color: scheme.onSecondaryContainer, fontWeight: FontWeight.w700)),
              ),
            ]),
            const SizedBox(height: 8),
            for (final line in widget.lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 6, right: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 7, right: 8, left: 4),
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(color: scheme.onSecondaryContainer, shape: BoxShape.circle),
                    ),
                  ),
                  Expanded(
                    child: Text(line, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSecondaryContainer)),
                  ),
                ]),
              ),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (widget.actionLabel != null && widget.onAction != null)
                TextButton(
                  onPressed: () {
                    _close();
                    widget.onAction!();
                  },
                  child: Text(widget.actionLabel!),
                ),
              TextButton(onPressed: _close, child: Text(t.tipGotIt)),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// One part of a help sheet: an icon, a heading and what it does.
typedef HelpPart = (IconData icon, String title, String body);

/// "How to use this page": the page explained part by part, whenever the user asks (v1.28).
Future<void> showHelpSheet(BuildContext context, {required String title, required List<HelpPart> parts}) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              children: [
                Text(title, style: theme.textTheme.titleLarge),
                const SizedBox(height: 12),
                for (final (icon, heading, body) in parts)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(icon, color: theme.colorScheme.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(heading, style: theme.textTheme.titleSmall),
                          const SizedBox(height: 2),
                          Text(body, style: theme.textTheme.bodyMedium),
                        ]),
                      ),
                    ]),
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.tipGotIt)),
                ),
              ],
            ),
          ),
        );
      },
    );
