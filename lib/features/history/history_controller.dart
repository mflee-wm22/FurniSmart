import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../data/models/history.dart';
import '../analysis/current_analysis_controller.dart';

class HistoryState {
  const HistoryState({this.items = const [], this.nextOffset, this.loadingMore = false});

  final List<HistoryItem> items;
  final int? nextOffset;
  final bool loadingMore;

  bool get hasMore => nextOffset != null;
}

/// Saved analyses, newest first, with "load more" paging (FR12) and delete (FR13).
class HistoryController extends AsyncNotifier<HistoryState> {
  static const _pageSize = 20;

  @override
  Future<HistoryState> build() async {
    ref.watch(currentSessionProvider.select((s) => s?.user.id));
    final page = await ref.read(furniSmartRepositoryProvider).history(limit: _pageSize);
    return HistoryState(items: page.items, nextOffset: page.nextOffset);
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || !current.hasMore || current.loadingMore) return;
    state = AsyncData(HistoryState(items: current.items, nextOffset: current.nextOffset, loadingMore: true));
    try {
      final page = await ref.read(furniSmartRepositoryProvider).history(limit: _pageSize, offset: current.nextOffset!);
      state = AsyncData(HistoryState(items: [...current.items, ...page.items], nextOffset: page.nextOffset));
    } catch (_) {
      state = AsyncData(current); // keep what we had; the user can retry by scrolling
    }
  }

  /// Throws ApiException on failure so the screen can show the message.
  Future<void> delete(String id) async {
    await ref.read(furniSmartRepositoryProvider).deleteAnalysis(id);
    ref.read(currentAnalysisProvider.notifier).clearIfMatches(id);
    final current = state.value;
    if (current != null) {
      state = AsyncData(HistoryState(
        items: current.items.where((i) => i.id != id).toList(),
        nextOffset: current.nextOffset == null ? null : current.nextOffset! - 1,
      ));
    }
  }
}

final historyProvider = AsyncNotifierProvider<HistoryController, HistoryState>(HistoryController.new);
