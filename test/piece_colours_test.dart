import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/data/models/piece_colours.dart';
import 'package:furnismart/data/models/recommendations.dart';

void main() {
  test('every piece gets the colour the 3D view gives it (v1.29)', () {
    final colours = PieceColours.fromJson({
      'photo': {'f1': '#963C28'},
      'style': {'chair': '#8FA9B8'},
      'defaults': {'sofa': '#7D8A96', 'chair': '#A0522D', 'lamp': '#E8DCC0'},
      'fallback': '#A0A0A0',
    });
    const sofa = LayoutItem(furnitureType: 'sofa', xM: 0, yM: 0, widthM: 2, depthM: 0.9, suggested: false, photoId: 'f1');
    const chair = LayoutItem(furnitureType: 'chair', xM: 0, yM: 0, widthM: 0.5, depthM: 0.5, suggested: true);
    const lamp = LayoutItem(furnitureType: 'lamp', xM: 0, yM: 0, widthM: 0.4, depthM: 0.4, suggested: false);
    const plant = LayoutItem(furnitureType: 'potted plant', xM: 0, yM: 0, widthM: 0.4, depthM: 0.4, suggested: false);

    expect(colours.of(sofa), '#963C28', reason: 'a photo piece: its colour in the photo');
    expect(colours.fromPhoto(sofa), isTrue);
    expect(colours.of(sofa.withColour('#112233')), '#112233', reason: 'a colour set or the user wins');
    expect(colours.fromPhoto(sofa.withColour('#112233')), isFalse);
    expect(colours.of(chair), '#8FA9B8', reason: "a new piece: the style's colour");
    expect(colours.of(lamp), '#E8DCC0', reason: "otherwise the type's default");
    expect(colours.of(plant), '#A0A0A0');
    // An existing chair does not take the style's colour (only new pieces do).
    expect(colours.of(const LayoutItem(furnitureType: 'chair', xM: 0, yM: 0, widthM: 0.5, depthM: 0.5, suggested: false)),
        '#A0522D');
  });
}
