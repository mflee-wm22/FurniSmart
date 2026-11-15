import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/features/recommendations/layout/layout_check_text.dart';
import 'package:furnismart/features/recommendations/layout/layout_checker.dart';
import 'package:furnismart/features/recommendations/layout/layout_note_text.dart';
import 'package:furnismart/features/recommendations/layout/layout_planner.dart';
import 'package:furnismart/l10n/l10n.dart';

void main() {
  final locales = {
    'en': const Locale('en'),
    'ms': const Locale('ms'),
    'zh': const Locale('zh'),
    'zh_Hant': const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  };

  // Every check code the checker can produce, with the params it sends.
  const checks = [
    LayoutCheck('overlap', CheckStatus.error, params: {'a': 'sofa', 'b': 'bed'}),
    LayoutCheck('against_wall', CheckStatus.warning, params: {'item': 'wardrobe'}),
    LayoutCheck('tv_ok', CheckStatus.pass, params: {'distance': '2.7'}),
    LayoutCheck('tv_close', CheckStatus.warning, params: {'distance': '1.2'}),
    LayoutCheck('tv_far', CheckStatus.warning, params: {'distance': '4.1'}),
    LayoutCheck('coffee_ok', CheckStatus.pass),
    LayoutCheck('coffee_close', CheckStatus.warning, params: {'gap': '0.1'}),
    LayoutCheck('coffee_far', CheckStatus.warning, params: {'gap': '1.2'}),
    LayoutCheck('bed_ok', CheckStatus.pass),
    LayoutCheck('bed_blocked', CheckStatus.warning),
    LayoutCheck('tight_gap', CheckStatus.warning, params: {'a': 'sofa', 'b': 'dining table', 'gap': 30}),
    LayoutCheck('door_blocked', CheckStatus.error, params: {'item': 'sofa'}),
    LayoutCheck('door_ok', CheckStatus.pass),
    LayoutCheck('window_blocked', CheckStatus.warning, params: {'item': 'wardrobe'}),
    LayoutCheck('window_ok', CheckStatus.pass),
    LayoutCheck('path_ok', CheckStatus.pass),
    LayoutCheck('cut_off', CheckStatus.warning, params: {'area': '1.4', 'where': 'bottom_right'}),
    LayoutCheck('crowded', CheckStatus.warning, params: {'pct': 72}),
    LayoutCheck('space_ok', CheckStatus.pass, params: {'pct': 31}),
  ];

  // Every note code the planner can produce.
  const notes = [
    PlanNote('bed_wall', {'wall': 'left'}),
    PlanNote('sofa_wall', {'wall': 'bottom'}),
    PlanNote('tv_opposite', {'distance': '3.2'}),
    PlanNote('storage_wall', {'item': 'wardrobe', 'wall': 'right'}),
    PlanNote('desk_window', {'wall': 'top'}),
    PlanNote('desk_wall', {'wall': 'top'}),
    PlanNote('desk_chair'),
    PlanNote('dining_space', {'clear': 90}),
    PlanNote('coffee_front', {'gap': 40}),
    PlanNote('armchair_side'),
    PlanNote('side_table_beside'),
    PlanNote('lamp_beside'),
    PlanNote('rug_under'),
    PlanNote('door_clear'),
    PlanNote('window_free'),
    PlanNote('unplaced', {'item': 'bed'}),
  ];

  for (final entry in locales.entries) {
    group('texts in ${entry.key}', () {
      final t = lookupAppLocalizations(entry.value);

      test('every layout check has a finished sentence', () {
        for (final c in checks) {
          final text = t.layoutCheckText(c);
          expect(text, isNotEmpty, reason: c.code);
          expect(text, isNot(contains('{')), reason: '${c.code} has an unfilled placeholder');
        }
      });

      test('every planner note has a finished sentence', () {
        for (final n in notes) {
          final text = t.layoutNoteText(n);
          expect(text, isNotEmpty, reason: n.code);
          expect(text, isNot(contains('{')), reason: '${n.code} has an unfilled placeholder');
        }
      });

      test('door and window have names, and the four walls have names', () {
        expect(t.furniture('door'), isNotEmpty);
        expect(t.furniture('window'), isNotEmpty);
        expect({for (final w in ['top', 'bottom', 'left', 'right']) t.wallName(w)}.length, 4);
      });
    });
  }

  test('translated check texts really are translated', () {
    final en = lookupAppLocalizations(locales['en']!), zh = lookupAppLocalizations(locales['zh']!);
    for (final c in checks) {
      expect(zh.layoutCheckText(c), isNot(en.layoutCheckText(c)), reason: c.code);
    }
  });
}
