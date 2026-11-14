import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../data/models/compatibility_result.dart';
import '../../data/models/history.dart';
import '../../data/models/recommendations.dart';
import '../../data/models/room_analysis.dart';
import '../../data/repositories/furnismart_repository.dart';

/// The room the user is working on right now: either a fresh analysis or one
/// reopened from History. Recommendations and Compatibility screens read the
/// room palette and detections from here (RSW3 UD2/UD3 pre-conditions).
class CurrentAnalysis {
  const CurrentAnalysis({
    required this.analysis,
    this.recommendations,
    this.checks = const [],
  });

  final RoomAnalysis analysis;
  final Recommendations? recommendations;
  final List<CompatibilityResult> checks;

  CurrentAnalysis copyWith({
    RoomAnalysis? analysis,
    Recommendations? recommendations,
    List<CompatibilityResult>? checks,
  }) =>
      CurrentAnalysis(
        analysis: analysis ?? this.analysis,
        recommendations: recommendations ?? this.recommendations,
        checks: checks ?? this.checks,
      );
}

class CurrentAnalysisController extends Notifier<CurrentAnalysis?> {
  @override
  CurrentAnalysis? build() {
    // Forget the working room when the user logs out or switches account.
    ref.watch(currentSessionProvider.select((s) => s?.user.id));
    return null;
  }

  FurniSmartRepository get _repo => ref.read(furniSmartRepositoryProvider);

  void setAnalysis(RoomAnalysis analysis) => state = CurrentAnalysis(analysis: analysis);

  void loadFromDetail(AnalysisDetail detail) => state = CurrentAnalysis(
        analysis: detail.analysis,
        recommendations: detail.recommendations,
        checks: detail.compatibilityChecks,
      );

  void setRecommendations(Recommendations recs) {
    final current = state;
    if (current != null && current.analysis.id == recs.analysisId) {
      state = current.copyWith(recommendations: recs);
    }
  }

  void addCheck(CompatibilityResult result) {
    final current = state;
    if (current != null && current.analysis.id == result.analysisId) {
      state = current.copyWith(checks: [result, ...current.checks]);
    }
  }

  /// UD4 step 3-4: "Save" keeps the analysis and everything attached to it.
  Future<void> save({String? title}) async {
    final current = state;
    if (current == null) return;
    await _repo.saveAnalysis(current.analysis.id, title: title);
    final a = current.analysis;
    state = current.copyWith(
      analysis: RoomAnalysis(
        id: a.id,
        title: (title != null && title.trim().isNotEmpty) ? title.trim() : a.title,
        imageUrl: a.imageUrl,
        imageWidth: a.imageWidth,
        imageHeight: a.imageHeight,
        isEmptyRoom: a.isEmptyRoom,
        isSaved: true,
        dominantColours: a.dominantColours,
        detectedFurniture: a.detectedFurniture,
        createdAt: a.createdAt,
      ),
    );
  }

  void clearIfMatches(String analysisId) {
    if (state?.analysis.id == analysisId) state = null;
  }
}

final currentAnalysisProvider =
    NotifierProvider<CurrentAnalysisController, CurrentAnalysis?>(CurrentAnalysisController.new);
