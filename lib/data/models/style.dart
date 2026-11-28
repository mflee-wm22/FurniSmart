/// Models for style presets (MUJI, Nordic, Modern, Industrial, Cream).
library;

import 'room_analysis.dart';

/// 'room' (v1.29): the colour-harmony advice for this room, worked out from its wall and floor and
/// used like a style. It has no match score.
const roomStyle = 'room';
const styleKeys = [roomStyle, 'muji', 'nordic', 'modern', 'industrial', 'cream'];

class StyleMatch {
  const StyleMatch({required this.style, required this.score});

  factory StyleMatch.fromJson(Map<String, dynamic> j) =>
      StyleMatch(style: j['style'] as String, score: (j['score'] as num).toDouble());

  final String style;

  /// 0-100: how close the room's current colours already are to this style.
  final double score;
}

class StyleOverview {
  const StyleOverview({required this.matches, required this.wallColour, required this.floorColour});

  factory StyleOverview.fromJson(Map<String, dynamic> j) => StyleOverview(
        matches: (j['matches'] as List).map((e) => StyleMatch.fromJson(e as Map<String, dynamic>)).toList(),
        wallColour: _colour(j['wall_colour']),
        floorColour: _colour(j['floor_colour']),
      );

  final List<StyleMatch> matches;
  final DominantColour? wallColour;
  final DominantColour? floorColour;
}

class StylePick {
  const StylePick({required this.furnitureType, required this.hexCode, required this.score});

  factory StylePick.fromJson(Map<String, dynamic> j) => StylePick(
        furnitureType: j['furniture_type'] as String,
        hexCode: j['hex_code'] as String,
        score: (j['score'] as num).toDouble(),
      );

  final String furnitureType;
  final String hexCode;
  final double score;
}

class StyleRecommendation {
  const StyleRecommendation({required this.style, required this.palette, required this.picks});

  factory StyleRecommendation.fromJson(Map<String, dynamic> j) => StyleRecommendation(
        style: j['style'] as String,
        palette: (j['palette'] as List).cast<String>(),
        picks: (j['picks'] as List).map((e) => StylePick.fromJson(e as Map<String, dynamic>)).toList(),
      );

  final String style;
  final List<String> palette;
  final List<StylePick> picks;
}

DominantColour? _colour(Object? v) => v == null ? null : DominantColour.fromJson(v as Map<String, dynamic>);
