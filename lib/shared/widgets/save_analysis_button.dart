import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../features/analysis/current_analysis_controller.dart';
import '../../features/history/history_controller.dart';
import '../../l10n/l10n.dart';
import 'feedback.dart';

/// App-bar action: "Save" the current analysis to History (RSW3 UD4 steps 3-4).
/// Recommendations and compatibility checks are attached to the analysis, so
/// saving once keeps all of them.
class SaveAnalysisButton extends ConsumerWidget {
  const SaveAnalysisButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final current = ref.watch(currentAnalysisProvider);
    if (current == null) return const SizedBox.shrink();
    final saved = current.analysis.isSaved;

    return IconButton(
      tooltip: saved ? t.savedTooltip : t.saveTooltip,
      icon: Icon(saved ? Icons.bookmark : Icons.bookmark_add_outlined),
      onPressed: saved
          ? () => showSnack(context, t.savedInfo, info: true) // not locked: edits go to the same record
          : () => promptSaveAnalysis(context, ref),
    );
  }
}

/// Ask for a title, then keep the current analysis (with everything attached) in History.
Future<void> promptSaveAnalysis(BuildContext context, WidgetRef ref) async {
  final t = context.l10n;
  final current = ref.read(currentAnalysisProvider);
  if (current == null || current.analysis.isSaved) return;
  final title = await showDialog<String>(
    context: context,
    builder: (_) => _TitleDialog(initial: current.analysis.title),
  );
  if (title == null) return;
  try {
    await ref.read(currentAnalysisProvider.notifier).save(title: title);
    ref.invalidate(historyProvider); // new item appears in the History tab
    if (context.mounted) showSnack(context, t.msgSaved);
  } on ApiException {
    if (context.mounted) showSnack(context, t.errSaveFailed, error: true);
  }
}

class _TitleDialog extends StatefulWidget {
  const _TitleDialog({required this.initial});
  final String initial;

  @override
  State<_TitleDialog> createState() => _TitleDialogState();
}

class _TitleDialogState extends State<_TitleDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return AlertDialog(
      title: Text(t.saveDialogTitle),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 100,
        decoration: InputDecoration(
          labelText: t.saveDialogLabel,
          hintText: t.saveDialogHint,
          helperText: t.saveDialogKeep(widget.initial),
          helperMaxLines: 2,
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t.actionCancel)),
        FilledButton(onPressed: () => Navigator.pop(context, _controller.text), child: Text(t.actionSave)),
      ],
    );
  }
}
