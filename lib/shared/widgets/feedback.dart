import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../l10n/l10n.dart';

enum ToastKind { success, error, info }

/// Top-of-screen notification ("Saved.", "Wrong password", ...). Kept the old name so every
/// screen got the new look at once. Errors stay longer than good news.
void showSnack(BuildContext context, String message, {bool error = false, bool info = false}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  showToast(overlay, message, kind: error ? ToastKind.error : (info ? ToastKind.info : ToastKind.success));
}

OverlayEntry? _currentToast;

/// Shows [message] at the top of [overlay]; a newer toast replaces an older one.
void showToast(OverlayState overlay, String message, {ToastKind kind = ToastKind.success}) {
  _currentToast?.remove();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Toast(
      message: message,
      kind: kind,
      onDone: () {
        if (_currentToast == entry) _currentToast = null;
        if (entry.mounted) entry.remove();
      },
    ),
  );
  _currentToast = entry;
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  const _Toast({required this.message, required this.kind, required this.onDone});
  final String message;
  final ToastKind kind;
  final VoidCallback onDone;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  static const _in = Duration(milliseconds: 260);
  late final Duration _hold = Duration(milliseconds: widget.kind == ToastKind.error ? 4500 : 2800);
  // One controller runs the whole life: slide in, stay, slide out. No separate timer.
  late final AnimationController _c = AnimationController(vsync: this, duration: _in * 2 + _hold)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onDone();
    })
    ..forward();

  late final _shown = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0).chain(CurveTween(curve: Curves.easeOutCubic)), weight: _w(_in)),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: _w(_hold)),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0).chain(CurveTween(curve: Curves.easeInCubic)), weight: _w(_in)),
  ]).animate(_c);

  static double _w(Duration d) => d.inMilliseconds.toDouble();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, colour) = switch (widget.kind) {
      ToastKind.success => (Icons.check_circle_rounded, StatusColours.good),
      ToastKind.error => (Icons.error_rounded, scheme.error),
      ToastKind.info => (Icons.info_rounded, scheme.primary),
    };
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: AnimatedBuilder(
              animation: _shown,
              builder: (_, child) => Opacity(
                opacity: _shown.value.clamp(0.0, 1.0),
                child: Transform.translate(offset: Offset(0, -24 * (1 - _shown.value)), child: child),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: GestureDetector(
                  onTap: widget.onDone,
                  onVerticalDragEnd: (d) {
                    if ((d.primaryVelocity ?? 0) < 0) widget.onDone();
                  },
                  child: Material(
                    elevation: 3,
                    shadowColor: Colors.black26,
                    color: scheme.surfaceContainerLowest,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: IntrinsicHeight(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Container(width: 5, color: colour),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
                            child: Row(children: [
                              Icon(icon, color: colour, size: 26),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(widget.message,
                                    style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
                              ),
                            ]),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The buttons at the bottom of every dialog: Cancel and the main action side by side, the same
/// width. (App buttons are full-width by default, which in a dialog pushed Cancel onto its own
/// line in the bottom-right corner.) [destructive] paints the main action red (delete, remove).
class DialogActions extends StatelessWidget {
  const DialogActions({
    super.key,
    required this.confirmLabel,
    required this.onConfirm,
    this.onCancel,
    this.cancelLabel,
    this.destructive = false,
    this.busy = false,
  });

  final String confirmLabel;
  final VoidCallback? onConfirm;

  /// Default: close the dialog.
  final VoidCallback? onCancel;
  final String? cancelLabel;
  final bool destructive;

  /// Shows a spinner in the main button and disables both.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const size = Size(0, 46);
    return Row(children: [
      Expanded(
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: size),
          onPressed: busy ? null : (onCancel ?? () => Navigator.pop(context)),
          child: Text(cancelLabel ?? context.l10n.actionCancel),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: size,
            backgroundColor: destructive ? scheme.error : null,
            foregroundColor: destructive ? scheme.onError : null,
          ),
          onPressed: busy ? null : onConfirm,
          child: busy
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(confirmLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    ]);
  }
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String? confirmLabel,
  bool? destructive,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        DialogActions(
          confirmLabel: confirmLabel ?? ctx.l10n.actionDelete,
          onConfirm: () => Navigator.pop(ctx, true),
          onCancel: () => Navigator.pop(ctx, false),
          // A plain "Delete" is destructive unless the caller says otherwise.
          destructive: destructive ?? confirmLabel == null,
        ),
      ],
    ),
  );
  return result ?? false; // dismissing the dialog = cancel (UD4 A5)
}

/// Coloured banner for warnings such as "Colour Clash Detected".
class WarningBanner extends StatelessWidget {
  const WarningBanner({super.key, required this.title, required this.message, this.danger = false});

  final String title;
  final String message;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colour = danger ? StatusColours.danger : StatusColours.warning;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.12),
        border: Border.all(color: colour),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(danger ? Icons.error_outline : Icons.warning_amber_rounded, color: colour),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontWeight: FontWeight.bold, color: colour)),
                const SizedBox(height: 2),
                Text(message),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Centered message with an optional action, for empty and error states.
class MessageView extends StatelessWidget {
  const MessageView({super.key, required this.icon, required this.message, this.actionLabel, this.onAction});

  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 16),
            Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Full-screen blocking progress overlay used during AI requests.
class BusyOverlay extends StatelessWidget {
  const BusyOverlay({super.key, required this.busy, required this.message, required this.child});

  final bool busy;
  final String message;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        AbsorbPointer(absorbing: busy, child: child),
        if (busy)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black45,
              child: Center(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 16),
                        Text(message, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
