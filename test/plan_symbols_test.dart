import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/features/recommendations/layout/furniture_symbol.dart';
import 'package:furnismart/features/recommendations/layout/geometry.dart';

LayoutItem piece(String type, double x, double y, double w, double d) =>
    LayoutItem(furnitureType: type, xM: x, yM: y, widthM: w, depthM: d, suggested: false);

void main() {
  const length = 4.0, width = 3.5;

  test('a sofa against the back wall turns its back to it', () {
    final items = [piece('sofa', 1, 0, 2.1, 0.9)];
    expect(pieceBack(items, 0, length, width), Wall.top);
  });

  test('a rotated sofa by the right wall backs onto the right wall', () {
    final items = [piece('sofa', 3.1, 1.0, 0.9, 2.1)];
    expect(pieceBack(items, 0, length, width), Wall.right);
  });

  test('a long piece never backs onto a wall along its short side', () {
    // Nearest wall is the top (0.05 m), but the sofa is turned so its back must be left or right.
    final items = [piece('sofa', 0.4, 0.05, 0.9, 2.1)];
    expect(pieceBack(items, 0, length, width), Wall.left);
  });

  test('a bed puts its headboard on the nearest wall along its width', () {
    final items = [piece('bed', 1.2, 1.45, 1.6, 2.05)];
    expect(pieceBack(items, 0, length, width), Wall.bottom);
  });

  test('a sofa in the middle of the room faces the TV', () {
    final items = [piece('sofa', 1, 1.6, 2.1, 0.9), piece('tv stand', 1.2, 0, 1.6, 0.45)];
    expect(pieceBack(items, 0, length, width), Wall.bottom);
  });

  test('a chair faces the desk it stands at', () {
    final items = [piece('desk', 1, 0, 1.2, 0.6), piece('chair', 1.35, 0.7, 0.5, 0.5)];
    expect(pieceBack(items, 1, length, width), Wall.bottom);
  });

  testWidgets('every furniture symbol paints in every direction', (tester) async {
    const types = ['sofa', 'armchair', 'chair', 'bed', 'dining table', 'coffee table', 'side table', 'desk',
        'wardrobe', 'cabinet', 'bookshelf', 'tv stand', 'lamp', 'rug', 'potted plant', 'refrigerator', 'ottoman',
        'unknown'];
    await tester.pumpWidget(MaterialApp(
      home: Wrap(children: [
        for (final type in types)
          for (final wall in Wall.values)
            SizedBox(
              width: 60,
              height: 30,
              child: CustomPaint(painter: FurnitureSymbolPainter(type: type, back: wall, colour: Colors.black)),
            ),
      ]),
    ));
    expect(tester.takeException(), isNull);
  });
}
