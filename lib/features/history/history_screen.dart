import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/routes.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/utils/colour_utils.dart';
import '../../data/models/history.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/detection_overlay.dart';
import '../../shared/widgets/feedback.dart';
import '../../shared/widgets/photo_viewer.dart';
import '../analysis/current_analysis_controller.dart';
import 'history_controller.dart';

/// User Account & History Module (RSW3 UD4 steps 5-10).
class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final history = ref.watch(historyProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(t.historyTitle),
      ),
      body: history.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => MessageView(
          icon: Icons.cloud_off,
          message: e is ApiException ? t.apiError(e) : t.historyLoadFailed,
          actionLabel: t.actionRetry,
          onAction: () => ref.read(historyProvider.notifier).refresh(),
        ),
        data: (state) => RefreshIndicator(
          onRefresh: () => ref.read(historyProvider.notifier).refresh(),
          child: state.items.isEmpty
              ? ListView(children: [
                  const SizedBox(height: 120),
                  MessageView(icon: Icons.history, message: t.historyEmpty),
                ])
              : NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n.metrics.pixels > n.metrics.maxScrollExtent - 300) {
                      ref.read(historyProvider.notifier).loadMore();
                    }
                    return false;
                  },
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: state.items.length + (state.hasMore ? 1 : 0),
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, i) => i == state.items.length
                        ? const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
                        : _HistoryTile(item: state.items[i]),
                  ),
                ),
        ),
      ),
    );
  }
}

class _HistoryTile extends ConsumerStatefulWidget {
  const _HistoryTile({required this.item});
  final HistoryItem item;

  @override
  ConsumerState<_HistoryTile> createState() => _HistoryTileState();
}

class _HistoryTileState extends ConsumerState<_HistoryTile> {
  bool _opening = false;

  Future<void> _open() async {
    setState(() => _opening = true);
    try {
      final detail = await ref.read(furniSmartRepositoryProvider).analysisDetail(widget.item.id);
      ref.read(currentAnalysisProvider.notifier).loadFromDetail(detail);
      // Saved recommendations are the main result: open them first when there are any.
      if (mounted) context.go(widget.item.hasRecommendations ? Routes.recommendationsLayout() : Routes.analysis);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  /// Opens the photo full screen (pinch to zoom, boxes can be hidden) without
  /// leaving History.
  Future<void> _viewPhoto() async {
    setState(() => _opening = true);
    try {
      final detail = await ref.read(furniSmartRepositoryProvider).analysisDetail(widget.item.id);
      if (!mounted) return;
      await showPhotoViewer(
        context,
        title: detail.analysis.title,
        hasBoxes: !detail.analysis.isEmptyRoom,
        builder: (_, show) => DetectionOverlay(analysis: detail.analysis, showBoxes: show, rounded: false),
      );
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _delete() async {
    final t = context.l10n;
    final ok = await confirmDialog(context, title: t.historyDeleteTitle, message: t.historyDeleteMessage(widget.item.title));
    if (!ok) return; // UD4 A5: cancelled, record kept
    try {
      await ref.read(historyProvider.notifier).delete(widget.item.id);
      if (mounted) showSnack(context, t.msgDeleted);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final item = widget.item;
    final theme = Theme.of(context);
    final details = [
      item.isEmptyRoom ? t.historyEmptyRoom : t.historyFurniture(item.furnitureCount),
      if (item.hasRecommendations) t.historyRecs,
      if (item.selectedStyle != null) t.styleName(item.selectedStyle!),
      if (item.layoutEdited) t.historyLayoutEdited,
      if (item.compatibilityCheckCount > 0) t.historyChecks(item.compatibilityCheckCount),
    ].join(' • ');

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _opening ? null : _open,
        child: Row(
          children: [
            SizedBox(
              width: 96,
              height: 96,
              child: Stack(fit: StackFit.expand, children: [
                Image.network(item.imageUrl, fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black12, child: Icon(Icons.image))),
                // Tapping the photo enlarges it; tapping anywhere else opens the record.
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: Tooltip(
                    message: t.zoomTooltip,
                    child: const DecoratedBox(
                      decoration: BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                      child: Padding(padding: EdgeInsets.all(4), child: Icon(Icons.zoom_out_map, size: 14, color: Colors.white)),
                    ),
                  ),
                ),
                Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _opening ? null : _viewPhoto)),
              ]),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, style: theme.textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag()).add_jm().format(item.createdAt), style: theme.textTheme.bodySmall),
                    const SizedBox(height: 6),
                    Row(children: [
                      for (final hex in item.palette)
                        Container(
                          width: 18,
                          height: 18,
                          margin: const EdgeInsets.only(right: 4),
                          decoration: BoxDecoration(color: colorFromHex(hex), borderRadius: BorderRadius.circular(4)),
                        ),
                    ]),
                    const SizedBox(height: 6),
                    Text(details, style: theme.textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ),
            if (_opening)
              const Padding(padding: EdgeInsets.all(12), child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)))
            else
              IconButton(tooltip: t.actionDelete, icon: const Icon(Icons.delete_outline), onPressed: _delete),
          ],
        ),
      ),
    );
  }
}
