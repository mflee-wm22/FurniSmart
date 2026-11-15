/// Models for the User Account & History Module (UD4).
library;

import 'compatibility_result.dart';
import 'recommendations.dart';
import 'room_analysis.dart';

class HistoryItem {
  const HistoryItem({
    required this.id,
    required this.title,
    required this.imageUrl,
    required this.isEmptyRoom,
    required this.createdAt,
    required this.palette,
    required this.furnitureCount,
    required this.hasRecommendations,
    required this.compatibilityCheckCount,
    this.selectedStyle,
    this.layoutEdited = false,
  });

  factory HistoryItem.fromJson(Map<String, dynamic> j) => HistoryItem(
        selectedStyle: j['selected_style'] as String?,
        layoutEdited: j['layout_edited'] as bool? ?? false,
        id: j['id'] as String,
        title: j['title'] as String,
        imageUrl: j['image_url'] as String,
        isEmptyRoom: j['is_empty_room'] as bool,
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
        palette: (j['palette'] as List).cast<String>(),
        furnitureCount: j['furniture_count'] as int,
        hasRecommendations: j['has_recommendations'] as bool,
        compatibilityCheckCount: j['compatibility_check_count'] as int,
      );

  final String id;
  final String title;
  final String imageUrl;
  final bool isEmptyRoom;
  final DateTime createdAt;
  final List<String> palette;
  final int furnitureCount;
  final bool hasRecommendations;
  final int compatibilityCheckCount;

  /// Style the user picked, and whether they moved pieces in the 2D plan.
  final String? selectedStyle;
  final bool layoutEdited;
}

class HistoryPage {
  const HistoryPage({required this.items, required this.nextOffset});

  factory HistoryPage.fromJson(Map<String, dynamic> j) => HistoryPage(
        items: (j['items'] as List).map((e) => HistoryItem.fromJson(e as Map<String, dynamic>)).toList(),
        nextOffset: j['next_offset'] as int?,
      );

  final List<HistoryItem> items;
  final int? nextOffset;
}

/// Everything known about one analysis: the room, its latest
/// recommendations (if generated) and all product checks against it.
class AnalysisDetail {
  const AnalysisDetail({
    required this.analysis,
    required this.recommendations,
    required this.compatibilityChecks,
  });

  factory AnalysisDetail.fromJson(Map<String, dynamic> j) => AnalysisDetail(
        analysis: RoomAnalysis.fromJson(j['analysis'] as Map<String, dynamic>),
        recommendations: j['recommendations'] == null
            ? null
            : Recommendations.fromJson(j['recommendations'] as Map<String, dynamic>),
        compatibilityChecks: (j['compatibility_checks'] as List)
            .map((e) => CompatibilityResult.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  final RoomAnalysis analysis;
  final Recommendations? recommendations;
  final List<CompatibilityResult> compatibilityChecks;
}
