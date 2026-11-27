/// Models for the Recommendations Module (UD2).
library;

double _d(Object? v) => (v as num).toDouble();
double? _dn(Object? v) => v == null ? null : (v as num).toDouble();

enum HarmonyRule { complementary, analogous, neutral }

/// A user-facing message as a translation code + parameters.
/// Turned into text by `AppLocalizations.message()` in lib/l10n/message_text.dart.
class Message {
  const Message(this.code, this.params);

  factory Message.fromJson(Object? j) {
    // Tolerate an old plain-string payload.
    if (j is String) return Message('legacy.text', {'text': j});
    final m = j as Map<String, dynamic>;
    return Message(m['code'] as String, (m['params'] as Map?)?.cast<String, dynamic>() ?? const {});
  }

  final String code;
  final Map<String, dynamic> params;
}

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
      ArrangementSuggestion(scenario: j['scenario'] as String, message: Message.fromJson(j['message']));

  /// "empty" or "furnished".
  final String scenario;
  final Message message;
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
        message: Message.fromJson(j['message']),
      );

  final String furnitureType;

  /// Size key such as "sofa_2_seater", translated in the app.
  final String? sizeLabel;
  final double? maxLengthM;
  final double? maxWidthM;
  final bool fits;
  final Message message;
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

class LayoutItem {
  const LayoutItem({
    required this.furnitureType,
    required this.xM,
    required this.yM,
    required this.widthM,
    required this.depthM,
    required this.suggested,
    this.colourHex,
    this.photoId,
    this.photoXM,
    this.photoYM,
  });

  Map<String, dynamic> toJson() => {
        'furniture_type': furnitureType,
        'x_m': double.parse(xM.toStringAsFixed(3)),
        'y_m': double.parse(yM.toStringAsFixed(3)),
        'width_m': double.parse(widthM.toStringAsFixed(3)),
        'depth_m': double.parse(depthM.toStringAsFixed(3)),
        'status': suggested ? 'suggested' : 'existing',
        if (colourHex != null) 'colour_hex': colourHex,
        if (photoId != null) 'photo_id': photoId,
        if (photoXM != null) 'photo_x_m': photoXM,
        if (photoYM != null) 'photo_y_m': photoYM,
      };

  LayoutItem copyWith({double? xM, double? yM, double? widthM, double? depthM}) => LayoutItem(
        furnitureType: furnitureType,
        xM: xM ?? this.xM,
        yM: yM ?? this.yM,
        widthM: widthM ?? this.widthM,
        depthM: depthM ?? this.depthM,
        suggested: suggested,
        colourHex: colourHex,
        photoId: photoId,
        photoXM: photoXM,
        photoYM: photoYM,
      );

  /// A separate method because null ("back to the default colour") is a real value.
  LayoutItem withColour(String? hex) => LayoutItem(
        furnitureType: furnitureType,
        xM: xM,
        yM: yM,
        widthM: widthM,
        depthM: depthM,
        suggested: suggested,
        colourHex: hex,
        photoId: photoId,
        photoXM: photoXM,
        photoYM: photoYM,
      );

  factory LayoutItem.fromJson(Map<String, dynamic> j) => LayoutItem(
        furnitureType: j['furniture_type'] as String,
        xM: _d(j['x_m']),
        yM: _d(j['y_m']),
        widthM: _d(j['width_m']),
        depthM: _d(j['depth_m']),
        suggested: j['status'] == 'suggested',
        colourHex: j['colour_hex'] as String?,
        photoId: j['photo_id'] as String?,
        photoXM: (j['photo_x_m'] as num?)?.toDouble(),
        photoYM: (j['photo_y_m'] as num?)?.toDouble(),
      );

  final String furnitureType;

  /// Metres. (0, 0) = far-left corner; x along the wall in the photo, y towards the camera.
  final double xM;
  final double yM;
  final double widthM;
  final double depthM;
  final bool suggested;

  /// The colour the user chose for this piece (#RRGGBB); null = the plan's default colour.
  final String? colourHex;

  /// A piece seen in the room photo: which detected item it is, and where the plan first put
  /// it. The photo view of the plan uses them to tell which pieces were moved. Kept as they are.
  final String? photoId;
  final double? photoXM;
  final double? photoYM;
}

/// What the photo view of the plan did (from the server's X-Staging header).
class StagingCounts {
  const StagingCounts(
      {this.kept = 0, this.moved = 0, this.drawn = 0, this.removed = 0, this.hidden = 0, this.blocked = 0});

  /// "kept=1;moved=0;drawn=3;removed=0;hidden=1;blocked=0"
  factory StagingCounts.parse(String? header) {
    final values = <String, int>{};
    for (final part in (header ?? '').split(';')) {
      final kv = part.split('=');
      if (kv.length == 2) values[kv[0].trim()] = int.tryParse(kv[1].trim()) ?? 0;
    }
    return StagingCounts(
      kept: values['kept'] ?? 0,
      moved: values['moved'] ?? 0,
      drawn: values['drawn'] ?? 0,
      removed: values['removed'] ?? 0,
      hidden: values['hidden'] ?? 0,
      blocked: values['blocked'] ?? 0,
    );
  }

  final int kept, moved, drawn, removed, hidden;

  /// New pieces left out: a real piece in the photo stands where they would go.
  final int blocked;
}

/// A door or window on a wall of the plan.
class LayoutOpening {
  const LayoutOpening({required this.kind, required this.wall, required this.offsetM, required this.widthM});

  factory LayoutOpening.fromJson(Map<String, dynamic> j) => LayoutOpening(
        kind: j['kind'] as String,
        wall: j['wall'] as String,
        offsetM: _d(j['offset_m']),
        widthM: _d(j['width_m']),
      );

  /// "door" or "window".
  final String kind;

  /// "top" (the wall seen in the photo), "right", "bottom" or "left".
  final String wall;

  /// Distance from the wall's first corner (left for top/bottom, top for left/right).
  final double offsetM;
  final double widthM;

  bool get isDoor => kind == 'door';

  LayoutOpening copyWith({String? wall, double? offsetM, double? widthM}) => LayoutOpening(
        kind: kind,
        wall: wall ?? this.wall,
        offsetM: offsetM ?? this.offsetM,
        widthM: widthM ?? this.widthM,
      );

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'wall': wall,
        'offset_m': double.parse(offsetM.toStringAsFixed(3)),
        'width_m': double.parse(widthM.toStringAsFixed(3)),
      };
}

class LayoutPlan {
  const LayoutPlan({
    required this.roomLengthM,
    required this.roomWidthM,
    required this.items,
    this.openings = const [],
  });

  factory LayoutPlan.fromJson(Map<String, dynamic> j) => LayoutPlan(
        roomLengthM: _d(j['room_length_m']),
        roomWidthM: _d(j['room_width_m']),
        items: (j['items'] as List).map((e) => LayoutItem.fromJson(e as Map<String, dynamic>)).toList(),
        openings: ((j['openings'] as List?) ?? const [])
            .map((e) => LayoutOpening.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'room_length_m': roomLengthM,
        'room_width_m': roomWidthM,
        'items': [for (final i in items) i.toJson()],
        'openings': [for (final o in openings) o.toJson()],
      };

  /// Same room and openings, other pieces.
  LayoutPlan withItems(List<LayoutItem> newItems) =>
      LayoutPlan(roomLengthM: roomLengthM, roomWidthM: roomWidthM, items: newItems, openings: openings);

  /// Same room and pieces, other doors and windows.
  LayoutPlan withOpenings(List<LayoutOpening> newOpenings) =>
      LayoutPlan(roomLengthM: roomLengthM, roomWidthM: roomWidthM, items: items, openings: newOpenings);

  final double roomLengthM;
  final double roomWidthM;
  final List<LayoutItem> items;

  /// Doors and windows seen in the photo or added by the user. Empty = none are drawn.
  final List<LayoutOpening> openings;
}

class Recommendations {
  const Recommendations({
    required this.analysisId,
    required this.roomLengthM,
    required this.roomWidthM,
    required this.dimensionsEstimated,
    required this.spaceSummary,
    required this.colourRecommendations,
    required this.arrangementSuggestions,
    required this.sizeSuggestions,
    required this.layout,
    this.layoutEdited = false,
  });

  Recommendations withLayout(LayoutPlan plan, {required bool edited, SpaceSummary? summary}) => Recommendations(
        analysisId: analysisId,
        roomLengthM: roomLengthM,
        roomWidthM: roomWidthM,
        dimensionsEstimated: dimensionsEstimated,
        spaceSummary: summary ?? spaceSummary,
        colourRecommendations: colourRecommendations,
        arrangementSuggestions: arrangementSuggestions,
        sizeSuggestions: sizeSuggestions,
        layout: plan,
        layoutEdited: edited,
      );

  factory Recommendations.fromJson(Map<String, dynamic> j) => Recommendations(
        analysisId: j['analysis_id'] as String,
        roomLengthM: _d(j['room_length_m']),
        roomWidthM: _d(j['room_width_m']),
        dimensionsEstimated: j['dimensions_estimated'] as bool? ?? false,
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
        layout: j['layout'] == null ? null : LayoutPlan.fromJson(j['layout'] as Map<String, dynamic>),
        layoutEdited: j['layout_edited'] as bool? ?? false,
      );

  final String analysisId;
  final double roomLengthM;
  final double roomWidthM;

  /// True when the size was estimated from the photo instead of typed by the user.
  final bool dimensionsEstimated;
  final SpaceSummary spaceSummary;
  final List<ColourRecommendation> colourRecommendations;
  final List<ArrangementSuggestion> arrangementSuggestions;
  final List<SizeSuggestion> sizeSuggestions;

  /// Null for records saved before layout plans existed.
  final LayoutPlan? layout;

  /// True when the user moved pieces by hand (regenerating replaces their edits).
  final bool layoutEdited;
}
