/// Models for the Recommendations Module (UD2).
library;

double _d(Object? v) => (v as num).toDouble();
double? _dn(Object? v) => v == null ? null : (v as num).toDouble();

enum HarmonyRule { complementary, analogous, neutral }

class ColourRecommendation {
  const ColourRecommendation({
    required this.ruleType,
    required this.recommendedHex,
    required this.sourceHex,
    required this.harmonyScore,
  });

  factory ColourRecommendation.fromJson(Map<String, dynamic> j) => ColourRecommendation(
        ruleType: HarmonyRule.values.byName(j['rule_type'] as String),
        recommendedHex: j['recommended_hex'] as String,
        sourceHex: j['source_hex'] as String,
        harmonyScore: _d(j['harmony_score']),
      );

  final HarmonyRule ruleType;
  final String recommendedHex;
  final String sourceHex;
  final double harmonyScore;
}

class ArrangementSuggestion {
  const ArrangementSuggestion({required this.scenario, required this.message});

  factory ArrangementSuggestion.fromJson(Map<String, dynamic> j) =>
      ArrangementSuggestion(scenario: j['scenario'] as String, message: j['message'] as String);

  /// "empty" or "furnished".
  final String scenario;
  final String message;
}

class SizeSuggestion {
  const SizeSuggestion({
    required this.furnitureType,
    required this.sizeLabel,
    required this.maxLengthM,
    required this.maxWidthM,
    required this.fits,
    required this.message,
  });

  factory SizeSuggestion.fromJson(Map<String, dynamic> j) => SizeSuggestion(
        furnitureType: j['furniture_type'] as String,
        sizeLabel: j['size_label'] as String?,
        maxLengthM: _dn(j['max_length_m']),
        maxWidthM: _dn(j['max_width_m']),
        fits: j['fits'] as bool,
        message: j['message'] as String,
      );

  final String furnitureType;
  final String? sizeLabel;
  final double? maxLengthM;
  final double? maxWidthM;
  final bool fits;
  final String message;
}

class SpaceSummary {
  const SpaceSummary({
    required this.roomAreaM2,
    required this.occupiedAreaM2,
    required this.remainingAreaM2,
    required this.occupancyPct,
    required this.highOccupancy,
  });

  factory SpaceSummary.fromJson(Map<String, dynamic> j) => SpaceSummary(
        roomAreaM2: _d(j['room_area_m2']),
        occupiedAreaM2: _d(j['occupied_area_m2']),
        remainingAreaM2: _d(j['remaining_area_m2']),
        occupancyPct: _d(j['occupancy_pct']),
        highOccupancy: j['high_occupancy'] as bool,
      );

  final double roomAreaM2;
  final double occupiedAreaM2;
  final double remainingAreaM2;
  final double occupancyPct;
  final bool highOccupancy;
}

class Recommendations {
  const Recommendations({
    required this.analysisId,
    required this.roomLengthM,
    required this.roomWidthM,
    required this.spaceSummary,
    required this.colourRecommendations,
    required this.arrangementSuggestions,
    required this.sizeSuggestions,
  });

  factory Recommendations.fromJson(Map<String, dynamic> j) => Recommendations(
        analysisId: j['analysis_id'] as String,
        roomLengthM: _d(j['room_length_m']),
        roomWidthM: _d(j['room_width_m']),
        spaceSummary: SpaceSummary.fromJson(j['space_summary'] as Map<String, dynamic>),
        colourRecommendations: (j['colour_recommendations'] as List)
            .map((e) => ColourRecommendation.fromJson(e as Map<String, dynamic>))
            .toList(),
        arrangementSuggestions: (j['arrangement_suggestions'] as List)
            .map((e) => ArrangementSuggestion.fromJson(e as Map<String, dynamic>))
            .toList(),
        sizeSuggestions: (j['size_suggestions'] as List)
            .map((e) => SizeSuggestion.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  final String analysisId;
  final double roomLengthM;
  final double roomWidthM;
  final SpaceSummary spaceSummary;
  final List<ColourRecommendation> colourRecommendations;
  final List<ArrangementSuggestion> arrangementSuggestions;
  final List<SizeSuggestion> sizeSuggestions;
}
