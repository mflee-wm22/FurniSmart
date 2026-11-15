import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/feedback.dart';
import 'current_analysis_controller.dart';

/// Which kind of room is this? Shows the server's guess and lets the user overrule it,
/// so a bedroom is never quietly given living-room advice.
class RoomTypeSelector extends ConsumerWidget {
  const RoomTypeSelector({super.key});

  static const types = ['living_room', 'bedroom', 'study', 'dining_room', 'kitchen', 'other'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final analysis = ref.watch(currentAnalysisProvider.select((c) => c?.analysis));
    if (analysis == null) return const SizedBox.shrink();
    final theme = Theme.of(context);

    Future<void> choose(String? type) async {
      try {
        await ref.read(currentAnalysisProvider.notifier).chooseRoomType(type);
      } on ApiException catch (e) {
        if (context.mounted) showSnack(context, t.apiError(e), error: true);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(t.roomTypeTitle, style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            ChoiceChip(
              label: Text(analysis.roomTypeChosen ? t.roomTypeAuto : '${t.roomTypeAuto} · ${t.roomTypeName(analysis.roomType)}'),
              selected: !analysis.roomTypeChosen,
              onSelected: (_) => analysis.roomTypeChosen ? choose(null) : null,
            ),
            for (final type in types)
              ChoiceChip(
                label: Text(t.roomTypeName(type)),
                selected: analysis.roomTypeChosen && analysis.roomType == type,
                onSelected: (_) => choose(type),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(analysis.roomTypeChosen ? t.roomTypeChosenHint : t.roomTypeAutoHint, style: theme.textTheme.bodySmall),
      ],
    );
  }
}
