import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/data/furniture_types.dart';
import 'package:furnismart/features/recommendations/layout/piece_catalog.dart';

void main() {
  test('detectable furniture list matches the backend class names', () {
    final source = File('backend/app/ai/furniture_classes.py').readAsStringSync();
    final names = {
      for (final m in RegExp(r'^\s+\("[a-z ]+",\s*"([a-z ]+)"\),', multiLine: true).allMatches(source)) m.group(1)!,
    };
    expect(names, isNotEmpty);
    expect(detectableFurniture.toSet(), names);
    expect(detectableFurniture.length, names.length, reason: 'no duplicates');
  });

  test('piece sizes match the backend furniture list', () {
    final source = File('backend/app/ai/furniture_classes.py').readAsStringSync();
    final backend = <String, (double, double)>{
      for (final m in RegExp(r'"([a-z ]+)":\s*FurnitureSpec\(([\d.]+),\s*([\d.]+),').allMatches(source))
        m.group(1)!: (double.parse(m.group(2)!), double.parse(m.group(3)!)),
    };
    expect(backend, isNotEmpty);
    for (final entry in pieceCatalog.entries) {
      expect(backend[entry.key], entry.value, reason: '${entry.key} differs from the backend');
    }
  });
}
