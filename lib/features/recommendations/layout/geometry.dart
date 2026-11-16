/// Shared plan geometry for walls, doors and windows (metres).
///
/// Coordinates: (0, 0) is the far-left corner; x runs along the top wall (the
/// wall seen in the photo), y runs towards the camera. Mirrors the backend's
/// `door_swing` in backend/app/ai/space_planning.py.
library;

import 'dart:math' as math;

import '../../../data/models/recommendations.dart';
import 'piece_catalog.dart';

enum Wall {
  top,
  right,
  bottom,
  left;

  static Wall parse(String name) => Wall.values.firstWhere((w) => w.name == name, orElse: () => Wall.top);

  /// Walls run along x (top, bottom) or along y (left, right).
  bool get alongX => this == top || this == bottom;

  /// The wall that faces this one.
  Wall get opposite => switch (this) {
        top => bottom,
        bottom => top,
        left => right,
        right => left,
      };

  /// The next wall, clockwise.
  Wall get next => Wall.values[(index + 1) % Wall.values.length];
}

/// An axis-aligned rectangle in plan coordinates.
class Box {
  const Box(this.x, this.y, this.w, this.d);

  final double x, y, w, d;

  double get x2 => x + w;
  double get y2 => y + d;
  double get cx => x + w / 2;
  double get cy => y + d / 2;
  double get area => w * d;

  Box moved({double? x, double? y}) => Box(x ?? this.x, y ?? this.y, w, d);

  /// Overlap area with another box.
  double overlapArea(Box o) {
    final ow = (x2 < o.x2 ? x2 : o.x2) - (x > o.x ? x : o.x);
    final oh = (y2 < o.y2 ? y2 : o.y2) - (y > o.y ? y : o.y);
    return (ow > 0 && oh > 0) ? ow * oh : 0;
  }

  /// Shortest distance between the edges of two boxes (0 if they touch or overlap).
  double gapTo(Box o) {
    final dx = (x > o.x ? x : o.x) - (x2 < o.x2 ? x2 : o.x2);
    final dy = (y > o.y ? y : o.y) - (y2 < o.y2 ? y2 : o.y2);
    final px = dx > 0 ? dx : 0.0, py = dy > 0 ? dy : 0.0;
    return math.sqrt(px * px + py * py);
  }

  /// True if the boxes overlap, treating boxes closer than [gap] as overlapping.
  bool overlaps(Box o, {double gap = 0}) =>
      !(x2 + gap <= o.x || o.x2 + gap <= x || y2 + gap <= o.y || o.y2 + gap <= y);

  static Box of(LayoutItem i) => Box(i.xM, i.yM, i.widthM, i.depthM);
}

double wallLength(Wall wall, double roomLength, double roomWidth) => wall.alongX ? roomLength : roomWidth;

/// The wall piece [i] turns its back to (sofa back, bed headboard, wardrobe back).
///
/// * A chair faces the desk or dining table it stands at.
/// * A sofa or armchair faces the TV when there is one in the room.
/// * Anything else backs onto the nearest wall. A piece that is longer one way than the
///   other (a sofa, a bed) can only back onto a wall along its long side as the catalogue
///   defines it, so turning it with "Rotate" turns its symbol too.
Wall pieceBack(List<LayoutItem> items, int i, double roomLength, double roomWidth) {
  final item = items[i];
  final b = Box.of(item);
  Wall awayFrom(Box o) {
    final dx = o.cx - b.cx, dy = o.cy - b.cy;
    return dx.abs() > dy.abs() ? (dx > 0 ? Wall.left : Wall.right) : (dy > 0 ? Wall.top : Wall.bottom);
  }

  LayoutItem? nearest(Set<String> types, double within) {
    LayoutItem? best;
    var bestGap = within;
    for (final o in items) {
      if (identical(o, item) || !types.contains(o.furnitureType)) continue;
      final gap = b.gapTo(Box.of(o));
      if (gap <= bestGap) {
        best = o;
        bestGap = gap;
      }
    }
    return best;
  }

  if (item.furnitureType == 'chair') {
    final table = nearest({'desk', 'dining table'}, 0.6);
    if (table != null) return awayFrom(Box.of(table));
  }
  if (item.furnitureType == 'sofa' || item.furnitureType == 'armchair') {
    final tv = nearest({'tv stand'}, double.infinity);
    if (tv != null) {
      final away = awayFrom(Box.of(tv));
      if (_fitsAlong(item, away)) return away;
    }
  }
  final gaps = <Wall, double>{
    Wall.top: b.y,
    Wall.bottom: roomWidth - b.y2,
    Wall.left: b.x,
    Wall.right: roomLength - b.x2,
  };
  final allowed = Wall.values.where((w) => _fitsAlong(item, w)).toList();
  final pool = allowed.isEmpty ? Wall.values : allowed;
  return pool.reduce((a, c) => gaps[c]! < gaps[a]! ? c : a);
}

/// True if [item]'s long side (as the catalogue defines it: along its back wall) lies along [wall].
bool _fitsAlong(LayoutItem item, Wall wall) {
  final spec = pieceCatalog[item.furnitureType];
  if (spec == null) return true;
  final (along, depth) = spec;
  if ((along - depth).abs() < 0.05 || (item.widthM - item.depthM).abs() < 0.05) return true;
  final longAlongX = item.widthM > item.depthM;
  final catalogueLongAlong = along > depth;
  // The side along the back wall is the catalogue's "along" side.
  final alongIsX = longAlongX == catalogueLongAlong;
  return wall.alongX == alongIsX;
}

/// The floor in front of a door that must stay clear so the door can open.
Box doorSwing(LayoutOpening o, double roomLength, double roomWidth) {
  final w = o.widthM;
  return switch (Wall.parse(o.wall)) {
    Wall.top => Box(o.offsetM, 0, w, w),
    Wall.bottom => Box(o.offsetM, roomWidth - w, w, w),
    Wall.left => Box(0, o.offsetM, w, w),
    Wall.right => Box(roomLength - w, o.offsetM, w, w),
  };
}

/// The strip of floor right in front of a window; tall furniture there blocks the light.
Box windowZone(LayoutOpening o, double roomLength, double roomWidth, {double depth = 0.3}) {
  final w = o.widthM;
  return switch (Wall.parse(o.wall)) {
    Wall.top => Box(o.offsetM, 0, w, depth),
    Wall.bottom => Box(o.offsetM, roomWidth - depth, w, depth),
    Wall.left => Box(0, o.offsetM, depth, w),
    Wall.right => Box(roomLength - depth, o.offsetM, depth, w),
  };
}

/// Where the opening's symbol is drawn: a strip of the given thickness just inside its wall.
Box openingBand(LayoutOpening o, double roomLength, double roomWidth, {double thickness = 0.14}) {
  final w = o.widthM;
  final t = thickness;
  return switch (Wall.parse(o.wall)) {
    Wall.top => Box(o.offsetM, 0, w, t),
    Wall.bottom => Box(o.offsetM, roomWidth - t, w, t),
    Wall.left => Box(0, o.offsetM, t, w),
    Wall.right => Box(roomLength - t, o.offsetM, t, w),
  };
}
