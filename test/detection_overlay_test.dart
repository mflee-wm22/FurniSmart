import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/data/models/room_analysis.dart';
import 'package:furnismart/l10n/l10n.dart';
import 'package:furnismart/shared/widgets/detection_overlay.dart';

DetectedFurniture _d(String id, String type, double x, double y, double w, double h, {bool added = false}) =>
    DetectedFurniture(
      id: id,
      className: type,
      bboxX: x,
      bboxY: y,
      bboxWidth: w,
      bboxHeight: h,
      confidenceScore: 0.8,
      recolorable: true,
      userAdded: added,
    );

Future<void> _pump(WidgetTester tester, List<DetectedFurniture> items) async {
  tester.view.physicalSize = const Size(800, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final analysis = RoomAnalysis(
    id: 'a',
    title: 'Room',
    imageUrl: 'https://example.invalid/r.jpg',
    imageWidth: 800,
    imageHeight: 600,
    isEmptyRoom: false,
    isSaved: false,
    dominantColours: const [],
    wallColour: null,
    floorColour: null,
    detectedFurniture: items,
    createdAt: DateTime(2026, 11, 17),
  );
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Scaffold(body: DetectionOverlay(analysis: analysis)),
  ));
  await tester.pump();
}

void main() {
  testWidgets('name tags never sit on top of each other, even for boxes in the same place', (tester) async {
    final items = [
      _d('1', 'sofa', 100, 100, 300, 200),
      _d('2', 'armchair', 100, 100, 280, 190),
      _d('3', 'rug', 100, 105, 300, 180),
      _d('4', 'tv', 110, 100, 100, 100, added: true),
    ];
    await _pump(tester, items);
    final tags = [
      for (final name in ['sofa', 'single sofa', 'rug']) tester.getRect(find.text(name)),
      tester.getRect(find.textContaining('✎')), // the user-added one is marked
    ];
    for (var i = 0; i < tags.length; i++) {
      for (var j = i + 1; j < tags.length; j++) {
        expect(tags[i].overlaps(tags[j]), isFalse, reason: 'tag $i and $j overlap: ${tags[i]} ${tags[j]}');
      }
    }
  });

  testWidgets('a tag sits above its box so the item itself stays visible; the confidence is not printed', (tester) async {
    await _pump(tester, [_d('1', 'sofa', 100, 200, 300, 200)]);
    final photo = tester.getRect(find.byType(DetectionOverlay));
    final tag = tester.getRect(find.text('sofa'));
    final scale = photo.width / 800;
    expect(tag.bottom, lessThanOrEqualTo(photo.top + 200 * scale + 0.5));
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('a box at the very top gets its tag inside instead of off the photo', (tester) async {
    await _pump(tester, [_d('1', 'sofa', 100, 0, 300, 200)]);
    final photo = tester.getRect(find.byType(DetectionOverlay));
    expect(tester.getRect(find.text('sofa')).top, greaterThanOrEqualTo(photo.top));
  });
}
