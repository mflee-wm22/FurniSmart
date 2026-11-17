import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Quick checks on a room photo before it is sent, so the user can retake a bad one
/// instead of getting wrong colours or missed furniture.
///
/// Measured on a 256 px grey copy. Thresholds come from 200 test photos and the
/// owner's own phone photos (backend/eval):
/// * sharpness = variance of the Laplacian. Sharp photos: 5th percentile ~250; the
///   owner's empty rooms (little texture) 136-185; the same photos blurred by
///   1.5 px: median ~19. Below [blurBelow] = blurry.
/// * brightness = mean grey level. 1st percentile of normal photos ~58.
enum PhotoIssue { dark, bright, blurry, portrait }

class PhotoCheck {
  const PhotoCheck({required this.width, required this.height, required this.issues});
  final int width;
  final int height;
  final List<PhotoIssue> issues;

  static const blurBelow = 40.0;
  static const darkBelow = 55.0;
  static const brightAbove = 225.0;

  /// Runs off the UI thread. Null if the bytes cannot be decoded.
  static Future<PhotoCheck?> run(Uint8List bytes) => compute(_check, bytes);
}

PhotoCheck? _check(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  return checkImage(decoded);
}

@visibleForTesting
PhotoCheck checkImage(img.Image decoded) {
  final small = img.grayscale(decoded.width >= decoded.height
      ? img.copyResize(decoded, width: decoded.width > 256 ? 256 : decoded.width, interpolation: img.Interpolation.average)
      : img.copyResize(decoded, height: decoded.height > 256 ? 256 : decoded.height, interpolation: img.Interpolation.average));
  final w = small.width, h = small.height;
  final grey = List<double>.filled(w * h, 0);
  var sum = 0.0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final v = small.getPixel(x, y).r.toDouble();
      grey[y * w + x] = v;
      sum += v;
    }
  }
  final mean = sum / (w * h);

  // Variance of the 4-neighbour Laplacian over the inner pixels.
  var n = 0, s = 0.0, s2 = 0.0;
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final i = y * w + x;
      final lap = grey[i - 1] + grey[i + 1] + grey[i - w] + grey[i + w] - 4 * grey[i];
      s += lap;
      s2 += lap * lap;
      n++;
    }
  }
  final variance = n == 0 ? 0.0 : s2 / n - (s / n) * (s / n);

  final issues = <PhotoIssue>[
    if (mean < PhotoCheck.darkBelow) PhotoIssue.dark,
    if (mean > PhotoCheck.brightAbove) PhotoIssue.bright,
    // A very dark photo also has little detail: report only "dark" for it.
    if (variance < PhotoCheck.blurBelow && mean >= PhotoCheck.darkBelow) PhotoIssue.blurry,
    if (decoded.height > decoded.width * 1.2) PhotoIssue.portrait,
  ];
  return PhotoCheck(width: decoded.width, height: decoded.height, issues: issues);
}
