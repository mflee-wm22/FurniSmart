/// Shared plan geometry for walls, doors and windows (metres).
///
/// Coordinates: (0, 0) is the far-left corner; x runs along the top wall (the
/// wall seen in the photo), y runs towards the camera. Mirrors the backend's
/// `door_swing` in backend/app/ai/space_planning.py.
library;

import 'dart:math' as math;

import '../../../data/models/recommendations.dart';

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
