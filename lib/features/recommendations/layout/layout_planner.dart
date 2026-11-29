/// "Arrange for me": places every piece of a room by interior-design rules.
///
/// Deterministic and explainable: each decision is a rule, and the reason is
/// returned as a [PlanNote] so the user can see *why* a piece is where it is.
/// The result is then judged by the same [checkLayout] rules as a hand-made layout.
///
/// Rules, in the order pieces are placed:
///   bed          headboard on a wall without a door (then without a window), with walking room at the foot
///   sofa         on the longest wall that has no door
///   tv stand     on the wall opposite the sofa, centred on it
///   wardrobe,    against a wall, preferably in a corner, never in front of a window
///   bookshelf,
///   cabinet,
///   refrigerator
///   desk         against a wall, preferably beside a window
///   dining table in the middle of the free floor with the most room around it, chairs around it
///   coffee table 40 cm in front of the sofa (a second one goes at the end of the sofa, as a side table)
///   armchair     beside the coffee table
///   chair        at the dining table, else at the desk, else (living room) beside the coffee table
///   side table,  at the end of the sofa or bed
///   lamp
///   plant        in a corner, as far from the door as possible
///   rug          under the coffee table and the front of the sofa
/// Nothing is ever planned inside a door's swing. A piece that cannot be placed is
/// reported in [ArrangeResult.unplaced] instead of being forced on top of something.
library;

import 'dart:math' as math;

import '../../../data/models/recommendations.dart';
import 'geometry.dart';
import 'layout_checker.dart';
import 'piece_catalog.dart';

class PlanNote {
  const PlanNote(this.code, [this.params = const {}]);

  /// Translation key suffix, see layout_note_text.dart.
  final String code;
  final Map<String, Object> params;
}

class ArrangeResult {
  const ArrangeResult({required this.items, required this.notes, required this.unplaced, this.walls = const {}});

  final List<LayoutItem> items;
  final List<PlanNote> notes;

  /// Types that did not fit anywhere. They are left out of [items].
  final List<String> unplaced;

  /// The wall each type was put against first (the bed's, the sofa's, ...).
  final Map<String, Wall> walls;
}

ArrangeResult arrangeLayout(LayoutPlan plan) => _Planner(plan).run();

/// The big pieces a room's layout turns on, most important first: other layouts put one of
/// them against another wall.
const _anchorTypes = ['bed', 'sofa', 'desk', 'tv stand', 'wardrobe', 'dining table', 'bookshelf', 'cabinet'];

/// Different layouts of the same pieces ("Arrange for me" shows the first, then one of the
/// others at random on each press). The first is [arrangeLayout]. The others put ONE piece against
/// another wall each - the room's main piece (bed, sofa, ...) and also the storage pieces, a new
/// bookshelf or wardrobe included, taking turns - then two pieces at once; everything else follows by
/// the same rules. A layout that leaves out more pieces than the first, has more problems than the
/// first, or repeats one, is not offered.
List<ArrangeResult> arrangeLayouts(LayoutPlan plan, {int max = 8}) {
  final first = _Planner(plan).run();
  final results = [first];
  final firstErrors = checkLayout(plan.withItems(first.items)).errors;
  void offer(ArrangeResult r) {
    if (results.length >= max || r.unplaced.length > first.unplaced.length) return;
    if (results.any((o) => _sameItems(o.items, r.items))) return;
    if (checkLayout(plan.withItems(r.items)).errors > firstErrors) return;
    results.add(r);
  }

  final present = {for (final i in plan.items) i.furnitureType};
  // The TV stand follows the sofa (it faces it), so it only moves on its own when there is no sofa.
  final types = [for (final t in _anchorTypes) if (present.contains(t) && !(t == 'tv stand' && present.contains('sofa'))) t];
  final used = {for (final t in types) t: <Wall>{if (first.walls[t] != null) first.walls[t]!}};
  final done = <String>{};
  while (results.length < max && done.length < types.length) {
    for (final type in types) {
      if (results.length >= max) break;
      if (done.contains(type)) continue;
      final r = _Planner(plan, avoid: {type: {...used[type]!}}).run();
      final wall = r.walls[type];
      if (wall == null || used[type]!.contains(wall)) {
        done.add(type);   // no other wall takes it
        continue;
      }
      used[type]!.add(wall);
      offer(r);
    }
  }
  for (var a = 0; a < types.length; a++) {
    for (var b = a + 1; b < types.length; b++) {
      final wa = first.walls[types[a]], wb = first.walls[types[b]];
      if (wa == null || wb == null) continue;
      offer(_Planner(plan, avoid: {types[a]: {wa}, types[b]: {wb}}).run());
    }
  }
  return results;
}

bool _sameItems(List<LayoutItem> a, List<LayoutItem> b) {
  String cm(double v) => (v * 100).round().toString();
  List<String> keys(List<LayoutItem> l) =>
      [for (final i in l) '${i.furnitureType}:${cm(i.xM)}:${cm(i.yM)}:${cm(i.widthM)}:${cm(i.depthM)}']..sort();
  final ka = keys(a), kb = keys(b);
  if (ka.length != kb.length) return false;
  for (var i = 0; i < ka.length; i++) {
    if (ka[i] != kb[i]) return false;
  }
  return true;
}

class _Cand {
  const _Cand(this.box, this.wall, this.score);
  final Box box;
  final Wall? wall;
  final double score;
}

class _Planner {
  _Planner(this.plan, {this.avoid = const {}})
      : length = plan.roomLengthM,
        width = plan.roomWidthM {
    for (final o in plan.openings) {
      if (o.isDoor) {
        swings.add(doorSwing(o, length, width));
      } else {
        windowZones.add(windowZone(o, length, width));
      }
    }
  }

  static const _step = 0.05;
  static const _order = [
    'bed', 'sofa', 'tv stand', 'wardrobe', 'desk', 'dining table', 'bookshelf', 'cabinet', 'refrigerator',
    'coffee table', 'armchair', 'chair', 'side table', 'ottoman', 'lamp', 'potted plant', 'rug',
  ];
  static const _storage = {'wardrobe', 'bookshelf', 'cabinet', 'refrigerator'};

  final LayoutPlan plan;

  /// Walls a type should not go against (to make a different layout), unless nothing else fits.
  final Map<String, Set<Wall>> avoid;
  final double length, width;
  final walls = <String, Wall>{};
  final swings = <Box>[];
  final windowZones = <Box>[];
  final placed = <LayoutItem>[];
  final notes = <PlanNote>[];
  final unplaced = <String>[];

  LayoutItem? bed, sofa, deskItem, table, coffee, tvStand, armchair;
  Wall? bedWall, sofaWall, deskWall;

  ArrangeResult run() {
    final byType = <String, List<LayoutItem>>{};
    for (final i in plan.items) {
      byType.putIfAbsent(i.furnitureType, () => []).add(i);
    }
    final known = _order.where(byType.containsKey);
    final extra = byType.keys.where((t) => !_order.contains(t));
    for (final type in [...known, ...extra]) {
      for (final item in byType[type]!) {
        final ok = _place(type, item);
        if (!ok) unplaced.add(type);
      }
    }
    if (swings.isNotEmpty) notes.add(const PlanNote('door_clear'));
    if (windowZones.isNotEmpty && !placed.any((p) => _storage.contains(p.furnitureType) && _inWindowZone(Box.of(p)))) {
      notes.add(const PlanNote('window_free'));
    }
    for (final type in unplaced.toSet()) {
      notes.add(PlanNote('unplaced', {'item': type}));
    }
    return ArrangeResult(items: placed, notes: notes, unplaced: unplaced, walls: walls);
  }

  // --- dispatch --------------------------------------------------------------------

  bool _place(String type, LayoutItem item) => switch (type) {
        'bed' => _placeBed(item),
        'sofa' => _placeSofa(item),
        'tv stand' => _placeTvStand(item),
        'wardrobe' || 'bookshelf' || 'cabinet' || 'refrigerator' => _placeStorage(item),
        'desk' => _placeDesk(item),
        'dining table' => _placeDining(item),
        'coffee table' => _placeCoffee(item),
        'armchair' => _placeArmchair(item),
        'chair' => _placeChair(item),
        'side table' => _placeBeside(item, 'side_table'),
        'ottoman' => _placeOttoman(item),
        'lamp' => _placeBeside(item, 'lamp'),
        'potted plant' => _placePlant(item),
        'rug' => _placeRug(item),
        _ => _placeOnAnyWall(item),
      };

  // --- roles ----------------------------------------------------------------------

  bool _placeBed(LayoutItem item) {
    final n = _natural(item);
    final c = _bestOnWalls(item, n, bonus: (r, wall, pos, len) {
      final perp = wall.alongX ? width : length;
      var s = perp - n.depth >= 0.6 ? 0.0 : -20.0; // room to walk round the foot of the bed
      s += _hasDoor(wall) ? -6 : 0;
      s += _hasWindow(wall) ? -2 : 0;
      s += perp / 10;
      s -= ((pos + n.along / 2) - len / 2).abs(); // centred
      return s;
    });
    if (c == null) return false;
    bed = _commit(item, c);
    bedWall = c.wall;
    notes.add(PlanNote(avoid.containsKey('bed') ? 'bed_wall_other' : 'bed_wall', {'wall': c.wall!.name}));
    return true;
  }

  bool _placeSofa(LayoutItem item) {
    final n = _natural(item);
    final c = _bestOnWalls(item, n, bonus: (r, wall, pos, len) {
      var s = len / 2; // longer wall is better
      s += _hasDoor(wall) ? -6 : 0;
      s += wall == bedWall ? -3 : 0;
      s -= ((pos + n.along / 2) - len / 2).abs();
      return s;
    });
    if (c == null) return false;
    sofa = _commit(item, c);
    sofaWall = c.wall;
    notes.add(PlanNote(avoid.containsKey('sofa') ? 'sofa_wall_other' : 'sofa_wall', {'wall': c.wall!.name}));
    return true;
  }

  bool _placeTvStand(LayoutItem item) {
    final n = _natural(item);
    final s = sofa;
    final facing = sofaWall?.opposite;
    final centre = s == null ? null : (facing!.alongX ? Box.of(s).cx : Box.of(s).cy);
    final c = _bestOnWalls(item, n, bonus: (r, wall, pos, len) {
      var score = 0.0;
      score += wall == facing ? 10 : 0;
      score += _hasDoor(wall) ? -2 : 0;
      score -= ((pos + n.along / 2) - (centre ?? len / 2)).abs();
      return score;
    });
    if (c == null) return false;
    tvStand = _commit(item, c);
    if (s != null) {
      final a = Box.of(s), b = Box.of(tvStand!);
      final d = math.sqrt(math.pow(a.cx - b.cx, 2) + math.pow(a.cy - b.cy, 2));
      notes.add(PlanNote('tv_opposite', {'distance': d.toStringAsFixed(1)}));
    }
    return true;
  }

  bool _placeStorage(LayoutItem item) {
    final n = _natural(item);
    final c = _bestOnWalls(item, n, tall: true, bonus: (r, wall, pos, len) {
      var s = -math.min(pos, len - n.along - pos) * 2; // corners first
      s += _hasDoor(wall) ? -3 : 0;
      s += wall == bedWall ? -1 : 0;
      return s;
    });
    final fallback = c ?? _bestOnWalls(item, n, bonus: (r, wall, pos, len) => -math.min(pos, len - n.along - pos));
    if (fallback == null) return false;
    _commit(item, fallback);
    notes.add(PlanNote('storage_wall', {'item': item.furnitureType, 'wall': fallback.wall!.name}));
    return true;
  }

  bool _placeDesk(LayoutItem item) {
    final n = _natural(item);
    final c = _bestOnWalls(item, n, bonus: (r, wall, pos, len) {
      var s = 0.0;
      final w = _windowOn(wall);
      if (w != null) s += 8 - ((pos + n.along / 2) - (w.offsetM + w.widthM / 2)).abs(); // beside or under the window
      s += _hasDoor(wall) ? -3 : 0;
      s -= math.min(pos, len - n.along - pos) * 0.3;
      // Somebody has to sit there: keep the space in front of the desk free for a chair.
      if (_clear(_inFront(r, wall, 0.05, (along: 0.5, depth: 0.5)))) s += 12;
      return s;
    });
    if (c == null) return false;
    deskItem = _commit(item, c);
    deskWall = c.wall;
    notes.add(PlanNote(_windowOn(c.wall!) != null ? 'desk_window' : 'desk_wall', {'wall': c.wall!.name}));
    return true;
  }

  bool _placeDining(LayoutItem item) {
    final n = _natural(item);
    _Cand? best;
    for (final (w, d) in [(n.along, n.depth), (n.depth, n.along)]) {
      for (var x = 0.0; x <= length - w + 1e-9; x += 0.1) {
        for (var y = 0.0; y <= width - d + 1e-9; y += 0.1) {
          final r = Box(x, y, w, d);
          if (!_clear(r)) continue;
          final room = _clearance(r);
          final score = math.min(room, 0.9) * 4 - math.sqrt(math.pow(r.cx - length / 2, 2) + math.pow(r.cy - width / 2, 2));
          if (best == null || score > best.score) best = _Cand(r, null, score);
        }
      }
    }
    if (best == null) return false;
    table = _commit(item, best);
    notes.add(PlanNote('dining_space', {'clear': (math.min(_clearance(best.box), 0.9) * 100).round()}));
    return true;
  }

  bool _placeCoffee(LayoutItem item) {
    // One coffee table per sofa: another one (often a small table the photo shows at the end of
    // the sofa) is used as a side table there, not stacked in front of the first.
    if (coffee != null) {
      // ...at side-table size: the size of a piece seen in the photo is only the usual size of
      // its type, and a 1.1 m table at the end of a sofa would not be a side table.
      final (sw, sd) = pieceCatalog['side table']!;
      final n = _natural(item);
      final small = n.along > sw || n.depth > sd ? item.copyWith(widthM: sw, depthM: sd) : item;
      return _placeBeside(small, 'side_table');
    }
    final anchor = sofa ?? armchair;
    final wall = anchor == null ? null : (sofa != null ? sofaWall : null);
    if (anchor != null && wall != null) {
      final n = _natural(item);
      for (final gap in const [0.4, 0.35, 0.45, 0.3, 0.5]) {
        final box = _inFront(Box.of(anchor), wall, gap, n);
        final c = _firstClear(box, wall.alongX ? const [0.0, 0.1, -0.1, 0.2, -0.2] : const [0.0, 0.1, -0.1, 0.2, -0.2], wall);
        if (c != null) {
          coffee = _commit(item, _Cand(c, wall, 0));
          notes.add(PlanNote('coffee_front', {'gap': (gap * 100).round()}));
          return true;
        }
      }
    }
    return _placeInOpenFloor(item);
  }

  /// A seat beside the coffee table (else beside the sofa), facing into the sitting area.
  LayoutItem? _seatBySofa(LayoutItem item, String note) {
    final ref = coffee ?? sofa;
    final wall = sofaWall;
    if (ref == null || wall == null) return null;
    final n = _natural(item);
    for (final side in const [-1, 1]) {
      final box = _beside(Box.of(ref), wall, side, coffee != null ? 0.3 : 0.1, n);
      if (_clear(box)) {
        notes.add(PlanNote(note));
        return _commit(item, _Cand(box, wall, 0));
      }
    }
    return null;
  }

  bool _placeArmchair(LayoutItem item) {
    final seat = _seatBySofa(item, 'armchair_side');
    if (seat != null) {
      armchair = seat;
      return true;
    }
    final n = _natural(item);
    final c = _bestOnWalls(item, n, bonus: (r, wall, pos, len) => -math.min(pos, len - n.along - pos));
    if (c == null) return _placeInOpenFloor(item);
    armchair = _commit(item, c);
    return true;
  }

  bool _placeChair(LayoutItem item) {
    final t = table;
    if (t != null) {
      final slot = _chairSlot(Box.of(t), item);
      if (slot != null) {
        _commit(item, _Cand(slot, null, 0));
        return true;
      }
    }
    final desk = deskItem;
    if (desk != null && deskWall != null && !placed.any((p) => p.furnitureType == 'chair' && _nearDesk(p))) {
      final n = _natural(item);
      final box = _inFront(Box.of(desk), deskWall!, 0.05, n);
      final c = _firstClear(box, const [0.0, 0.1, -0.1, 0.2, -0.2], deskWall!);
      if (c != null) {
        _commit(item, _Cand(c, deskWall, 0));
        notes.add(const PlanNote('desk_chair'));
        return true;
      }
    }
    // No table or desk to sit at: in a sitting area a chair is a seat beside the coffee table,
    // not something to push into a corner.
    if (t == null && _seatBySofa(item, 'chair_side') != null) return true;
    return _placeOnAnyWall(item);
  }

  bool _placeBeside(LayoutItem item, String kind) {
    final n = _natural(item);
    final anchors = <(Box, Wall)>[
      if (sofa != null && sofaWall != null) (Box.of(sofa!), sofaWall!),
      if (bed != null && bedWall != null) (Box.of(bed!), bedWall!),
      if (deskItem != null && deskWall != null) (Box.of(deskItem!), deskWall!),
    ];
    for (final (box, wall) in anchors) {
      for (final side in const [1, -1]) {
        final r = _besideAgainstWall(box, wall, side, 0.05, n);
        if (_clear(r)) {
          _commit(item, _Cand(r, wall, 0));
          notes.add(PlanNote('${kind}_beside'));
          return true;
        }
      }
    }
    return _placeInCorner(item);
  }

  bool _placeOttoman(LayoutItem item) {
    final n = _natural(item);
    final arm = armchair;
    if (arm != null && sofaWall != null) {
      final box = _inFront(Box.of(arm), sofaWall!, 0.15, n);
      if (_clear(box)) {
        _commit(item, _Cand(box, sofaWall, 0));
        return true;
      }
    }
    return _placeInOpenFloor(item);
  }

  bool _placePlant(LayoutItem item) => _placeInCorner(item, farFromDoor: true);

  bool _placeRug(LayoutItem item) {
    final n = _natural(item);
    var cx = length / 2, cy = width / 2;
    if (coffee != null && sofaWall != null) {
      final t = Box.of(coffee!);
      final (dx, dy) = _towards(sofaWall!, 0.3);
      cx = t.cx + dx;
      cy = t.cy + dy;
    } else if (sofa != null && sofaWall != null) {
      final s = Box.of(sofa!);
      final (dx, dy) = _towards(sofaWall!.opposite, 0.6);
      cx = s.cx + dx;
      cy = s.cy + dy;
    } else if (bed != null && bedWall != null) {
      final b = Box.of(bed!);
      final (dx, dy) = _towards(bedWall!.opposite, 0.3);
      cx = b.cx + dx;
      cy = b.cy + dy;
    }
    // Orient with the wall the rug lies along.
    final alongX = (sofaWall ?? bedWall ?? Wall.top).alongX;
    final w = alongX ? n.along : n.depth, d = alongX ? n.depth : n.along;
    final box = Box(
      cx - w / 2 < 0 ? 0 : (cx + w / 2 > length ? length - w : cx - w / 2),
      cy - d / 2 < 0 ? 0 : (cy + d / 2 > width ? width - d : cy - d / 2),
      w,
      d,
    );
    if (w > length || d > width) return false;
    placed.add(_asItem(item, box));
    notes.add(const PlanNote('rug_under'));
    return true;
  }

  // --- generic placement ------------------------------------------------------------

  bool _placeOnAnyWall(LayoutItem item) {
    final n = _natural(item);
    final c = _bestOnWalls(item, n, bonus: (r, wall, pos, len) {
      var s = _hasDoor(wall) ? -3.0 : 0.0;
      s -= math.min(pos, len - n.along - pos) * 0.5;
      return s;
    });
    if (c == null) return _placeInOpenFloor(item);
    _commit(item, c);
    return true;
  }

  bool _placeInCorner(LayoutItem item, {bool farFromDoor = false}) {
    final n = _natural(item);
    final spots = [
      Box(0, 0, n.along, n.depth),
      Box(length - n.along, 0, n.along, n.depth),
      Box(0, width - n.depth, n.along, n.depth),
      Box(length - n.along, width - n.depth, n.along, n.depth),
    ];
    final doors = plan.openings.where((o) => o.isDoor).toList();
    _Cand? best;
    for (final r in spots) {
      if (!_clear(r)) continue;
      var score = 0.0;
      if (farFromDoor && doors.isNotEmpty) {
        score = doors
            .map((o) {
              final s = doorSwing(o, length, width);
              return math.sqrt(math.pow(r.cx - s.cx, 2) + math.pow(r.cy - s.cy, 2));
            })
            .reduce(math.min);
      }
      if (best == null || score > best.score) best = _Cand(r, null, score);
    }
    if (best == null) return _placeInOpenFloor(item);
    _commit(item, best);
    return true;
  }

  /// Anywhere on the floor, nearest the middle (a coffee table with no sofa, a leftover piece).
  bool _placeInOpenFloor(LayoutItem item) {
    final n = _natural(item);
    _Cand? best;
    for (final (w, d) in [(n.along, n.depth), (n.depth, n.along)]) {
      for (var x = 0.0; x <= length - w + 1e-9; x += 0.1) {
        for (var y = 0.0; y <= width - d + 1e-9; y += 0.1) {
          final r = Box(x, y, w, d);
          if (!_clear(r)) continue;
          final score = -math.sqrt(math.pow(r.cx - length / 2, 2) + math.pow(r.cy - width / 2, 2));
          if (best == null || score > best.score) best = _Cand(r, null, score);
        }
      }
    }
    if (best == null) return false;
    _commit(item, best);
    return true;
  }

  // --- search over walls ----------------------------------------------------------------

  _Cand? _bestOnWalls(
    LayoutItem item,
    ({double along, double depth}) n, {
    required double Function(Box r, Wall wall, double pos, double len) bonus,
    bool tall = false,
  }) {
    _Cand? best;
    final avoided = avoid[item.furnitureType] ?? const <Wall>{};
    for (final wall in Wall.values) {
      final len = wall.alongX ? length : width;
      final away = avoided.contains(wall) ? -1000.0 : 0.0;
      if (n.along > len + 1e-9) continue;
      final lastPos = len - n.along;
      for (var pos = 0.0; pos <= lastPos + 1e-9; pos += _step) {
        final p = math.min(pos, lastPos);
        final r = _onWall(wall, n.along, n.depth, p);
        if (!_clear(r, tall: tall)) continue;
        final score = bonus(r, wall, p, len) - _tightPenalty(r) * 2 + away;
        if (best == null || score > best.score + 1e-9) best = _Cand(r, wall, score);
      }
      // Always consider the flush end of the wall.
      final r = _onWall(wall, n.along, n.depth, lastPos);
      if (_clear(r, tall: tall)) {
        final score = bonus(r, wall, lastPos, len) - _tightPenalty(r) * 2 + away;
        if (best == null || score > best.score + 1e-9) best = _Cand(r, wall, score);
      }
    }
    return best;
  }

  Box _onWall(Wall wall, double along, double depth, double pos) => switch (wall) {
        Wall.top => Box(pos, 0, along, depth),
        Wall.bottom => Box(pos, width - depth, along, depth),
        Wall.left => Box(0, pos, depth, along),
        Wall.right => Box(length - depth, pos, depth, along),
      };

  /// A box of piece size [n] directly in front of [anchor] (towards the room), centred on it.
  Box _inFront(Box anchor, Wall wall, double gap, ({double along, double depth}) n) {
    final w = wall.alongX ? n.along : n.depth, d = wall.alongX ? n.depth : n.along;
    return switch (wall) {
      Wall.top => Box(anchor.cx - w / 2, anchor.y2 + gap, w, d),
      Wall.bottom => Box(anchor.cx - w / 2, anchor.y - gap - d, w, d),
      Wall.left => Box(anchor.x2 + gap, anchor.cy - d / 2, w, d),
      Wall.right => Box(anchor.x - gap - w, anchor.cy - d / 2, w, d),
    };
  }

  /// A box of piece size [n] to one side of [anchor], centred on it.
  Box _beside(Box anchor, Wall wall, int side, double gap, ({double along, double depth}) n) {
    final w = wall.alongX ? n.along : n.depth, d = wall.alongX ? n.depth : n.along;
    return wall.alongX
        ? Box(side < 0 ? anchor.x - gap - w : anchor.x2 + gap, anchor.cy - d / 2, w, d)
        : Box(anchor.cx - w / 2, side < 0 ? anchor.y - gap - d : anchor.y2 + gap, w, d);
  }

  /// Like [_beside] but pushed against the same wall as [anchor] (a lamp or table at the end of a sofa).
  Box _besideAgainstWall(Box anchor, Wall wall, int side, double gap, ({double along, double depth}) n) {
    final w = wall.alongX ? n.along : n.depth, d = wall.alongX ? n.depth : n.along;
    return switch (wall) {
      Wall.top => Box(side < 0 ? anchor.x - gap - w : anchor.x2 + gap, 0, w, d),
      Wall.bottom => Box(side < 0 ? anchor.x - gap - w : anchor.x2 + gap, width - d, w, d),
      Wall.left => Box(0, side < 0 ? anchor.y - gap - d : anchor.y2 + gap, w, d),
      Wall.right => Box(length - w, side < 0 ? anchor.y - gap - d : anchor.y2 + gap, w, d),
    };
  }

  /// First free position when sliding [box] along the wall by the given offsets.
  Box? _firstClear(Box box, List<double> shifts, Wall wall) {
    for (final s in shifts) {
      final moved = wall.alongX ? box.moved(x: box.x + s) : box.moved(y: box.y + s);
      if (_clear(moved)) return moved;
    }
    return null;
  }

  /// A seat for a dining chair: long sides first, then the ends.
  Box? _chairSlot(Box t, LayoutItem chair) {
    final n = _natural(chair);
    final c = n.along, k = n.depth;
    final long = t.w >= t.d;
    final onLongSides = placed.where((p) => p.furnitureType == 'chair').length;
    final perSide = math.max(1, ((t.w >= t.d ? t.w : t.d) / (c + 0.1)).floor().clamp(1, 3));
    final slots = <Box>[];
    for (var i = 0; i < perSide; i++) {
      final f = (i + 1) / (perSide + 1);
      if (long) {
        final x = t.x + t.w * f - c / 2;
        slots.addAll([Box(x, t.y - k, c, k), Box(x, t.y2, c, k)]);
      } else {
        final y = t.y + t.d * f - c / 2;
        slots.addAll([Box(t.x - k, y, k, c), Box(t.x2, y, k, c)]);
      }
    }
    // Ends of the table.
    slots.addAll(long
        ? [Box(t.x - k, t.cy - c / 2, k, c), Box(t.x2, t.cy - c / 2, k, c)]
        : [Box(t.cx - c / 2, t.y - k, c, k), Box(t.cx - c / 2, t.y2, c, k)]);
    for (final s in slots.skip(math.min(onLongSides, slots.length))) {
      if (_clear(s)) return s;
    }
    return null;
  }

  bool _nearDesk(LayoutItem p) {
    final d = deskItem;
    if (d == null) return false;
    return Box.of(p).gapTo(Box.of(d)) < 0.3;
  }

  // --- helpers -------------------------------------------------------------------------

  LayoutItem _commit(LayoutItem item, _Cand c) {
    final placedItem = _asItem(item, c.box);
    final wall = c.wall ?? _wallTouched(c.box);
    if (wall != null) walls.putIfAbsent(item.furnitureType, () => wall);
    placed.add(placedItem);
    return placedItem;
  }

  // No rounding here: it could push a piece past the wall by a fraction of a millimetre
  // (LayoutItem.toJson rounds when the plan is saved).
  LayoutItem _asItem(LayoutItem item, Box b) => LayoutItem(
        furnitureType: item.furnitureType,
        xM: b.x,
        yM: b.y,
        widthM: b.w,
        depthM: b.d,
        suggested: item.suggested,
        colourHex: item.colourHex,
        photoId: item.photoId,
        photoXM: item.photoXM,
        photoYM: item.photoYM,
      );

  /// Natural orientation of a piece: which side lies along the wall. Uses the catalogue
  /// proportions so a piece the user rotated, or gave a custom size, is still understood.
  ({double along, double depth}) _natural(LayoutItem i) {
    final cat = pieceCatalog[i.furnitureType];
    if (cat == null) return (along: math.max(i.widthM, i.depthM), depth: math.min(i.widthM, i.depthM));
    final target = math.log(cat.$1 / cat.$2);
    final asStored = math.log(i.widthM / i.depthM);
    return (asStored - target).abs() <= (-asStored - target).abs()
        ? (along: i.widthM, depth: i.depthM)
        : (along: i.depthM, depth: i.widthM);
  }

  /// The wall a box stands against, if any (a dining table in the middle has none).
  Wall? _wallTouched(Box r) {
    const t = 0.02;
    if (r.y <= t) return Wall.top;
    if (width - r.y2 <= t) return Wall.bottom;
    if (r.x <= t) return Wall.left;
    if (length - r.x2 <= t) return Wall.right;
    return null;
  }

  bool _inside(Box r) => r.x >= -1e-6 && r.y >= -1e-6 && r.x2 <= length + 1e-6 && r.y2 <= width + 1e-6;

  Iterable<LayoutItem> get _solids => placed.where((p) => !LayoutRules.flatPieces.contains(p.furnitureType));

  bool _clear(Box r, {bool tall = false}) {
    if (!_inside(r)) return false;
    for (final p in _solids) {
      if (r.overlaps(Box.of(p))) return false;
    }
    for (final s in swings) {
      if (r.overlaps(s)) return false;
    }
    if (tall && _inWindowZone(r)) return false;
    return true;
  }

  bool _inWindowZone(Box r) => windowZones.any(r.overlaps);

  /// Smallest distance from [r] to a wall, another piece or a door swing.
  double _clearance(Box r) {
    var c = [r.x, r.y, length - r.x2, width - r.y2].reduce(math.min);
    for (final p in _solids) {
      c = math.min(c, r.gapTo(Box.of(p)));
    }
    for (final s in swings) {
      c = math.min(c, r.gapTo(s));
    }
    return c;
  }

  /// 1 per big piece that would leave an awkward 2-45 cm gap (the checker warns about those).
  double _tightPenalty(Box r) {
    if (r.area < LayoutRules.bigPieceAreaM2) return 0;
    var n = 0;
    for (final p in _solids) {
      final o = Box.of(p);
      if (o.area < LayoutRules.bigPieceAreaM2) continue;
      final g = r.gapTo(o);
      if (g > 0.02 && g < LayoutRules.tightGapMin && !_sharesWall(r, o)) n++;
    }
    return n.toDouble();
  }

  bool _sharesWall(Box a, Box b) {
    const t = LayoutRules.wallDistance;
    return (a.y <= t && b.y <= t) ||
        (width - a.y2 <= t && width - b.y2 <= t) ||
        (a.x <= t && b.x <= t) ||
        (length - a.x2 <= t && length - b.x2 <= t);
  }

  bool _hasDoor(Wall wall) => plan.openings.any((o) => o.isDoor && o.wall == wall.name);
  bool _hasWindow(Wall wall) => _windowOn(wall) != null;
  LayoutOpening? _windowOn(Wall wall) {
    for (final o in plan.openings) {
      if (!o.isDoor && o.wall == wall.name) return o;
    }
    return null;
  }

  /// Offset (dx, dy) of [dist] metres towards the room from [wall].
  (double, double) _towards(Wall wall, double dist) => switch (wall) {
        Wall.top => (0.0, dist),
        Wall.bottom => (0.0, -dist),
        Wall.left => (dist, 0.0),
        Wall.right => (-dist, 0.0),
      };
}
