import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../data/furniture_types.dart';
import '../../data/models/room_analysis.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/detection_overlay.dart';
import '../../shared/widgets/feedback.dart';
import 'current_analysis_controller.dart';

/// Items the app is unsure about and the user has not checked yet.
List<DetectedFurniture> unsureItems(RoomAnalysis analysis) => [
      for (final f in analysis.detectedFurniture)
        if (f.needsCheck && !f.confirmed && !f.userAdded) f,
    ];

/// "2 items to check": shown on the analysis screen while there is anything to check.
class UnsureCheckCard extends ConsumerWidget {
  const UnsureCheckCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final analysis = ref.watch(currentAnalysisProvider)?.analysis;
    if (analysis == null) return const SizedBox.shrink();
    final count = unsureItems(analysis).length;
    if (count == 0) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.help_outline, color: scheme.onTertiaryContainer),
              const SizedBox(width: 8),
              Expanded(child: Text(t.checkCardTitle(count), style: Theme.of(context).textTheme.titleSmall)),
            ]),
            const SizedBox(height: 4),
            Text(t.checkCardBody),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () => showUnsureCheck(context),
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(t.checkNow),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showUnsureCheck(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const UnsureCheckSheet(),
    );

/// One question at a time: "Is this a sofa?" with the photo zoomed on the item.
/// Answers: yes / the detector's second choice / another type / not furniture.
class UnsureCheckSheet extends ConsumerStatefulWidget {
  const UnsureCheckSheet({super.key});

  @override
  ConsumerState<UnsureCheckSheet> createState() => _UnsureCheckSheetState();
}

class _UnsureCheckSheetState extends ConsumerState<UnsureCheckSheet> {
  late final int _total =
      unsureItems(ref.read(currentAnalysisProvider)!.analysis).length;
  int _answered = 0;
  bool _busy = false;

  CurrentAnalysisController get _ctrl => ref.read(currentAnalysisProvider.notifier);

  Future<void> _answer(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) setState(() => _answered++);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _other(DetectedFurniture item) async {
    final t = context.l10n;
    final type = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(t.detChooseType, style: Theme.of(ctx).textTheme.titleMedium),
            ),
            for (final type in detectableFurniture)
              if (type != item.className)
                ListTile(title: Text(t.furniture(type)), onTap: () => Navigator.pop(ctx, type)),
          ],
        ),
      ),
    );
    if (type != null && mounted) await _answer(() => _ctrl.relabelFurniture(item.id, type));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final analysis = ref.watch(currentAnalysisProvider)?.analysis;
    final remaining = analysis == null ? const <DetectedFurniture>[] : unsureItems(analysis);

    if (analysis == null || remaining.isEmpty) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.check_circle_outline, size: 48, color: Colors.green),
            const SizedBox(height: 8),
            Text(t.checkAllDone, style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => Navigator.pop(context), child: Text(t.actionClose)),
          ]),
        ),
      );
    }

    final item = remaining.first;
    final name = t.furniture(item.className);
    final alt = item.altClassName;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t.checkProgress(math.min(_answered + 1, _total), math.max(_total, _answered + 1)),
                style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ItemCloseUp(analysis: analysis, item: item),
            ),
            const SizedBox(height: 12),
            Text(t.checkQuestion(name), style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : () => _answer(() => _ctrl.confirmFurniture(item.id)),
              icon: const Icon(Icons.check),
              label: Text(t.checkYes),
            ),
            if (alt != null && alt != item.className && detectableFurniture.contains(alt)) ...[
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: _busy ? null : () => _answer(() => _ctrl.relabelFurniture(item.id, alt)),
                icon: const Icon(Icons.swap_horiz),
                label: Text(t.checkItsAlt(t.furniture(alt))),
              ),
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _other(item),
              icon: const Icon(Icons.edit_outlined),
              label: Text(t.checkOther),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _answer(() => _ctrl.deleteFurniture(item.id)),
              icon: Icon(Icons.delete_outline, color: theme.colorScheme.error),
              label: Text(t.checkRemove, style: TextStyle(color: theme.colorScheme.error)),
            ),
            const SizedBox(height: 4),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(t.checkLater)),
            if (_busy) const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }
}

/// The photo cropped around one item (with some room around it), its box drawn on top.
class ItemCloseUp extends StatelessWidget {
  const ItemCloseUp({super.key, required this.analysis, required this.item, this.maxHeight = 260});

  final RoomAnalysis analysis;
  final DetectedFurniture item;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final w = analysis.imageWidth.toDouble(), h = analysis.imageHeight.toDouble();
    // Crop: the box plus half its size around it, at least a quarter of the photo.
    final cw = math.min(w, math.max(item.bboxWidth * 2, w / 4));
    final ch = math.min(h, math.max(item.bboxHeight * 2, h / 4));
    final cx = (item.bboxX + item.bboxWidth / 2 - cw / 2).clamp(0.0, w - cw);
    final cy = (item.bboxY + item.bboxHeight / 2 - ch / 2).clamp(0.0, h - ch);
    return LayoutBuilder(builder: (context, c) {
      final scale = math.min(c.maxWidth / cw, maxHeight / ch);
      return Center(
        child: SizedBox(
          width: cw * scale,
          height: ch * scale,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: w * scale,
              maxWidth: w * scale,
              minHeight: h * scale,
              maxHeight: h * scale,
              child: Transform.translate(
                offset: Offset(-cx * scale, -cy * scale),
                child: DetectionOverlay(analysis: analysis, onlyId: item.id, selectedId: item.id, rounded: false),
              ),
            ),
          ),
        ),
      );
    });
  }
}
