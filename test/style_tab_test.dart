import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/data/models/room_analysis.dart';
import 'package:furnismart/features/recommendations/widgets/style_tab.dart';

RoomAnalysis _room(List<String> classes) => RoomAnalysis.fromJson({
      'id': 'a1', 'title': 'Room', 'image_url': '', 'image_width': 400, 'image_height': 300,
      'is_empty_room': classes.isEmpty, 'is_saved': true, 'dominant_colours': [], 'wall_colour': null,
      'floor_colour': null, 'created_at': '2026-11-28T08:00:00Z',
      'detected_furniture': [
        for (final (i, c) in classes.indexed)
          {'id': 'f$i', 'class_name': c, 'bbox_x': 10, 'bbox_y': 10, 'bbox_width': 50, 'bbox_height': 50,
           'confidence_score': 0.9, 'recolorable': true},
      ],
    });

void main() {
  test('the style list only has the furniture this room has: in the photo or on its plan', () {
    const plan = LayoutPlan(roomLengthM: 4, roomWidthM: 3.5, items: [
      LayoutItem(furnitureType: 'bookshelf', xM: 0, yM: 0, widthM: 0.9, depthM: 0.35, suggested: true),
    ]);
    expect(roomFurnitureTypes(_room(['sofa', 'chair', 'chair']), plan), {'sofa', 'chair', 'bookshelf'});
    expect(roomFurnitureTypes(_room(['bed']), null), {'bed'});
  });

  test('an empty room without a plan shows the usual living-room pieces', () {
    expect(roomFurnitureTypes(_room([]), null), containsAll(['sofa', 'coffee table']));
  });
}
