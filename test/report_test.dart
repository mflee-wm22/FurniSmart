import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:furnismart/features/report/plan_image.dart';
import 'package:furnismart/features/report/report_button.dart';
import 'package:furnismart/features/report/report_pdf.dart';
import 'package:furnismart/l10n/l10n.dart';

import 'report_test_data.dart';

Future<Uint8List> _png(int w, int h) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = Colors.brown);
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  final t = lookupAppLocalizations(const Locale('en'));
  setUpAll(() => initializeDateFormatting('en'));

  test('the plan is drawn as a PNG in the room proportions', () async {
    final png = await renderPlanPng(sampleRecs().layout!, label: t.furniture, colours: const ['#2E5A88'], maxWidthPx: 400);
    expect(png.sublist(1, 4), utf8.encode('PNG'));
    final codec = await ui.instantiateImageCodec(png);
    final frame = (await codec.getNextFrame()).image;
    // 4 × 3 m at 100 px/m, plus 8 px of padding on each side.
    expect(frame.width, 416);
    expect(frame.height, 316);
  });

  test('a full report has every section and is a valid PDF', () async {
    final pdf = await buildReportPdf(
      ReportData(
        analysis: sampleRoom(),
        recommendations: sampleRecs(),
        checks: [sampleCheck()],
        madeAt: DateTime(2026, 11, 16, 10, 30),
        photo: await _png(400, 300),
        plan: await renderPlanPng(sampleRecs().layout!, label: t.furniture, maxWidthPx: 400),
        productPhotos: {'c1': await _png(80, 80)},
        wallPhotos: {'left': await _png(300, 200), 'bottom': await _png(300, 200)},
      ),
      t,
    );
    final head = latin1.decode(pdf.sublist(0, 5));
    expect(head, '%PDF-');
    expect(pdf.length, greaterThan(5000));
    final text = latin1.decode(pdf);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(text).length, greaterThanOrEqualTo(2));
  });

  test('a room without recommendations or checks still makes a report', () async {
    final pdf = await buildReportPdf(ReportData(analysis: sampleRoom(), madeAt: DateTime(2026, 11, 16)), t);
    expect(latin1.decode(pdf.sublist(0, 5)), '%PDF-');
  });

  test('the file name keeps the room title but drops characters phones refuse', () {
    expect(reportFileName('Living room'), 'FurniSmart-Living room.pdf');
    expect(reportFileName('客廳 / 2026: v2?'), 'FurniSmart-客廳 2026 v2.pdf');
    expect(reportFileName('  '), 'FurniSmart.pdf');
  });
}
