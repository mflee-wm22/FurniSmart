import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/features/recommendations/layout/geometry.dart';
import 'package:furnismart/features/recommendations/layout/layout_checker.dart';
import 'package:furnismart/features/recommendations/layout/layout_planner.dart';
import 'package:furnismart/features/recommendations/layout/piece_catalog.dart';

LayoutItem piece(String type, {bool suggested = false}) {
  final (a, d) = pieceCatalog[type]!;
  return LayoutItem(furnitureType: type, xM: 0, yM: 0, widthM: a, depthM: d, suggested: suggested);
}

LayoutOpening door(String wall, double offset, [double width = 0.9]) =>
    LayoutOpening(kind: 'door', wall: wall, offsetM: offset, widthM: width);

LayoutOpening window(String wall, double offset, [double width = 1.5]) =>
    LayoutOpening(kind: 'window', wall: wall, offsetM: offset, widthM: width);

LayoutPlan room(double l, double w, List<String> types, {List<LayoutOpening> openings = const []}) =>
    LayoutPlan(roomLengthM: l, roomWidthM: w, items: [for (final t in types) piece(t)], openings: openings);

LayoutItem find(ArrangeResult r, String type) => r.items.firstWhere((i) => i.furnitureType == type);

Iterable<String> codes(LayoutReport r) => r.checks.map((c) => c.code);

/// The invariants every arrangement must satisfy, whatever the room.
void expectSound(LayoutPlan input, ArrangeResult result) {
  final arranged = input.withItems(result.items);
  for (final i in result.items) {
    expect(i.xM, greaterThanOrEqualTo(-1e-6), reason: '${i.furnitureType} left of the room');
    expect(i.yM, greaterThanOrEqualTo(-1e-6), reason: '${i.furnitureType} above the room');
    expect(i.xM + i.widthM, lessThanOrEqualTo(input.roomLengthM + 1e-6), reason: '${i.furnitureType} right of the room');
    expect(i.yM + i.depthM, lessThanOrEqualTo(input.roomWidthM + 1e-6), reason: '${i.furnitureType} below the room');
  }
  final report = checkLayout(arranged);
  expect(codes(report), isNot(contains('overlap')), reason: 'pieces overlap');
  expect(codes(report), isNot(contains('door_blocked')), reason: 'a door cannot open');
  expect(result.items.length + result.unplaced.length, input.items.length, reason: 'no piece may vanish silently');
}

void main() {
  group('living room', () {
    final input = room(5, 4, ['sofa', 'coffee table', 'tv stand', 'armchair', 'rug', 'potted plant', 'lamp', 'side table'],
        openings: [door('top', 3.6)]);
    final result = arrangeLayout(input);

    test('is sound and nothing is left out', () {
      expectSound(input, result);
      expect(result.unplaced, isEmpty);
    });

    test('sofa is not on the door wall, TV is opposite it', () {
      final sofa = find(result, 'sofa'), tv = find(result, 'tv stand');
      expect(sofa.yM, greaterThan(2), reason: 'the top wall has the door, so the sofa goes to the bottom wall');
      expect(tv.yM, lessThan(1), reason: 'TV stand on the opposite (top) wall');
    });

    test('coffee table is 40 cm in front of the sofa, centred on it', () {
      final sofa = find(result, 'sofa'), table = find(result, 'coffee table');
      expect(sofa.yM - (table.yM + table.depthM), closeTo(0.4, 0.06));
      expect((table.xM + table.widthM / 2) - (sofa.xM + sofa.widthM / 2), closeTo(0, 0.15));
    });

    test('the arrangement passes the same checks the user sees, with a high score', () {
      final report = checkLayout(input.withItems(result.items));
      expect(report.errors, 0);
      expect(report.score, greaterThanOrEqualTo(80), reason: codes(report).join(','));
      expect(codes(report), containsAll(['tv_ok', 'coffee_ok', 'door_ok']));
    });

    test('explains itself', () {
      final c = result.notes.map((n) => n.code).toList();
      expect(c, containsAll(['sofa_wall', 'tv_opposite', 'coffee_front', 'rug_under', 'door_clear']));
      expect(result.notes.firstWhere((n) => n.code == 'sofa_wall').params['wall'], 'bottom');
    });

    test('the rug lies under the coffee table', () {
      final rug = find(result, 'rug'), table = find(result, 'coffee table');
      expect(Box.of(rug).overlapArea(Box.of(table)), closeTo(table.widthM * table.depthM, 0.05));
    });
  });

  group('living room seats and tables (v1.31)', () {
    test('a second coffee table goes at the end of the sofa, not stacked in front of the first', () {
      final input = room(5, 4, ['sofa', 'coffee table', 'coffee table', 'tv stand'], openings: [door('top', 3.6)]);
      final result = arrangeLayout(input);
      expectSound(input, result);
      final sofa = Box.of(find(result, 'sofa'));
      final tables = result.items.where((i) => i.furnitureType == 'coffee table').map(Box.of).toList();
      expect(tables, hasLength(2));
      final front = tables.firstWhere((t) => t.y2 <= sofa.y + 1e-6);
      final side = tables.firstWhere((t) => t != front);
      expect(sofa.y - front.y2, closeTo(0.4, 0.06), reason: 'the first one is in front of the sofa');
      expect(side.gapTo(sofa), lessThan(0.1), reason: 'the other one is right beside the sofa');
      expect(side.y2, closeTo(4, 1e-6), reason: 'against the sofa wall, at its end');
      expect(side.w * side.d, lessThanOrEqualTo(0.25 + 1e-6), reason: 'side-table size, not a second big table');
      expect(result.notes.map((n) => n.code), contains('side_table_beside'));
    });

    test('a chair in a living room (no table or desk) is a seat by the coffee table, not in a corner', () {
      final input = room(5, 4, ['sofa', 'coffee table', 'tv stand', 'chair'], openings: [door('top', 3.6)]);
      final result = arrangeLayout(input);
      expectSound(input, result);
      final chair = Box.of(find(result, 'chair')), table = Box.of(find(result, 'coffee table'));
      expect(chair.gapTo(table), lessThan(0.35));
      expect(result.notes.map((n) => n.code), contains('chair_side'));
    });

    test('a single sofa goes beside the coffee table', () {
      final input = room(5, 4, ['sofa', 'coffee table', 'armchair'], openings: [door('top', 3.6)]);
      final result = arrangeLayout(input);
      expect(Box.of(find(result, 'armchair')).gapTo(Box.of(find(result, 'coffee table'))), lessThan(0.35));
    });
  });

  group('bedroom', () {
    final input = room(4, 3.5, ['bed', 'wardrobe', 'desk', 'chair', 'side table', 'lamp'],
        openings: [door('left', 0.3), window('top', 1.5)]);
    final result = arrangeLayout(input);

    test('is sound', () {
      expectSound(input, result);
      expect(result.unplaced, isEmpty);
    });

    test('the bed head is on a wall without a door, with walking room at the foot', () {
      final bed = find(result, 'bed');
      expect(bed.xM, greaterThan(0.01), reason: 'not on the left wall, which has the door');
      final note = result.notes.firstWhere((n) => n.code == 'bed_wall');
      expect(note.params['wall'], isNot('left'));
      final reach = bed.depthM > bed.widthM ? math.max(bed.xM + bed.widthM, bed.yM + bed.depthM) : 0;
      expect(reach, lessThanOrEqualTo(math.max(4, 3.5)));
    });

    test('the wardrobe does not stand in front of the window', () {
      final wardrobe = find(result, 'wardrobe');
      final zone = windowZone(input.openings[1], 4, 3.5);
      expect(Box.of(wardrobe).overlapArea(zone), 0);
      expect(codes(checkLayout(input.withItems(result.items))), isNot(contains('window_blocked')));
    });

    test('the desk goes next to the window and gets its chair', () {
      final desk = find(result, 'desk'), chair = find(result, 'chair');
      expect(desk.yM, lessThan(0.3), reason: 'on the window wall');
      expect(Box.of(chair).gapTo(Box.of(desk)), lessThan(0.3), reason: 'chair at the desk');
    });
  });

  group('dining room', () {
    final input = room(4.5, 4, ['dining table', 'chair', 'chair', 'chair', 'chair']);
    final result = arrangeLayout(input);

    test('table in the open floor with all four chairs touching it', () {
      expectSound(input, result);
      final table = find(result, 'dining table');
      for (final c in result.items.where((i) => i.furnitureType == 'chair')) {
        expect(Box.of(c).gapTo(Box.of(table)), lessThan(0.02), reason: 'chair at the table');
      }
      expect(result.notes.any((n) => n.code == 'dining_space'), isTrue);
    });
  });

  group('too much furniture', () {
    test('a tiny room reports what did not fit instead of piling it up', () {
      final input = room(2.4, 2.4, ['bed', 'wardrobe', 'sofa', 'dining table', 'desk']);
      final result = arrangeLayout(input);
      expectSound(input, result);
      expect(result.unplaced, isNotEmpty);
      expect(result.notes.where((n) => n.code == 'unplaced'), isNotEmpty);
    });

    test('an empty list gives an empty plan', () {
      final result = arrangeLayout(room(4, 3, const []));
      expect(result.items, isEmpty);
      expect(result.notes, isEmpty);
    });
  });

  group('properties', () {
    test('same input, same arrangement', () {
      final input = room(5, 4, ['sofa', 'coffee table', 'tv stand', 'armchair'], openings: [door('top', 1)]);
      final a = arrangeLayout(input), b = arrangeLayout(input);
      expect([for (final i in a.items) i.toJson()], [for (final i in b.items) i.toJson()]);
    });

    test('pieces keep their real size, even a custom one, and doors/windows are untouched', () {
      final big = LayoutItem(furnitureType: 'sofa', xM: 0, yM: 0, widthM: 2.6, depthM: 1.0, suggested: true);
      final input = LayoutPlan(roomLengthM: 5, roomWidthM: 4, items: [big], openings: [door('top', 2)]);
      final result = arrangeLayout(input);
      final sofa = result.items.single;
      expect({sofa.widthM, sofa.depthM}, {2.6, 1.0});
      expect(sofa.suggested, isTrue);
    });

    test('a piece the user had rotated is still placed with its back to the wall', () {
      final rotated = LayoutItem(furnitureType: 'wardrobe', xM: 1, yM: 1, widthM: 0.6, depthM: 1.5, suggested: false);
      final input = LayoutPlan(roomLengthM: 4, roomWidthM: 3, items: [rotated]);
      final w = find(arrangeLayout(input), 'wardrobe');
      final nearestWall = [w.xM, w.yM, 4 - (w.xM + w.widthM), 3 - (w.yM + w.depthM)].reduce(math.min);
      expect(nearestWall, closeTo(0, 1e-6));
    });

    test('random rooms: never overlapping, never blocking a door, never outside, never losing a piece', () {
      final rng = math.Random(20261116);
      final types = pieceCatalog.keys.toList();
      const walls = ['top', 'right', 'bottom', 'left'];
      for (var n = 0; n < 250; n++) {
        final l = 2.2 + rng.nextDouble() * 6, w = 2.2 + rng.nextDouble() * 5;
        final openings = <LayoutOpening>[
          for (var k = 0; k < rng.nextInt(3); k++)
            () {
              final wall = walls[rng.nextInt(4)];
              final run = (wall == 'top' || wall == 'bottom') ? l : w;
              final width = 0.8 + rng.nextDouble() * 0.6;
              return LayoutOpening(
                  kind: rng.nextBool() ? 'door' : 'window', wall: wall, offsetM: rng.nextDouble() * (run - width), widthM: width);
            }(),
        ];
        final count = 1 + rng.nextInt(10);
        final input = room(l, w, [for (var k = 0; k < count; k++) types[rng.nextInt(types.length)]], openings: openings);
        expectSound(input, arrangeLayout(input));
      }
    });
  });

  group('more than one layout', () {
    test('a living room gets several different, sound layouts with the sofa on different walls', () {
      final input = room(5, 4, ['sofa', 'coffee table', 'tv stand', 'armchair', 'rug', 'lamp'],
          openings: [door('top', 3.6), window('right', 1.2)]);
      final all = arrangeLayouts(input);
      expect(all.length, greaterThanOrEqualTo(3));
      expect(all.first.items.map((i) => '${i.furnitureType}${i.xM}${i.yM}'),
          arrangeLayout(input).items.map((i) => '${i.furnitureType}${i.xM}${i.yM}'), reason: 'the first is the usual one');
      expect({for (final r in all) r.walls['sofa']}.length, greaterThanOrEqualTo(3));
      for (var i = 0; i < all.length; i++) {
        for (var j = i + 1; j < all.length; j++) {
          expect(all[i].items.map((x) => x.toJson()).toList(), isNot(all[j].items.map((x) => x.toJson()).toList()));
        }
      }
      for (final r in all) {
        expectSound(input, r);
        expect(r.unplaced, isEmpty);
      }
    });

    test('a bedroom puts the bed against another wall each time', () {
      final input = room(4, 3.6, ['bed', 'wardrobe', 'side table', 'desk', 'chair'], openings: [door('bottom', 0.2)]);
      final all = arrangeLayouts(input);
      expect(all.length, greaterThanOrEqualTo(2));
      expect({for (final r in all) r.walls['bed']}.length, greaterThanOrEqualTo(2));
      for (final r in all) {
        expectSound(input, r);
      }
    });

    test('a new piece (a suggested bookshelf) moves too, not only the pieces already in the room (v1.31)', () {
      final input = LayoutPlan(roomLengthM: 5, roomWidthM: 4, openings: [door('top', 3.6)], items: [
        piece('sofa'), piece('coffee table'), piece('tv stand'), piece('bookshelf', suggested: true),
      ]);
      final all = arrangeLayouts(input);
      final spots = {for (final r in all) () { final b = find(r, 'bookshelf'); return '${b.xM.toStringAsFixed(2)},${b.yM.toStringAsFixed(2)}'; }()};
      expect(spots.length, greaterThanOrEqualTo(2), reason: 'the bookshelf is somewhere else in at least one layout');
      for (final r in all) {
        expectSound(input, r);
      }
    });

    test('a room with one small piece has just the one layout', () {
      final input = room(4, 3, ['potted plant']);
      expect(arrangeLayouts(input), hasLength(1));
    });
  });
}
