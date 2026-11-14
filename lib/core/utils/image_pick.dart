import 'package:flutter/services.dart'; // also exports Uint8List
import 'package:image_picker/image_picker.dart';

/// A picked image, already resized/compressed and checked to be JPG or PNG.
class PickedImage {
  const PickedImage({required this.bytes, required this.filename});
  final Uint8List bytes;
  final String filename;
}

class ImagePickFailure implements Exception {
  const ImagePickFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Wraps image_picker with the RSW3 UD1 rules:
/// * A1: permission denied   -> clear message pointing to system settings
/// * A2: corrupt/unsupported -> "Invalid image format..."
/// * Step 4: "optimizes resolution" -> max 1600 px, JPEG quality 85
class ImagePick {
  ImagePick._();

  static final _picker = ImagePicker();
  static const permissionMessage =
      'Camera/gallery permission required. Please enable permissions in system settings.';
  static const invalidFormatMessage = 'Invalid image format. Please select a valid JPG or PNG file.';

  /// Returns null if the user cancelled.
  static Future<PickedImage?> pick(ImageSource source) async {
    final XFile? file;
    try {
      file = await _picker.pickImage(source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
    } on PlatformException catch (e) {
      if (e.code.contains('access_denied') || e.code.contains('permission')) {
        throw const ImagePickFailure(permissionMessage);
      }
      throw const ImagePickFailure(invalidFormatMessage);
    }
    if (file == null) return null;

    final bytes = await file.readAsBytes();
    final ext = _formatOf(bytes);
    if (ext == null) throw const ImagePickFailure(invalidFormatMessage);
    return PickedImage(bytes: bytes, filename: 'upload.$ext');
  }

  /// Detects the real format from magic bytes (not the file name).
  static String? _formatOf(Uint8List b) {
    if (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) return 'jpg';
    if (b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return 'png';
    return null;
  }
}
