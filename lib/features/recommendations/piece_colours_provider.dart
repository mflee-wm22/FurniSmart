import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../data/models/piece_colours.dart';
import '../analysis/current_analysis_controller.dart';

/// The room's piece colours as the 3D view uses them (v1.29), fetched again when the style or the
/// detected furniture changes. Null while loading or when the server cannot be reached: the 2D
/// plan then draws as before.
final pieceColoursProvider = FutureProvider.autoDispose<PieceColours?>((ref) async {
  final key = ref.watch(currentAnalysisProvider.select((c) => c == null
      ? null
      : (c.analysis.id, c.analysis.selectedStyle, [for (final d in c.analysis.detectedFurniture) d.id].join(','))));
  if (key == null) return null;
  try {
    return await ref.read(furniSmartRepositoryProvider).pieceColours(key.$1);
  } catch (_) {
    return null;
  }
});
