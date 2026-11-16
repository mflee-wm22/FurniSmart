/// Sample room, recommendations and product check for the report tests.
library;

import 'package:furnismart/data/models/compatibility_result.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/data/models/room_analysis.dart';

RoomAnalysis sampleRoom({String title = 'Living room', int width = 400, int height = 300}) =>
    RoomAnalysis.fromJson({
      'id': 'a1',
      'title': title,
      'image_url': 'https://example.invalid/room.jpg',
      'image_width': width,
      'image_height': height,
      'is_empty_room': false,
      'is_saved': true,
      'dominant_colours': [
        {'hex_code': '#D8CFC2', 'proportion_pct': 55.0, 'hue': 35.0, 'saturation_pct': 10.0, 'value_pct': 85.0},
        {'hex_code': '#6B4E3D', 'proportion_pct': 30.0, 'hue': 22.0, 'saturation_pct': 43.0, 'value_pct': 42.0},
      ],
      'wall_colour': {'hex_code': '#E6DED2', 'proportion_pct': 40.0, 'hue': 36.0, 'saturation_pct': 9.0, 'value_pct': 90.0},
      'floor_colour': null,
      'detected_furniture': [
        {
          'id': 'f1', 'class_name': 'sofa', 'bbox_x': width * 0.25, 'bbox_y': height * 0.4, 'bbox_width': width * 0.5, 'bbox_height': height / 3,
          'confidence_score': 0.9, 'recolorable': true,
        },
      ],
      'created_at': '2026-11-16T08:00:00Z',
      'room_type': 'living_room',
      'selected_style': 'nordic',
    });

Recommendations sampleRecs() => Recommendations.fromJson({
      'analysis_id': 'a1',
      'room_length_m': 4.0,
      'room_width_m': 3.0,
      'dimensions_estimated': true,
      'space_summary': {
        'room_area_m2': 12.0, 'occupied_area_m2': 3.2, 'remaining_area_m2': 8.8,
        'occupancy_pct': 27.0, 'high_occupancy': false,
      },
      'colour_recommendations': [
        {'rule_type': 'complementary', 'recommended_hex': '#2E5A88', 'source_hex': '#D8CFC2', 'harmony_score': 81},
        {'rule_type': 'neutral', 'recommended_hex': '#F2F0E6', 'source_hex': '#D8CFC2', 'harmony_score': 74},
      ],
      'arrangement_suggestions': [
        {'scenario': 'furnished', 'message': {'code': 'arr.add_lamp', 'params': {}}},
      ],
      'size_suggestions': [],
      'layout': {
        'room_length_m': 4.0,
        'room_width_m': 3.0,
        'items': [
          {'furniture_type': 'sofa', 'x_m': 1.0, 'y_m': 0.0, 'width_m': 2.0, 'depth_m': 0.9, 'status': 'existing'},
          {'furniture_type': 'coffee table', 'x_m': 1.5, 'y_m': 1.3, 'width_m': 1.0, 'depth_m': 0.5, 'status': 'suggested'},
          {'furniture_type': 'rug', 'x_m': 1.0, 'y_m': 1.0, 'width_m': 2.0, 'depth_m': 1.4, 'status': 'suggested'},
        ],
        'openings': [
          {'kind': 'door', 'wall': 'bottom', 'offset_m': 0.2, 'width_m': 0.9},
          {'kind': 'window', 'wall': 'right', 'offset_m': 0.8, 'width_m': 1.2},
        ],
      },
    });

CompatibilityResult sampleCheck() => CompatibilityResult.fromJson({
      'id': 'c1',
      'analysis_id': 'a1',
      'product_image_url': 'https://example.invalid/p.jpg',
      'product_colour': {'hex_code': '#2E5A88', 'proportion_pct': 70.0, 'hue': 210.0, 'saturation_pct': 66.0, 'value_pct': 53.0},
      'product_colours': [
        {'hex_code': '#2E5A88', 'proportion_pct': 70.0, 'score_pct': 82.0, 'matched_room_hex': '#D8CFC2',
         'reason': 'complementary', 'against': 'wall'},
      ],
      'room_effect': {'harmony_before': 70, 'harmony_after': 76, 'main_colours_before': 2, 'main_colours_after': 3},
      'matched_room_hex': '#D8CFC2',
      'compatibility_score_pct': 82.0,
      'has_colour_clash': false,
      'created_at': '2026-11-16T09:00:00Z',
    });
