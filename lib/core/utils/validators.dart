import '../../l10n/l10n.dart';

/// Form validators. Each returns a translated error message, or null when valid.
/// Pass `context.l10n` as [t].
class Validators {
  Validators._();

  static final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  static String? email(AppLocalizations t, String? v) {
    final value = v?.trim() ?? '';
    if (value.isEmpty) return t.valEmailRequired;
    if (!_email.hasMatch(value)) return t.valEmailInvalid;
    return null;
  }

  /// Supabase's default minimum is 6; we require 8 with a letter and a digit.
  static String? password(AppLocalizations t, String? v) {
    final value = v ?? '';
    if (value.length < 8) return t.valPasswordLength;
    if (!RegExp(r'[A-Za-z]').hasMatch(value) || !RegExp(r'\d').hasMatch(value)) {
      return t.valPasswordMix;
    }
    return null;
  }

  static String? loginPassword(AppLocalizations t, String? v) =>
      (v == null || v.isEmpty) ? t.valPasswordRequired : null;

  /// RSW3 UD2 A1. Empty is allowed (size is then estimated from the photo).
  /// Same 0.1-50 m range as the backend (backend/app/schemas.py RecommendationRequest).
  static String? optionalRoomDimension(AppLocalizations t, String? v) {
    final text = (v ?? '').trim();
    if (text.isEmpty) return null;
    final value = double.tryParse(text.replaceAll(',', '.'));
    if (value == null || value < 0.1 || value > 50) return t.valDimension;
    return null;
  }

  /// Accepts "3,5" as well as "3.5". Returns null for an empty field.
  static double? parseDimension(String v) {
    final text = v.trim();
    return text.isEmpty ? null : double.parse(text.replaceAll(',', '.'));
  }
}
