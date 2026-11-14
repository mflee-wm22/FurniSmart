import 'package:flutter/material.dart';

/// Parses "#RRGGBB" (as sent by the backend) into a [Color].
Color colorFromHex(String hex) {
  final cleaned = hex.replaceFirst('#', '');
  final value = int.tryParse(cleaned, radix: 16);
  if (cleaned.length != 6 || value == null) return Colors.grey;
  return Color(0xFF000000 | value);
}

/// Black or white text, whichever is readable on [background].
Color onColour(Color background) =>
    background.computeLuminance() > 0.45 ? Colors.black87 : Colors.white;
