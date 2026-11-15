/// Interior-layout rules that judge a 2D plan while the user moves furniture.
///
/// Pure Dart (no Flutter), so it runs on every drag frame and is easy to test.
/// Each rule yields a [LayoutCheck] that is either a pass ("TV distance is
/// comfortable") or a problem, so the user sees reasons for a good result and
/// not only for a bad one. Texts are translated in lib/l10n/layout_check_text.dart.
library;

import 'dart:math' as math;

import '../../../data/models/recommendations.dart';
import 'geometry.dart';

enum CheckStatus { pass, warning, error }

class LayoutCheck {
  const LayoutCheck(this.code, this.status, {this.items = const [], this.params = const {}});

  /// Stable id, also the translation key suffix (see layout_check_text.dart).
  final String code;
  final CheckStatus status;

  /// Indexes (in the plan's item list) of the pieces this check is about.
  final List<int> items;
  final Map<String, Object> params;
}

class LayoutReport {
  const LayoutReport(this.checks);

  final List<LayoutCheck> checks;

  int get errors => checks.where((c) => c.status == CheckStatus.error).length;
  int get warnings => checks.where((c) => c.status == CheckStatus.warning).length;
  bool get hasProblems => errors + warnings > 0;

  /// 0-100. An overlap costs more than a tight gap.
  int get score => math.max(0, 100 - errors * LayoutRules.errorCost - warnings * LayoutRules.warningCost);

  /// Worst status among the checks that involve this piece (null = no check mentions it).
  CheckStatus? statusOf(int index) {
    CheckStatus? worst;
    for (final c in checks) {
      if (!c.items.contains(index)) continue;
      if (worst == null || c.status.index > worst.index) worst = c.status;
    }
    return worst;
  }

  List<LayoutCheck> checksFor(int index) => [for (final c in checks) if (c.items.contains(index)) c];
}

/// Every threshold in one place. Distances in metres.
class LayoutRules {
  LayoutRules._();

  static const errorCost = 30;
  static const warningCost = 8;

  static const overlapMinAreaM2 = 0.04;      // ignore touching edges and rounding
  static const tuckedChairMaxShare = 0.6;    // a chair may slide under a table by up to 60% of its area
  static const wallDistance = 0.25;          // "against the wall"
  static const tvIdeal = (1.8, 3.5);         // centre-to-centre distance sofa <-> TV stand
  static const coffeeIdeal = (0.25, 0.8);    // edge-to-edge gap sofa <-> coffee table
  static const bedSideMin = 0.45;            // warn only if BOTH sides of the bed are narrower than this
  static const walkway = 0.6;
  static const tightGapMin = 0.45;           // gap between two big pieces that people must pass through
  static const bigPieceAreaM2 = 0.8;
  static const personRadius = 0.25;          // half of a 50 cm wide person
  static const cutOffAreaM2 = 1.0;
  static const crowdedShare = 0.6;
  static const maxGridCells = 60;            // resolution cap keeps the path check fast on large rooms

  /// Pieces that are normally pushed against a wall.
  static const wallPieces = {'wardrobe', 'bookshelf', 'cabinet', 'tv stand', 'desk'};

  /// Tall pieces that cut off the light when they stand in front of a window.
  static const windowBlockers = {'wardrobe', 'bookshelf', 'cabinet', 'refrigerator'};

  /// Pieces that do not take floor space people have to walk around.
  static const flatPieces = {'rug'};

  /// Pairs that are meant to touch or tuck in (no overlap or tight-gap warning).
  static const tuckedPairs = [
    ('chair', 'dining table'),
    ('chair', 'desk'),
    ('ottoman', 'sofa'),
    ('ottoman', 'armchair'),
    ('side table', 'sofa'),
    ('side table', 'armchair'),
    ('side table', 'bed'),
    ('lamp', 'sofa'),
    ('lamp', 'armchair'),
    ('lamp', 'bed'),
    ('lamp', 'side table'),
  ];
}

class _R {
  const _R(this.x, this.y, this.w, this.d);
  final double x, y, w, d;
  double get x2 => x + w;
  double get y2 => y + d;
  double get cx => x + w / 2;
  double get cy => y + d / 2;
  double get area => w * d;
}

_R _rect(LayoutItem i) => _R(i.xM, i.yM, i.widthM, i.depthM);

double _overlapArea(_R a, _R b) {
  final w = math.min(a.x2, b.x2) - math.max(a.x, b.x);
  final h = math.min(a.y2, b.y2) - math.max(a.y, b.y);
  return (w > 0 && h > 0) ? w * h : 0;
}

/// Shortest distance between the edges of two rectangles (0 if they touch or overlap).
double _gap(_R a, _R b) {
  final dx = math.max(0.0, math.max(a.x, b.x) - math.min(a.x2, b.x2));
  final dy = math.max(0.0, math.max(a.y, b.y) - math.min(a.y2, b.y2));
  return math.sqrt(dx * dx + dy * dy);
}

double _distanceToWall(_R r, double roomL, double roomW) =>
    [r.x, r.y, roomL - r.x2, roomW - r.y2].reduce(math.min);

bool _isTucked(String a, String b) =>
    LayoutRules.tuckedPairs.any((p) => (p.$1 == a && p.$2 == b) || (p.$1 == b && p.$2 == a));

String _r1(double v) => v.toStringAsFixed(1);

LayoutReport checkLayout(LayoutPlan plan) {
  final items = plan.items;
  final rects = [for (final i in items) _rect(i)];
  final types = [for (final i in items) i.furnitureType];
  final solid = [for (var i = 0; i < items.length; i++) if (!LayoutRules.flatPieces.contains(types[i])) i];
  final checks = <LayoutCheck>[];

  // 1. Overlaps ------------------------------------------------------------
  final overlapping = <int>{};
  for (var a = 0; a < solid.length; a++) {
    for (var b = a + 1; b < solid.length; b++) {
      final i = solid[a], j = solid[b];
      final area = _overlapArea(rects[i], rects[j]);
      if (area < LayoutRules.overlapMinAreaM2) continue;
      if (_isTucked(types[i], types[j])) {
        final chair = rects[i].area <= rects[j].area ? rects[i] : rects[j];
        if (area <= chair.area * LayoutRules.tuckedChairMaxShare) continue;
      }
      overlapping.addAll([i, j]);
      checks.add(LayoutCheck('overlap', CheckStatus.error, items: [i, j], params: {'a': types[i], 'b': types[j]}));
    }
  }

  // 2. Pieces that belong against a wall -------------------------------------
  for (final i in solid) {
    if (!LayoutRules.wallPieces.contains(types[i])) continue;
    if (_distanceToWall(rects[i], plan.roomLengthM, plan.roomWidthM) > LayoutRules.wallDistance) {
      checks.add(LayoutCheck('against_wall', CheckStatus.warning, items: [i], params: {'item': types[i]}));
    }
  }

  // 3. TV viewing distance -----------------------------------------------------
  final seat = _largest(solid, types, rects, const ['sofa', 'armchair']);
  final tv = _largest(solid, types, rects, const ['tv stand']);
  if (seat != null && tv != null) {
    final d = math.sqrt(math.pow(rects[seat].cx - rects[tv].cx, 2) + math.pow(rects[seat].cy - rects[tv].cy, 2));
    final tooClose = d < LayoutRules.tvIdeal.$1;
    final tooFar = d > LayoutRules.tvIdeal.$2;
    checks.add(LayoutCheck(
      tooClose ? 'tv_close' : (tooFar ? 'tv_far' : 'tv_ok'),
      (tooClose || tooFar) ? CheckStatus.warning : CheckStatus.pass,
      items: [seat, tv],
      params: {'distance': _r1(d)},
    ));
  }

  // 4. Coffee table within reach of the sofa --------------------------------------
  final table = _largest(solid, types, rects, const ['coffee table']);
  if (seat != null && table != null && types[seat] == 'sofa') {
    final g = _gap(rects[seat], rects[table]);
    final params = {'gap': _r1(g)};
    if (!overlapping.contains(table)) {
      if (g < LayoutRules.coffeeIdeal.$1) {
        checks.add(LayoutCheck('coffee_close', CheckStatus.warning, items: [seat, table], params: params));
      } else if (g > LayoutRules.coffeeIdeal.$2) {
        checks.add(LayoutCheck('coffee_far', CheckStatus.warning, items: [seat, table], params: params));
      } else {
        checks.add(LayoutCheck('coffee_ok', CheckStatus.pass, items: [seat, table]));
      }
    }
  }

  // 5. Room to get out of bed ------------------------------------------------------
  for (final i in solid.where((i) => types[i] == 'bed')) {
    final left = _sideRoom(i, solid, rects, plan, left: true);
    final right = _sideRoom(i, solid, rects, plan, left: false);
    final blocked = left < LayoutRules.bedSideMin && right < LayoutRules.bedSideMin;
    checks.add(LayoutCheck(blocked ? 'bed_blocked' : 'bed_ok', blocked ? CheckStatus.warning : CheckStatus.pass,
        items: [i]));
  }

  // 6. Tight gaps between big pieces people must walk through ----------------------
  for (var a = 0; a < solid.length; a++) {
    for (var b = a + 1; b < solid.length; b++) {
      final i = solid[a], j = solid[b];
      if (overlapping.contains(i) && overlapping.contains(j)) continue;
      if (rects[i].area < LayoutRules.bigPieceAreaM2 || rects[j].area < LayoutRules.bigPieceAreaM2) continue;
      if (_isTucked(types[i], types[j])) continue;
      final g = _gap(rects[i], rects[j]);
      if (g <= 0.02 || g >= LayoutRules.tightGapMin) continue; // touching side by side is fine
      if (_shareWall(rects[i], rects[j], plan)) continue;     // a narrow gap along a wall is not a walkway
      checks.add(LayoutCheck('tight_gap', CheckStatus.warning,
          items: [i, j], params: {'a': types[i], 'b': types[j], 'gap': (g * 100).round()}));
    }
  }

  // 6b. Doors must be able to open, windows should not be walled in ----------------------
  final doors = [for (final o in plan.openings) if (o.isDoor) o];
  final windows = [for (final o in plan.openings) if (!o.isDoor) o];
  var doorBlocked = false;
  for (final o in doors) {
    final swing = doorSwing(o, plan.roomLengthM, plan.roomWidthM);
    for (final i in solid) {
      if (swing.overlapArea(Box.of(items[i])) < LayoutRules.overlapMinAreaM2) continue;
      doorBlocked = true;
      checks.add(LayoutCheck('door_blocked', CheckStatus.error, items: [i], params: {'item': types[i]}));
    }
  }
  if (doors.isNotEmpty && !doorBlocked) checks.add(const LayoutCheck('door_ok', CheckStatus.pass));

  var windowBlocked = false;
  for (final o in windows) {
    final zone = windowZone(o, plan.roomLengthM, plan.roomWidthM);
    for (final i in solid) {
      if (!LayoutRules.windowBlockers.contains(types[i])) continue;
      if (zone.overlapArea(Box.of(items[i])) < LayoutRules.overlapMinAreaM2) continue;
      windowBlocked = true;
      checks.add(LayoutCheck('window_blocked', CheckStatus.warning, items: [i], params: {'item': types[i]}));
    }
  }
  if (windows.isNotEmpty && !windowBlocked) checks.add(const LayoutCheck('window_ok', CheckStatus.pass));

  // 7. Can you walk everywhere? ------------------------------------------------------
  final cutOff = _cutOffArea(plan, [for (final i in solid) rects[i]]);
  if (cutOff.area >= LayoutRules.cutOffAreaM2) {
    checks.add(LayoutCheck('cut_off', CheckStatus.warning, params: {'area': _r1(cutOff.area), 'where': cutOff.where}));
  } else if (solid.isNotEmpty) {
    checks.add(const LayoutCheck('path_ok', CheckStatus.pass));
  }

  // 8. How full is the floor? ------------------------------------------------------------
  final roomArea = plan.roomLengthM * plan.roomWidthM;
  final used = solid.fold<double>(0, (s, i) => s + rects[i].area);
  if (roomArea > 0 && solid.isNotEmpty) {
    final pct = (used / roomArea * 100).round();
    final crowded = used / roomArea > LayoutRules.crowdedShare;
    checks.add(LayoutCheck(crowded ? 'crowded' : 'space_ok', crowded ? CheckStatus.warning : CheckStatus.pass,
        params: {'pct': pct}));
  }

  return LayoutReport(checks);
}

int? _largest(List<int> solid, List<String> types, List<_R> rects, List<String> wanted) {
  int? best;
  for (final i in solid) {
    if (!wanted.contains(types[i])) continue;
    if (best == null || rects[i].area > rects[best].area) best = i;
  }
  return best;
}

/// Free width beside a piece, until the next piece or wall (only pieces that share its depth band count).
double _sideRoom(int index, List<int> solid, List<_R> rects, LayoutPlan plan, {required bool left}) {
  final r = rects[index];
  var room = left ? r.x : plan.roomLengthM - r.x2;
  for (final j in solid) {
    if (j == index) continue;
    final o = rects[j];
    final sharesBand = o.y < r.y2 && o.y2 > r.y;
    if (!sharesBand) continue;
    if (left && o.x2 <= r.x + 0.001) room = math.min(room, r.x - o.x2);
    if (!left && o.x >= r.x2 - 0.001) room = math.min(room, o.x - r.x2);
  }
  return math.max(room, 0);
}

bool _shareWall(_R a, _R b, LayoutPlan plan) {
  const t = LayoutRules.wallDistance;
  return (a.y <= t && b.y <= t) ||
      (plan.roomWidthM - a.y2 <= t && plan.roomWidthM - b.y2 <= t) ||
      (a.x <= t && b.x <= t) ||
      (plan.roomLengthM - a.x2 <= t && plan.roomLengthM - b.x2 <= t);
}

/// Floor area (m²) that a person cannot reach from the main open area,
/// because furniture (plus half a person's width) walls it off.
typedef _CutOff = ({double area, String where});

/// Which part of the room a point is in, as a key the app translates: top is the wall seen in the photo.
String _regionOf(double x, double y, LayoutPlan plan) {
  final col = x < plan.roomLengthM / 3 ? 0 : (x > plan.roomLengthM * 2 / 3 ? 2 : 1);
  final row = y < plan.roomWidthM / 3 ? 0 : (y > plan.roomWidthM * 2 / 3 ? 2 : 1);
  const names = [
    ['top_left', 'top', 'top_right'],
    ['left', 'centre', 'right'],
    ['bottom_left', 'bottom', 'bottom_right'],
  ];
  return names[row][col];
}

/// Floor that cannot be reached from the main open area, and roughly where it is.
_CutOff _cutOffArea(LayoutPlan plan, List<_R> blockers) {
  final cell = math.max(0.1, math.max(plan.roomLengthM, plan.roomWidthM) / LayoutRules.maxGridCells);
  final cols = (plan.roomLengthM / cell).ceil();
  final rows = (plan.roomWidthM / cell).ceil();
  if (cols < 2 || rows < 2) return (area: 0, where: 'centre');

  bool free(int c, int r) {
    final px = (c + 0.5) * cell, py = (r + 0.5) * cell;
    for (final b in blockers) {
      final dx = math.max(math.max(b.x - px, 0), px - b.x2);
      final dy = math.max(math.max(b.y - py, 0), py - b.y2);
      if (dx * dx + dy * dy < LayoutRules.personRadius * LayoutRules.personRadius) return false;
    }
    return true;
  }

  final walkable = List.generate(rows, (r) => List.generate(cols, (c) => free(c, r)));
  final seen = List.generate(rows, (_) => List.filled(cols, false));
  var total = 0;
  final components = <List<(int, int)>>[];

  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < cols; c++) {
      if (!walkable[r][c]) continue;
      total++;
      if (seen[r][c]) continue;
      final cells = <(int, int)>[];
      final stack = [(r, c)];
      seen[r][c] = true;
      while (stack.isNotEmpty) {
        final (cr, cc) = stack.removeLast();
        cells.add((cr, cc));
        for (final (dr, dc) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
          final nr = cr + dr, nc = cc + dc;
          if (nr < 0 || nc < 0 || nr >= rows || nc >= cols || seen[nr][nc] || !walkable[nr][nc]) continue;
          seen[nr][nc] = true;
          stack.add((nr, nc));
        }
      }
      components.add(cells);
    }
  }
  if (components.length < 2) return (area: 0, where: 'centre');
  final main = components.reduce((a, b) => a.length >= b.length ? a : b);
  final cut = [for (final comp in components) if (!identical(comp, main)) ...comp];
  final cx = cut.fold<double>(0, (s, p) => s + (p.$2 + 0.5) * cell) / cut.length;
  final cy = cut.fold<double>(0, (s, p) => s + (p.$1 + 0.5) * cell) / cut.length;
  return (area: (total - main.length) * cell * cell, where: _regionOf(cx, cy, plan));
}
