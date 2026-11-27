/// Models for the Room Analysis Module (UD1).
/// Field names mirror backend/app/schemas.py exactly.
library;

import '../furniture_types.dart';
import 'colour_sets.dart';
import 'recommendations.dart';

double _d(Object? v) => (v as num).toDouble();

DominantColour? _colourOrNull(Object? v) =>
    v == null ? null : DominantColour.fromJson(v as Map<String, dynamic>);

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
    required this.id,
    required this.className,
    required this.bboxX,
    required this.bboxY,
    required this.bboxWidth,
    required this.bboxHeight,
    required this.confidenceScore,
    required this.recolorable,
    this.userAdded = false,
    this.confirmed = false,
    this.altClassName,
    this.needsCheck = false,
  });

  /// The user said "yes, that is right": no longer shown as unsure.
  DetectedFurniture asConfirmed() => DetectedFurniture(
        id: id,
        className: className,
        bboxX: bboxX,
        bboxY: bboxY,
        bboxWidth: bboxWidth,
        bboxHeight: bboxHeight,
        confidenceScore: confidenceScore,
        recolorable: recolorable,
        userAdded: userAdded,
        confirmed: true,
        altClassName: altClassName,
      );

  DetectedFurniture withClass(String name, {required bool recolorable}) => DetectedFurniture(
        id: id,
        className: name,
        bboxX: bboxX,
        bboxY: bboxY,
        bboxWidth: bboxWidth,
        bboxHeight: bboxHeight,
        confidenceScore: confidenceScore,
        recolorable: recolorable,
        userAdded: userAdded,
        confirmed: true,
        altClassName: altClassName,
      );

  factory DetectedFurniture.fromJson(Map<String, dynamic> j) => DetectedFurniture(
        id: j['id'] as String,
        className: j['class_name'] as String,
        bboxX: _d(j['bbox_x']),
        bboxY: _d(j['bbox_y']),
        bboxWidth: _d(j['bbox_width']),
        bboxHeight: _d(j['bbox_height']),
        confidenceScore: _d(j['confidence_score']),
        recolorable: j['recolorable'] as bool? ?? false,
        userAdded: j['user_added'] as bool? ?? false,
        confirmed: j['confirmed'] as bool? ?? false,
        altClassName: j['alt_class_name'] as String?,
        needsCheck: j['needs_check'] as bool? ?? false,
      );

  final String id;
  final String className;

  /// True for items the user drew by hand because the detector missed them.
  final bool userAdded;

  /// The user checked this item and said it is right.
  final bool confirmed;

  /// The detector's second choice for the same box (e.g. "sofa" for an "armchair").
  final String? altClassName;

  /// The app is not sure about this item and asks the user to check it
  /// (low confidence, or the second choice is nearly as likely). Decided by the server.
  final bool needsCheck;

  /// Bounding box in pixels of the original image (top-left origin).
  final double bboxX;
  final double bboxY;
  final double bboxWidth;
  final double bboxHeight;
  final double confidenceScore;

  /// True if the colour preview can repaint this item.
  final bool recolorable;
}

/// A 2D plan the user kept, to compare with the current one or another saved one.
class SavedPlan {
  const SavedPlan({required this.name, required this.plan, required this.savedAt});

  factory SavedPlan.fromJson(Map<String, dynamic> j) => SavedPlan(
        name: j['name'] as String,
        plan: LayoutPlan.fromJson(j['layout'] as Map<String, dynamic>),
        savedAt: DateTime.parse(j['saved_at'] as String).toLocal(),
      );

  final String name;
  final LayoutPlan plan;
  final DateTime savedAt;

  Map<String, dynamic> toJson() =>
      {'name': name, 'layout': plan.toJson(), 'saved_at': savedAt.toUtc().toIso8601String()};
}

/// An extra photo of one other wall of the room.
class RoomPhoto {
  const RoomPhoto({required this.wall, required this.imageUrl, required this.detected});

  factory RoomPhoto.fromJson(Map<String, dynamic> j) => RoomPhoto(
        wall: j['wall'] as String,
        imageUrl: j['image_url'] as String? ?? '',
        detected: (j['detected_furniture'] as List? ?? const []).cast<String>(),
      );

  /// left | right | bottom (the wall behind the person taking the main photo).
  final String wall;
  final String imageUrl;

  /// Class names seen in it (doors and windows included).
  final List<String> detected;
}

/// How the backend corrected the colours for the room's lighting (white balance).
class LightingFix {
  const LightingFix({required this.manual, required this.warm});

  factory LightingFix.fromJson(Map<String, dynamic> j) =>
      LightingFix(manual: j['method'] == 'manual', warm: j['warm'] as bool? ?? false);

  /// The user tapped a white spot (else automatic).
  final bool manual;

  /// The light was yellow.
  final bool warm;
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
    required this.wallColour,
    required this.floorColour,
    required this.detectedFurniture,
    required this.createdAt,
    this.selectedStyle,
    this.roomType = 'other',
    this.roomTypeChosen = false,
    this.recommendationsStale = false,
    this.lightingFix,
    this.extraPhotos = const [],
    this.savedPlans = const [],
    this.colourSets = const ColourSets(),
    this.photoWarning,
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
        wallColour: _colourOrNull(j['wall_colour']),
        floorColour: _colourOrNull(j['floor_colour']),
        detectedFurniture: (j['detected_furniture'] as List)
            .map((e) => DetectedFurniture.fromJson(e as Map<String, dynamic>))
            .toList(),
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
        selectedStyle: j['selected_style'] as String?,
        roomType: j['room_type'] as String? ?? 'other',
        roomTypeChosen: j['room_type_chosen'] as bool? ?? false,
        recommendationsStale: j['recommendations_stale'] as bool? ?? false,
        lightingFix: j['lighting_fix'] == null ? null : LightingFix.fromJson(j['lighting_fix'] as Map<String, dynamic>),
        extraPhotos: [
          for (final p in j['extra_photos'] as List? ?? const []) RoomPhoto.fromJson(p as Map<String, dynamic>),
        ],
        savedPlans: [
          for (final p in j['saved_plans'] as List? ?? const []) SavedPlan.fromJson(p as Map<String, dynamic>),
        ],
        colourSets: ColourSets.fromJson(j['colour_sets']),
        photoWarning: j['photo_warning'] as String?,
      );

  /// Only in the answer to adding a wall photo: 'different_room' when it may be another room.
  final String? photoWarning;

  /// 2D plans the user kept to compare (at most 3).
  final List<SavedPlan> savedPlans;

  /// Named furniture colour sets of this room (at most 3) and the one in use (v1.25).
  final ColourSets colourSets;

  /// Optional photos of the other walls (left, right, bottom); empty for a one-photo room.
  final List<RoomPhoto> extraPhotos;

  RoomPhoto? photoOf(String wall) => extraPhotos.where((p) => p.wall == wall).firstOrNull;

  /// Only in the answer to "analyse": how the colours were corrected for the lighting.
  /// Not stored, so a room opened from History has null here.
  final LightingFix? lightingFix;

  final String id;
  final String title;
  final String imageUrl;
  final int imageWidth;
  final int imageHeight;
  final bool isEmptyRoom;
  final bool isSaved;
  final List<DominantColour> dominantColours;

  /// Null when too little wall/floor is visible (or for records before v1.1).
  final DominantColour? wallColour;
  final DominantColour? floorColour;
  final List<DetectedFurniture> detectedFurniture;
  final DateTime createdAt;

  /// The style the user picked in the Style tab (kept with the analysis).
  final String? selectedStyle;

  /// living_room | bedroom | study | dining_room | kitchen | other. The user's choice when
  /// [roomTypeChosen], otherwise the server's guess from the furniture.
  final String roomType;
  final bool roomTypeChosen;

  /// True when furniture was added, changed or removed after the recommendations were made.
  final bool recommendationsStale;

  RoomAnalysis copyWith({
    String? title,
    bool? isSaved,
    List<DetectedFurniture>? detectedFurniture,
    bool? recommendationsStale,
  }) =>
      _copy(
        title: title,
        isSaved: isSaved,
        detectedFurniture: detectedFurniture,
        recommendationsStale: recommendationsStale,
        selectedStyle: selectedStyle,
      );

  RoomAnalysis withExtraPhotos(List<RoomPhoto> photos) => _copy(selectedStyle: selectedStyle, extraPhotos: photos);

  RoomAnalysis withSavedPlans(List<SavedPlan> plans) => _copy(selectedStyle: selectedStyle, savedPlans: plans);

  RoomAnalysis withColourSets(ColourSets sets) => _copy(selectedStyle: selectedStyle, colourSets: sets);

  /// Separate from copyWith because `null` is a valid value ("no style").
  RoomAnalysis withStyle(String? style) => _copy(selectedStyle: style);

  RoomAnalysis withRoomType(String type, {required bool chosen}) =>
      _copy(selectedStyle: selectedStyle, roomType: type, roomTypeChosen: chosen);

  RoomAnalysis _copy({
    String? title,
    bool? isSaved,
    List<DetectedFurniture>? detectedFurniture,
    bool? recommendationsStale,
    required String? selectedStyle,
    String? roomType,
    bool? roomTypeChosen,
    List<RoomPhoto>? extraPhotos,
    List<SavedPlan>? savedPlans,
    ColourSets? colourSets,
  }) {
    final furniture = detectedFurniture ?? this.detectedFurniture;
    return RoomAnalysis(
      id: id,
      title: title ?? this.title,
      imageUrl: imageUrl,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      // Doors and windows are not furniture.
      isEmptyRoom: detectedFurniture == null ? isEmptyRoom : furniture.every((f) => openingTypes.contains(f.className)),
      isSaved: isSaved ?? this.isSaved,
      dominantColours: dominantColours,
      wallColour: wallColour,
      floorColour: floorColour,
      detectedFurniture: furniture,
      createdAt: createdAt,
      selectedStyle: selectedStyle,
      roomType: roomType ?? this.roomType,
      roomTypeChosen: roomTypeChosen ?? this.roomTypeChosen,
      recommendationsStale: recommendationsStale ?? this.recommendationsStale,
      extraPhotos: extraPhotos ?? this.extraPhotos,
      savedPlans: savedPlans ?? this.savedPlans,
      colourSets: colourSets ?? this.colourSets,
    );
  }
}
