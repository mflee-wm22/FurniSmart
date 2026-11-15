/// Model for the Compatibility Check Module (UD3).
library;

import 'room_analysis.dart';

/// One colour of a product, with how well it matches the room.
class ProductColourScore {
  const ProductColourScore({
    required this.hexCode,
    required this.proportionPct,
    required this.scorePct,
    required this.matchedRoomHex,
    this.reason,
    this.against,
  });

  factory ProductColourScore.fromJson(Map<String, dynamic> j) => ProductColourScore(
        hexCode: j['hex_code'] as String,
        proportionPct: (j['proportion_pct'] as num).toDouble(),
        scorePct: (j['score_pct'] as num).toDouble(),
        matchedRoomHex: j['matched_room_hex'] as String,
        reason: j['reason'] as String?,
        against: j['against'] as String?,
      );

  final String hexCode;
  final double proportionPct;
  final double scorePct;
  final String matchedRoomHex;

  /// Why it scored so: close | neutral | analogous | complementary | neutral_room | clash
  /// (null on checks made before v1.7).
  final String? reason;

  /// Which room colour the reason is about: wall | floor | room.
  final String? against;
}

/// The room as a whole before and after the product is added.
class RoomEffect {
  const RoomEffect({
    required this.harmonyBefore,
    required this.harmonyAfter,
    required this.mainColoursBefore,
    required this.mainColoursAfter,
  });

  factory RoomEffect.fromJson(Map<String, dynamic> j) => RoomEffect(
        harmonyBefore: (j['harmony_before'] as num).toDouble(),
        harmonyAfter: (j['harmony_after'] as num).toDouble(),
        mainColoursBefore: j['main_colours_before'] as int,
        mainColoursAfter: j['main_colours_after'] as int,
      );

  final double harmonyBefore;
  final double harmonyAfter;
  final int mainColoursBefore;
  final int mainColoursAfter;
}

class CompatibilityResult {
  const CompatibilityResult({
    required this.id,
    required this.analysisId,
    required this.productImageUrl,
    required this.productColour,
    this.productColours = const [],
    this.roomEffect,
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
        productColours: [
          for (final c in (j['product_colours'] as List<dynamic>? ?? const []))
            ProductColourScore.fromJson(c as Map<String, dynamic>),
        ],
        roomEffect: j['room_effect'] == null ? null : RoomEffect.fromJson(j['room_effect'] as Map<String, dynamic>),
        matchedRoomHex: j['matched_room_hex'] as String,
        compatibilityScorePct: (j['compatibility_score_pct'] as num).toDouble(),
        hasColourClash: j['has_colour_clash'] as bool,
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
      );

  final String id;
  final String analysisId;
  final String productImageUrl;
  final DominantColour productColour;

  /// Every colour found in the product (empty on checks made before v1.6).
  final List<ProductColourScore> productColours;

  /// Null on checks made before v1.7.
  final RoomEffect? roomEffect;
  final String matchedRoomHex;
  final double compatibilityScorePct;
  final bool hasColourClash;
  final DateTime createdAt;
}
