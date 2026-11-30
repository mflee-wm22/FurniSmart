import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/network/api_exception.dart';
import 'package:furnismart/core/utils/colour_utils.dart';
import 'package:furnismart/core/utils/validators.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/data/models/room_analysis.dart';
import 'package:furnismart/l10n/l10n.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final zhHant = lookupAppLocalizations(const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'));
  final ms = lookupAppLocalizations(const Locale('ms'));

  group('Validators.optionalRoomDimension (RSW3 UD2 A1)', () {
    test('accepts empty and positive numbers, including comma decimals', () {
      expect(Validators.optionalRoomDimension(en, ''), isNull);
      expect(Validators.optionalRoomDimension(en, '3.5'), isNull);
      expect(Validators.optionalRoomDimension(en, '3,5'), isNull);
      expect(Validators.parseDimension('3,5'), 3.5);
      expect(Validators.parseDimension('  '), isNull);
    });
    test('rejects zero, negative, non-numeric and unrealistic values', () {
      for (final v in ['0', '-2', 'abc', '51', '0.001']) {
        expect(Validators.optionalRoomDimension(en, v), en.valDimension, reason: v);
      }
    });
  });

  test('password rule requires 8+ chars with a letter and a digit', () {
    expect(Validators.password(en, 'abc12345'), isNull);
    expect(Validators.password(en, 'abcdefgh'), en.valPasswordMix);
    expect(Validators.password(en, 'abc1'), en.valPasswordLength);
  });

  test('colorFromHex parses #RRGGBB', () {
    expect(colorFromHex('#FF0000').toARGB32(), 0xFFFF0000);
  });

  test('API errors are shown in the user language, not the server English', () {
    const e = ApiException(ApiErrorCode.productNotDetected, 'Could not detect furniture subject.');
    expect(zhHant.apiError(e), zhHant.errProductNotDetected);
    expect(zhHant.apiError(e), isNot(contains('Could not')));
  });

  group('message codes', () {
    test('every known code produces text in every language', () {
      const samples = <String, Map<String, dynamic>>{
        'arr.sofa_coffee_table': {'furniture': 'sofa', 'side': 'left'},
        'arr.dining_add_chairs': {'count': 2},
        'size.fits': {'size': 'sofa_2_seater', 'length': 1.6, 'width': 0.9, 'walkway_cm': 60},
        'size.no_space': {'furniture': 'wardrobe'},
        'size.extra': {'size': 'side_table', 'length': 0.5, 'width': 0.5},
        'arr.empty_start': {},
      };
      for (final t in [en, ms, zhHant]) {
        for (final entry in samples.entries) {
          expect(t.message(entry.key, entry.value), isNotEmpty, reason: '${t.localeName} ${entry.key}');
        }
      }
    });

    test('params are inserted and translated', () {
      final text = en.message('size.fits', {'size': 'sofa_2_seater', 'length': 1.6, 'width': 0.9, 'walkway_cm': 60});
      expect(text, contains('2-seater sofa'));
      expect(text, contains('1.60'));
      // v1.32 extras: the size key is a real name, not the raw key.
      for (final key in ['side_table', 'armchair_single', 'rug_medium', 'rug_small', 'floor_lamp', 'plant_floor']) {
        expect(zhHant.message('size.extra', {'size': key, 'length': 0.5, 'width': 0.5}), isNot(contains(key)));
      }
      expect(zhHant.message('arr.sofa_coffee_table', {'furniture': 'sofa', 'side': 'left'}),
          contains(zhHant.furnSofa));
    });

    test('old records show their saved English text; unknown codes show nothing', () {
      expect(zhHant.message('legacy.text', {'text': 'Old tip'}), 'Old tip');
      expect(en.message('arr.from_a_future_version', {}), '');
    });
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
      'wall_colour': {'hex_code': '#F0F0F0', 'proportion_pct': 90, 'hue': 0, 'saturation_pct': 0, 'value_pct': 94},
      'floor_colour': null,
      'detected_furniture': [
        {
          'id': 'f1', 'class_name': 'sofa', 'bbox_x': 1, 'bbox_y': 2, 'bbox_width': 3, 'bbox_height': 4,
          'confidence_score': 0.9, 'recolorable': true,
        }
      ],
      'created_at': '2026-11-14T10:00:00Z',
    });
    expect(a.dominantColours.single.hue, 210.0);
    expect(a.wallColour?.hexCode, '#F0F0F0');
    expect(a.floorColour, isNull);
    expect(a.detectedFurniture.single.recolorable, isTrue);
  });

  test('Recommendations.fromJson parses layout, codes and estimated flag', () {
    final r = Recommendations.fromJson({
      'analysis_id': 'a1',
      'room_length_m': 4,
      'room_width_m': 3,
      'dimensions_estimated': true,
      'space_summary': {
        'room_area_m2': 12, 'occupied_area_m2': 2, 'remaining_area_m2': 10,
        'occupancy_pct': 16.7, 'high_occupancy': false,
      },
      'colour_recommendations': [
        {'rule_type': 'neutral', 'recommended_hex': '#EEEEEE', 'source_hex': '#AABBCC', 'harmony_score': 80}
      ],
      'arrangement_suggestions': [
        {'scenario': 'furnished', 'message': {'code': 'arr.add_plant', 'params': {}}}
      ],
      'size_suggestions': [
        {
          'furniture_type': 'sofa', 'size_label': 'sofa_2_seater', 'max_length_m': 1.6, 'max_width_m': 0.9,
          'fits': true, 'message': {'code': 'size.fits', 'params': {'size': 'sofa_2_seater'}},
        }
      ],
      'layout': {
        'room_length_m': 4, 'room_width_m': 3,
        'items': [
          {'furniture_type': 'sofa', 'x_m': 1, 'y_m': 0, 'width_m': 2.1, 'depth_m': 0.9, 'status': 'existing'},
          {'furniture_type': 'coffee table', 'x_m': 1.5, 'y_m': 1.4, 'width_m': 1, 'depth_m': 0.5, 'status': 'suggested'},
        ],
      },
    });
    expect(r.dimensionsEstimated, isTrue);
    expect(r.arrangementSuggestions.single.message.code, 'arr.add_plant');
    expect(r.layout!.items.where((i) => i.suggested).single.furnitureType, 'coffee table');
  });
}
