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

/// "#RRGGBB" for [colour] (the format the backend expects).
String hexFromColor(Color colour) {
  int c(double v) => (v * 255).round().clamp(0, 255);
  final digits = [c(colour.r), c(colour.g), c(colour.b)].map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '#${digits.toUpperCase()}';
}
