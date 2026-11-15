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
}
