import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/network/api_exception.dart';
import 'package:furnismart/core/utils/colour_utils.dart';
import 'package:furnismart/core/utils/validators.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/data/models/room_analysis.dart';

void main() {
  group('Validators.roomDimension (RSW3 UD2 A1)', () {
    test('accepts positive numbers, including comma decimals', () {
      expect(Validators.roomDimension('3.5'), isNull);
      expect(Validators.roomDimension('3,5'), isNull);
      expect(Validators.parseDimension('3,5'), 3.5);
    });
    test('rejects zero, negative, non-numeric and unrealistic values', () {
      for (final v in ['0', '-2', 'abc', '', '51', '0.001']) {
        expect(Validators.roomDimension(v), isNotNull, reason: v);
      }
    });
  });

  test('password rule requires 8+ chars with a letter and a digit', () {
    expect(Validators.password('abc12345'), isNull);
    expect(Validators.password('abcdefgh'), isNotNull);
    expect(Validators.password('abc1'), isNotNull);
  });

  test('colorFromHex parses #RRGGBB', () {
    expect(colorFromHex('#FF0000').toARGB32(), 0xFFFF0000);
  });

  test('backend error body maps to typed ApiException', () {
    final e = ApiException.fromResponse(422, {
      'error': {'code': 'PRODUCT_NOT_DETECTED', 'message': 'Could not detect furniture subject.'}
    });
    expect(e.code, ApiErrorCode.productNotDetected);
    expect(e.message, 'Could not detect furniture subject.');
  });

  test('RoomAnalysis.fromJson matches the backend contract', () {
    final a = RoomAnalysis.fromJson({
      'id': 'a1',
      'title': 'Living room',
      'image_url': 'https://x/y.jpg',
      'image_width': 1600,
      'image_height': 1200,
      'is_empty_room': false,
      'is_saved': false,
      'dominant_colours': [
        {'hex_code': '#AABBCC', 'proportion_pct': 55.5, 'hue': 210, 'saturation_pct': 17, 'value_pct': 80}
      ],
      'detected_furniture': [
        {'class_name': 'sofa', 'bbox_x': 1, 'bbox_y': 2, 'bbox_width': 3, 'bbox_height': 4, 'confidence_score': 0.9}
      ],
      'created_at': '2026-11-14T10:00:00Z',
    });
    expect(a.dominantColours.single.hue, 210.0);
    expect(a.detectedFurniture.single.className, 'sofa');
  });

  test('Recommendations.fromJson parses all three sections', () {
    final r = Recommendations.fromJson({
      'analysis_id': 'a1',
      'room_length_m': 4,
      'room_width_m': 3,
      'space_summary': {
        'room_area_m2': 12, 'occupied_area_m2': 2, 'remaining_area_m2': 10,
        'occupancy_pct': 16.7, 'high_occupancy': false,
      },
      'colour_recommendations': [
        {'rule_type': 'neutral', 'recommended_hex': '#EEEEEE', 'source_hex': '#AABBCC', 'harmony_score': 80}
      ],
      'arrangement_suggestions': [{'scenario': 'furnished', 'message': 'Add a coffee table.'}],
      'size_suggestions': [
        {'furniture_type': 'sofa', 'size_label': '2-seater sofa', 'max_length_m': 1.6,
         'max_width_m': 0.9, 'fits': true, 'message': 'Fits.'}
      ],
    });
    expect(r.colourRecommendations.single.ruleType, HarmonyRule.neutral);
    expect(r.sizeSuggestions.single.fits, isTrue);
  });
}
