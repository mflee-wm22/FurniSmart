import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/features/recommendations/layout/layout_checker.dart';

LayoutItem item(String type, double x, double y, double w, double d, {bool suggested = false}) =>
    LayoutItem(furnitureType: type, xM: x, yM: y, widthM: w, depthM: d, suggested: suggested);

LayoutPlan plan(List<LayoutItem> items, {double l = 5, double w = 4}) =>
    LayoutPlan(roomLengthM: l, roomWidthM: w, items: items);

Iterable<String> codes(LayoutReport r) => r.checks.map((c) => c.code);

void main() {
  group('overlap', () {
    test('two overlapping sofas are an error and cost the most', () {
      final r = checkLayout(plan([item('sofa', 1, 0, 2, 1), item('armchair', 2.5, 0.2, 1, 1)]));
      expect(codes(r), contains('overlap'));
      expect(r.errors, 1);
      expect(r.statusOf(0), CheckStatus.error);
      expect(r.score, lessThan(75));
    });

    test('touching edges are fine', () {
      final r = checkLayout(plan([item('sofa', 0, 0, 2, 1), item('armchair', 2, 0, 1, 1)]));
      expect(codes(r), isNot(contains('overlap')));
    });

    test('a chair tucked under the dining table is allowed, a chair on top of it is not', () {
      final table = item('dining table', 2, 1.5, 1.4, 0.9);
      expect(codes(checkLayout(plan([table, item('chair', 2.4, 2.2, 0.5, 0.5)]))), isNot(contains('overlap')));
      expect(codes(checkLayout(plan([table, item('chair', 2.4, 1.7, 0.5, 0.5)]))), contains('overlap'));
    });

    test('rugs never count as overlapping', () {
      final r = checkLayout(plan([item('rug', 1, 1, 2, 1.4), item('coffee table', 1.5, 1.2, 1, 0.5)]));
      expect(codes(r), isNot(contains('overlap')));
    });
  });

  group('against the wall', () {
    test('a wardrobe in the middle of the room is flagged, against the wall it is not', () {
      expect(codes(checkLayout(plan([item('wardrobe', 2, 1.5, 1.5, 0.6)]))), contains('against_wall'));
      expect(codes(checkLayout(plan([item('wardrobe', 2, 0, 1.5, 0.6)]))), isNot(contains('against_wall')));
    });
  });

  group('TV distance', () {
    test('2.7 m is comfortable', () {
      final r = checkLayout(plan([item('sofa', 1.5, 0, 2, 0.9), item('tv stand', 1.7, 3.4, 1.6, 0.45)]));
      expect(codes(r), contains('tv_ok'));
    });

    test('too close and too far are both warnings with the distance', () {
      final close = checkLayout(plan([item('sofa', 1.5, 0, 2, 0.9), item('tv stand', 1.7, 1.5, 1.6, 0.45)]));
      expect(codes(close), contains('tv_close'));
      final far = checkLayout(plan([item('sofa', 1, 0, 2, 0.9), item('tv stand', 1, 6.5, 1.6, 0.45)], w: 8));
      expect(codes(far), contains('tv_far'));
      expect(far.checks.firstWhere((c) => c.code == 'tv_far').params['distance'], isNotNull);
    });

    test('no TV stand means no TV check', () {
      expect(codes(checkLayout(plan([item('sofa', 1.5, 0, 2, 0.9)]))).where((c) => c.startsWith('tv_')), isEmpty);
    });
  });

  group('coffee table', () {
    test('40 cm in front of the sofa passes, 1.2 m away is too far, 10 cm is too close', () {
      final sofa = item('sofa', 1.5, 0, 2, 0.9);
      expect(codes(checkLayout(plan([sofa, item('coffee table', 1.9, 1.3, 1.1, 0.6)]))), contains('coffee_ok'));
      expect(codes(checkLayout(plan([sofa, item('coffee table', 1.9, 2.1, 1.1, 0.6)]))), contains('coffee_far'));
      expect(codes(checkLayout(plan([sofa, item('coffee table', 1.9, 1.0, 1.1, 0.6)]))), contains('coffee_close'));
    });
  });

  group('bed', () {
    test('both sides blocked by wall and wardrobe is a warning, one open side is fine', () {
      final tight = checkLayout(plan([
        item('bed', 0.3, 0.5, 1.6, 2.05),
        item('wardrobe', 2.1, 0.3, 1.0, 0.6),
      ], l: 2.4));
      expect(codes(tight), contains('bed_blocked'));
      final open = checkLayout(plan([item('bed', 0.3, 0.5, 1.6, 2.05)], l: 4));
      expect(codes(open), contains('bed_ok'));
    });
  });

  group('walkways', () {
    test('a narrow gap between two big pieces in the middle is flagged with its size', () {
      final r = checkLayout(plan([item('sofa', 1, 1.5, 2.1, 0.9), item('dining table', 1, 2.7, 1.4, 0.9)]));
      final gap = r.checks.firstWhere((c) => c.code == 'tight_gap');
      expect(gap.params['gap'], 30);
    });

    test('two pieces side by side along the same wall are not a walkway problem', () {
      final r = checkLayout(plan([item('sofa', 0.2, 0, 2.1, 0.9), item('cabinet', 2.5, 0, 1.0, 0.9)]));
      expect(codes(r), isNot(contains('tight_gap')));
    });

    test('furniture that walls off a corner is reported as cut off', () {
      // A row of wardrobes across the room leaves the back strip unreachable.
      final r = checkLayout(plan([
        item('wardrobe', 0, 1.0, 1.5, 0.6),
        item('wardrobe', 1.5, 1.0, 1.5, 0.6),
        item('wardrobe', 3.0, 1.0, 1.5, 0.6),
        item('wardrobe', 4.5, 1.0, 0.5, 0.6),
      ], l: 5, w: 4));
      expect(codes(r), contains('cut_off'));
      // The row of wardrobes walls off the back strip, which is the top of the plan.
      expect(r.checks.firstWhere((c) => c.code == 'cut_off').params['where'], 'top');
    });

    test('an empty-ish room passes the path check', () {
      expect(codes(checkLayout(plan([item('sofa', 1, 0, 2.1, 0.9)]))), contains('path_ok'));
    });
  });

  group('crowding and score', () {
    test('more than 60% of the floor used is a warning', () {
      final r = checkLayout(plan([item('bed', 0, 0, 2.0, 1.5), item('wardrobe', 2.1, 0, 0.9, 0.9)], l: 3, w: 2));
      expect(codes(r), contains('crowded'));
    });

    test('a sensible living room scores 100 and nothing is wrong', () {
      final r = checkLayout(plan([
        item('sofa', 1.5, 0, 2.1, 0.9),
        item('coffee table', 1.95, 1.3, 1.1, 0.6),
        item('tv stand', 1.7, 3.4, 1.6, 0.45),
        item('rug', 1.3, 1.0, 2.5, 1.7),
      ], l: 5.5, w: 4));
      expect(r.hasProblems, isFalse, reason: codes(r).join(','));
      expect(r.score, 100);
    });

    test('score never goes below 0', () {
      final many = [for (var i = 0; i < 12; i++) item('sofa', 1, 1, 2, 1)];
      expect(checkLayout(plan(many)).score, 0);
    });

    test('statusOf is null for a piece no check mentions', () {
      final r = checkLayout(plan([item('sofa', 1, 0, 2.1, 0.9), item('potted plant', 4.5, 3.5, 0.4, 0.4)]));
      expect(r.statusOf(1), isNull);
    });
  });

  group('doors and windows', () {
    LayoutOpening door(String wall, double offset, [double w = 0.9]) =>
        LayoutOpening(kind: 'door', wall: wall, offsetM: offset, widthM: w);
    LayoutOpening win(String wall, double offset, [double w = 1.5]) =>
        LayoutOpening(kind: 'window', wall: wall, offsetM: offset, widthM: w);
    LayoutPlan withOpenings(List<LayoutItem> items, List<LayoutOpening> openings) =>
        LayoutPlan(roomLengthM: 5, roomWidthM: 4, items: items, openings: openings);

    test('furniture in the swing of a door is an error that names the piece', () {
      final r = checkLayout(withOpenings([item('sofa', 0.5, 0.1, 2.1, 0.9)], [door('top', 1.0)]));
      final blocked = r.checks.firstWhere((c) => c.code == 'door_blocked');
      expect(blocked.status, CheckStatus.error);
      expect(blocked.params['item'], 'sofa');
      expect(r.statusOf(0), CheckStatus.error);
    });

    test('a clear door passes', () {
      final r = checkLayout(withOpenings([item('sofa', 1.5, 3.0, 2.1, 0.9)], [door('top', 1.0)]));
      expect(codes(r), contains('door_ok'));
      expect(codes(r), isNot(contains('door_blocked')));
    });

    test('the swing is on the right side for every wall', () {
      for (final (wall, x, y) in [('top', 1.0, 0.1), ('bottom', 1.0, 3.2), ('left', 0.1, 1.0), ('right', 4.2, 1.0)]) {
        final r = checkLayout(withOpenings([item('armchair', x, y, 0.85, 0.85)], [door(wall, 1.0)]));
        expect(codes(r), contains('door_blocked'), reason: wall);
      }
    });

    test('a piece beside the door, outside its swing, is fine', () {
      final r = checkLayout(withOpenings([item('armchair', 2.5, 0.1, 0.85, 0.85)], [door('top', 1.0)]));
      expect(codes(r), isNot(contains('door_blocked')));
    });

    test('a rug under a door swing is fine (you can walk on it)', () {
      final r = checkLayout(withOpenings([item('rug', 0.5, 0.1, 2.0, 1.4)], [door('top', 1.0)]));
      expect(codes(r), isNot(contains('door_blocked')));
    });

    test('a wardrobe in front of a window is a warning, a sofa or bed is not', () {
      final blocked = checkLayout(withOpenings([item('wardrobe', 1.0, 0, 1.5, 0.6)], [win('top', 1.0)]));
      expect(codes(blocked), contains('window_blocked'));
      expect(blocked.checks.firstWhere((c) => c.code == 'window_blocked').status, CheckStatus.warning);
      final fine = checkLayout(withOpenings([item('sofa', 1.0, 0, 2.1, 0.9)], [win('top', 1.0)]));
      expect(codes(fine), contains('window_ok'));
      expect(codes(fine), isNot(contains('window_blocked')));
    });

    test('a wardrobe beside the window, not in front of it, is fine', () {
      final r = checkLayout(withOpenings([item('wardrobe', 3.0, 0, 1.5, 0.6)], [win('top', 1.0)]));
      expect(codes(r), isNot(contains('window_blocked')));
    });

    test('no doors or windows means no door or window checks at all', () {
      final r = checkLayout(plan([item('sofa', 1, 0, 2.1, 0.9)]));
      expect(codes(r).where((c) => c.startsWith('door_') || c.startsWith('window_')), isEmpty);
    });

    test('plans from older records (no openings key) still load', () {
      final p = LayoutPlan.fromJson({'room_length_m': 5, 'room_width_m': 4, 'items': []});
      expect(p.openings, isEmpty);
    });

    test('openings survive a round trip through JSON', () {
      final original = withOpenings([], [door('left', 1.25), win('top', 0.5, 2.0)]);
      final back = LayoutPlan.fromJson(original.toJson());
      expect([for (final o in back.openings) (o.kind, o.wall, o.offsetM, o.widthM)],
          [('door', 'left', 1.25, 0.9), ('window', 'top', 0.5, 2.0)]);
    });
  });
}
