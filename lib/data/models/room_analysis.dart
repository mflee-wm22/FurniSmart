/// Models for the Room Analysis Module (UD1).
/// Field names mirror backend/app/schemas.py exactly.
library;

double _d(Object? v) => (v as num).toDouble();

class DominantColour {
  const DominantColour({
    required this.hexCode,
    required this.proportionPct,
    required this.hue,
    required this.saturationPct,
    required this.valuePct,
  });

  factory DominantColour.fromJson(Map<String, dynamic> j) => DominantColour(
        hexCode: j['hex_code'] as String,
        proportionPct: _d(j['proportion_pct']),
        hue: _d(j['hue']),
        saturationPct: _d(j['saturation_pct']),
        valuePct: _d(j['value_pct']),
      );

  final String hexCode;
  final double proportionPct;
  final double hue;
  final double saturationPct;
  final double valuePct;
}

class DetectedFurniture {
  const DetectedFurniture({
    required this.className,
    required this.bboxX,
    required this.bboxY,
    required this.bboxWidth,
    required this.bboxHeight,
    required this.confidenceScore,
  });

  factory DetectedFurniture.fromJson(Map<String, dynamic> j) => DetectedFurniture(
        className: j['class_name'] as String,
        bboxX: _d(j['bbox_x']),
        bboxY: _d(j['bbox_y']),
        bboxWidth: _d(j['bbox_width']),
        bboxHeight: _d(j['bbox_height']),
        confidenceScore: _d(j['confidence_score']),
      );

  final String className;

  /// Bounding box in pixels of the original image (top-left origin).
  final double bboxX;
  final double bboxY;
  final double bboxWidth;
  final double bboxHeight;
  final double confidenceScore;
}

class RoomAnalysis {
  const RoomAnalysis({
    required this.id,
    required this.title,
    required this.imageUrl,
    required this.imageWidth,
    required this.imageHeight,
    required this.isEmptyRoom,
    required this.isSaved,
    required this.dominantColours,
    required this.detectedFurniture,
    required this.createdAt,
  });

  factory RoomAnalysis.fromJson(Map<String, dynamic> j) => RoomAnalysis(
        id: j['id'] as String,
        title: j['title'] as String,
        imageUrl: j['image_url'] as String,
        imageWidth: j['image_width'] as int,
        imageHeight: j['image_height'] as int,
        isEmptyRoom: j['is_empty_room'] as bool,
        isSaved: j['is_saved'] as bool,
        dominantColours: (j['dominant_colours'] as List)
            .map((e) => DominantColour.fromJson(e as Map<String, dynamic>))
            .toList(),
        detectedFurniture: (j['detected_furniture'] as List)
            .map((e) => DetectedFurniture.fromJson(e as Map<String, dynamic>))
            .toList(),
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
      );

  final String id;
  final String title;
  final String imageUrl;
  final int imageWidth;
  final int imageHeight;
  final bool isEmptyRoom;
  final bool isSaved;
  final List<DominantColour> dominantColours;
  final List<DetectedFurniture> detectedFurniture;
  final DateTime createdAt;
}
