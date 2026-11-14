/// Form validators. Each returns an error message, or null when valid.
class Validators {
  Validators._();

  static final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  static String? email(String? v) {
    final value = v?.trim() ?? '';
    if (value.isEmpty) return 'Please enter your email.';
    if (!_email.hasMatch(value)) return 'Please enter a valid email address.';
    return null;
  }

  /// Supabase's default minimum is 6; we require 8 with a letter and a digit.
  static String? password(String? v) {
    final value = v ?? '';
    if (value.length < 8) return 'Password must be at least 8 characters.';
    if (!RegExp(r'[A-Za-z]').hasMatch(value) || !RegExp(r'\d').hasMatch(value)) {
      return 'Password must contain at least one letter and one number.';
    }
    return null;
  }

  static String? loginPassword(String? v) =>
      (v == null || v.isEmpty) ? 'Please enter your password.' : null;

  /// RSW3 UD2 A1: numeric and greater than 0. Same 0.1-50 m range as the
  /// backend (backend/app/schemas.py RecommendationRequest).
  static String? roomDimension(String? v) {
    final value = double.tryParse((v ?? '').trim().replaceAll(',', '.'));
    if (value == null || value < 0.1 || value > 50) {
      return 'Please enter valid numeric room dimensions greater than 0 meters.';
    }
    return null;
  }

  static double parseDimension(String v) => double.parse(v.trim().replaceAll(',', '.'));
}
