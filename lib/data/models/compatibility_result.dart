/// Model for the Compatibility Check Module (UD3).
library;

import 'room_analysis.dart';

class CompatibilityResult {
  const CompatibilityResult({
    required this.id,
    required this.analysisId,
    required this.productImageUrl,
    required this.productColour,
    required this.matchedRoomHex,
    required this.compatibilityScorePct,
    required this.hasColourClash,
    required this.createdAt,
  });

  factory CompatibilityResult.fromJson(Map<String, dynamic> j) => CompatibilityResult(
        id: j['id'] as String,
        analysisId: j['analysis_id'] as String,
        productImageUrl: j['product_image_url'] as String,
        productColour: DominantColour.fromJson(j['product_colour'] as Map<String, dynamic>),
        matchedRoomHex: j['matched_room_hex'] as String,
        compatibilityScorePct: (j['compatibility_score_pct'] as num).toDouble(),
        hasColourClash: j['has_colour_clash'] as bool,
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
      );

  final String id;
  final String analysisId;
  final String productImageUrl;
  final DominantColour productColour;
  final String matchedRoomHex;
  final double compatibilityScorePct;
  final bool hasColourClash;
  final DateTime createdAt;
}
