import 'recommendations.dart';

/// How the 3D view colours a piece the plan gives no colour of its own (v1.29, from
/// GET /v1/rooms/{id}/piece-colours), so the 2D plan and the report show every piece in the same
/// colour as the 3D view (backend room_scene.piece_colour):
///   the plan's colour (a colour set or the user's pick)
///   > the photo piece's own colour in the photo
///   > for a new piece, the chosen style's colour for its type
///   > the type's default colour.
class PieceColours {
  const PieceColours({this.photo = const {}, this.style = const {}, this.defaults = const {}, this.fallback = '#A0A0A0'});

  factory PieceColours.fromJson(Map<String, dynamic> j) => PieceColours(
        photo: Map<String, String>.from(j['photo'] as Map? ?? const {}),
        style: Map<String, String>.from(j['style'] as Map? ?? const {}),
        defaults: Map<String, String>.from(j['defaults'] as Map? ?? const {}),
        fallback: j['fallback'] as String? ?? '#A0A0A0',
      );

  /// Detected furniture id -> its colour in the photo.
  final Map<String, String> photo;

  /// Furniture type -> the chosen style's colour (for new pieces).
  final Map<String, String> style;

  /// Furniture type -> its default colour.
  final Map<String, String> defaults;
  final String fallback;

  /// The piece's colour, as in the 3D view.
  String of(LayoutItem item) =>
      item.colourHex?.toUpperCase() ??
      (item.photoId == null ? null : photo[item.photoId]) ??
      (item.suggested ? style[item.furnitureType] : null) ??
      defaults[item.furnitureType] ??
      fallback;

  /// True when the piece shows its own colour from the photo.
  bool fromPhoto(LayoutItem item) => item.colourHex == null && item.photoId != null && photo.containsKey(item.photoId);
}
