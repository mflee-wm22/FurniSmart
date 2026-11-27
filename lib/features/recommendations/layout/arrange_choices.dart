import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/recommendations.dart';
import '../../../l10n/l10n.dart';
import '../../report/plan_image.dart';
import 'layout_checker.dart';
import 'layout_note_text.dart';
import 'layout_planner.dart';

/// Notes that say where the room's main piece went: the line that tells the layouts apart.
const _mainNotes = ['bed_wall', 'bed_wall_other', 'sofa_wall', 'sofa_wall_other', 'desk_window', 'desk_wall', 'storage_wall', 'dining_space'];

/// "Arrange for me" with more than one layout (v1.27): each as a small plan with its fit score
/// and where the main piece goes; the user taps the one to use. Returns its index, or null.
Future<int?> showArrangeChoices(
  BuildContext context, {
  required LayoutPlan plan,
  required List<ArrangeResult> results,
  required List<String> colours,
}) =>
    showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final t = ctx.l10n;
        final theme = Theme.of(ctx);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Text(t.arrangeChoicesTitle(results.length), style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(t.arrangeChoicesHint, style: theme.textTheme.bodySmall),
                const SizedBox(height: 12),
                for (var i = 0; i < results.length; i++)
                  _Choice(
                    index: i,
                    plan: plan.withItems(results[i].items),
                    note: results[i].notes.where((n) => _mainNotes.contains(n.code)).firstOrNull,
                    colours: colours,
                    onTap: () => Navigator.pop(ctx, i),
                  ),
              ],
            ),
          ),
        );
      },
    );

class _Choice extends StatefulWidget {
  const _Choice({required this.index, required this.plan, required this.note, required this.colours, required this.onTap});
  final int index;
  final LayoutPlan plan;
  final PlanNote? note;
  final List<String> colours;
  final VoidCallback onTap;

  @override
  State<_Choice> createState() => _ChoiceState();
}

class _ChoiceState extends State<_Choice> {
  Future<Uint8List>? _png;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    _png ??= renderPlanPng(widget.plan, label: t.furniture, colours: widget.colours, maxWidthPx: 520);
    final score = checkLayout(widget.plan).score;
    final colour = score >= 80 ? StatusColours.good : score >= 60 ? StatusColours.warning : StatusColours.danger;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(t.arrangeChoiceName(widget.index + 1), style: theme.textTheme.titleSmall)),
              Text(t.arrangeChoiceScore(score), style: theme.textTheme.labelLarge?.copyWith(color: colour)),
            ]),
            if (widget.note != null) ...[
              const SizedBox(height: 2),
              Text(t.layoutNoteText(widget.note!), style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 8),
            AspectRatio(
              aspectRatio: widget.plan.roomLengthM / widget.plan.roomWidthM,
              child: FutureBuilder<Uint8List>(
                future: _png,
                builder: (_, snap) => snap.hasData
                    ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(snap.data!, fit: BoxFit.contain))
                    : const Center(child: CircularProgressIndicator()),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.tonal(onPressed: widget.onTap, child: Text(t.arrangeChoiceUse)),
          ]),
        ),
      ),
    );
  }
}
