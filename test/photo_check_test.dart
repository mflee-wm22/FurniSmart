import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/features/analysis/photo_check.dart';
import 'package:image/image.dart' as img;

/// A sharp test scene: stripes and squares of different greys.
img.Image _scene({int w = 400, int h = 300, int base = 120}) {
  final im = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final v = ((x ~/ 7 + y ~/ 9) % 2 == 0) ? base + 50 : base - 50;
      im.setPixelRgb(x, y, v, v, v);
    }
  }
  return im;
}

void main() {
  test('a sharp, well-lit landscape photo has no issues', () {
    expect(checkImage(_scene()).issues, isEmpty);
  });

  test('blurry, dark, bright and portrait photos are flagged', () {
    expect(checkImage(img.gaussianBlur(_scene(), radius: 10)).issues, [PhotoIssue.blurry]);
    expect(checkImage(_scene(base: 52)).issues, contains(PhotoIssue.dark));
    final white = img.Image(width: 400, height: 300)..clear(img.ColorRgb8(245, 245, 245));
    expect(checkImage(white).issues, contains(PhotoIssue.bright));
    expect(checkImage(_scene(w: 300, h: 450)).issues, [PhotoIssue.portrait]);
  });

  test('a dark photo is reported as dark, not also as blurry', () {
    final dark = img.Image(width: 400, height: 300)..clear(img.ColorRgb8(20, 20, 20));
    expect(checkImage(dark).issues, [PhotoIssue.dark]);
  });
}
