import 'recommendations.dart';

/// A named set of furniture colours for one room (v1.24): up to [ColourSets.max] per room, so the
/// user can keep e.g. "MUJI light" and "Nordic blue" and switch between them. Using one puts its
/// colours into the plan, which the 2D plan, the 3D view and the photo then show. Since v1.25 the
/// sets are kept with the room on the server (room_analyses.colour_sets), so every phone the user
/// signs in on has them.
class ColourScheme {
  const ColourScheme({
    required this.id,
    required this.name,
    required this.style,
    required this.colours,
    this.byType = const {},
    this.styleColours = const {},
  });

  factory ColourScheme.fromJson(Map<String, dynamic> j) => ColourScheme(
        id: j['id'] as String,
        name: j['name'] as String,
        style: j['style'] as String,
        colours: Map<String, String>.from(j['colours'] as Map? ?? const {}),
        byType: Map<String, String>.from(j['by_type'] as Map? ?? const {}),
        styleColours: Map<String, String>.from(j['style_colours'] as Map? ?? const {}),
      );

  final String id;
  final String name;

  /// The style it was made in (muji, nordic, ...).
  final String style;

  /// Detected furniture id -> #RRGGBB (a piece not in here keeps its own colour from the photo).
  final Map<String, String> colours;

  /// Furniture type -> #RRGGBB, for plans from before v1.20 whose pieces do not say which
  /// detection they are.
  final Map<String, String> byType;

  /// Furniture type -> the style's first colour, for the plan's new (suggested) pieces.
  final Map<String, String> styleColours;

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'style': style, 'colours': colours, 'by_type': byType, 'style_colours': styleColours};

  ColourScheme renamed(String name) => ColourScheme(
      id: id, name: name, style: style, colours: colours, byType: byType, styleColours: styleColours);

  /// [plan] with this set's colours: pieces from the photo get their colour (or lose it when kept
  /// as in the photo), new pieces get the style's colour for their type.
  LayoutPlan applyTo(LayoutPlan plan, Set<String> photoIds) => plan.withItems([
        for (final p in plan.items)
          if (p.photoId != null && photoIds.contains(p.photoId))
            p.withColour(colours[p.photoId])
          else if (p.photoId == null && !p.suggested && byType.containsKey(p.furnitureType))
            p.withColour(byType[p.furnitureType])
          else if (p.suggested && styleColours.containsKey(p.furnitureType))
            p.withColour(styleColours[p.furnitureType])
          else
            p,
      ]);
}

/// A room's colour sets and which one is in use.
class ColourSets {
  const ColourSets({this.sets = const [], this.active});

  factory ColourSets.fromJson(Object? j) {
    if (j is! Map) return const ColourSets();
    try {
      return ColourSets(
        sets: [for (final s in j['sets'] as List? ?? const []) ColourScheme.fromJson(Map<String, dynamic>.from(s as Map))],
        active: j['active'] as String?,
      );
    } catch (_) {
      return const ColourSets();
    }
  }

  static const max = 3;

  final List<ColourScheme> sets;

  /// Id of the set in use (its colours are in the plan); null = none.
  final String? active;

  ColourScheme? get activeSet => sets.where((s) => s.id == active).firstOrNull;

  Map<String, dynamic> toJson() => {'sets': [for (final s in sets.take(max)) s.toJson()], 'active': active};
}
