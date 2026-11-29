import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/network/api_exception.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/data/models/room_analysis.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/analysis/current_analysis_controller.dart';
import 'package:furnismart/features/analysis/detection_editor_screen.dart';
import 'package:furnismart/l10n/l10n.dart';
import 'package:furnismart/shared/widgets/detection_overlay.dart';
import 'package:furnismart/shared/widgets/photo_viewer.dart';

DetectedFurniture _furniture(String id, String type, {double x = 100, double y = 100, double w = 300, double h = 200}) =>
    DetectedFurniture(
      id: id,
      className: type,
      bboxX: x,
      bboxY: y,
      bboxWidth: w,
      bboxHeight: h,
      confidenceScore: 0.8,
      recolorable: true,
    );

RoomAnalysis _analysis({List<DetectedFurniture>? furniture, bool stale = false}) => RoomAnalysis(
      id: 'a1',
      title: 'Living room',
      imageUrl: 'https://example.invalid/room.jpg',
      imageWidth: 1600,
      imageHeight: 1200,
      isEmptyRoom: false,
      isSaved: false,
      dominantColours: const [],
      wallColour: null,
      floorColour: null,
      detectedFurniture: furniture ?? [_furniture('f1', 'chair')],
      createdAt: DateTime(2026, 11, 16),
      recommendationsStale: stale,
    );

Recommendations _recs() => Recommendations(
      analysisId: 'a1',
      roomLengthM: 5,
      roomWidthM: 4,
      dimensionsEstimated: false,
      spaceSummary: const SpaceSummary(
          roomAreaM2: 20, occupiedAreaM2: 1, remainingAreaM2: 19, occupancyPct: 5, highOccupancy: false),
      colourRecommendations: const [],
      arrangementSuggestions: const [],
      sizeSuggestions: const [],
      layout: null,
    );

class _FakeRepo extends Fake implements FurniSmartRepository {
  final calls = <String>[];
  Map<String, double>? addedBox;
  bool failNext = false;

  void _maybeFail() {
    if (failNext) {
      failNext = false;
      throw ApiException.serviceUnavailable;
    }
  }

  @override
  Future<DetectedFurniture> addFurniture(String analysisId,
      {required String className, required double x, required double y, required double width, required double height}) async {
    _maybeFail();
    calls.add('add:$className');
    addedBox = {'x': x, 'y': y, 'w': width, 'h': height};
    return DetectedFurniture(
        id: 'new', className: className, bboxX: x, bboxY: y, bboxWidth: width, bboxHeight: height,
        confidenceScore: 1, recolorable: true, userAdded: true);
  }

  @override
  Future<DetectedFurniture> relabelFurniture(String analysisId, String furnitureId, String className) async {
    _maybeFail();
    calls.add('relabel:$furnitureId:$className');
    return _furniture(furnitureId, className);
  }

  @override
  Future<void> deleteFurniture(String analysisId, String furnitureId) async {
    _maybeFail();
    calls.add('delete:$furnitureId');
  }

  @override
  Future<Recommendations> generateRecommendations(String analysisId,
      {double? lengthM, double? widthM, bool keepEdits = false, String? referenceFurnitureId, double? referenceWidthM}) async {
    calls.add('recs:$lengthM:$widthM${keepEdits ? ':keep' : ''}');
    return _recs();
  }
}

class _Seeded extends CurrentAnalysisController {
  _Seeded(this.initial);
  final CurrentAnalysis initial;

  @override
  CurrentAnalysis? build() => initial;
}

Future<ProviderContainer> _pump(WidgetTester tester, _FakeRepo repo, {RoomAnalysis? analysis, Recommendations? recs}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final seed = CurrentAnalysis(analysis: analysis ?? _analysis(), recommendations: recs);
  final container = ProviderContainer(overrides: [
    furniSmartRepositoryProvider.overrideWithValue(repo),
    currentAnalysisProvider.overrideWith(() => _Seeded(seed)),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const DetectionEditorScreen(),
    ),
  ));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('removing a wrong detection calls the server and drops it from the list', (tester) async {
    final repo = _FakeRepo();
    final container = await _pump(tester, repo);
    await tester.tap(find.byTooltip('Remove'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500)); // the top notification is showing
    expect(repo.calls, ['delete:f1']);
    expect(container.read(currentAnalysisProvider)!.analysis.detectedFurniture, isEmpty);
    expect(container.read(currentAnalysisProvider)!.analysis.isEmptyRoom, isTrue);
    expect(find.text('Removed.'), findsOneWidget);
  });

  testWidgets('changing the type relabels the item and marks recommendations as out of date', (tester) async {
    final repo = _FakeRepo();
    final container = await _pump(tester, repo, recs: _recs());
    await tester.tap(find.byTooltip('Change type'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('single sofa'));
    await tester.pumpAndSettle();

    expect(repo.calls, ['relabel:f1:armchair']);
    final analysis = container.read(currentAnalysisProvider)!.analysis;
    expect(analysis.detectedFurniture.single.className, 'armchair');
    expect(analysis.recommendationsStale, isTrue);
    expect(find.text('Furniture changed'), findsOneWidget);
  });

  testWidgets('"Update recommendations" regenerates and clears the warning', (tester) async {
    final repo = _FakeRepo();
    final container = await _pump(tester, repo, recs: _recs(), analysis: _analysis(stale: true));
    expect(find.text('Furniture changed'), findsOneWidget);
    await tester.tap(find.text('Update recommendations'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['recs:5.0:4.0:keep'], reason: 'keeps the size the user typed and the user\'s own layout');
    expect(container.read(currentAnalysisProvider)!.analysis.recommendationsStale, isFalse);
    expect(find.text('Furniture changed'), findsNothing);
  });

  testWidgets('drawing a box on the photo adds a missed item in image coordinates', (tester) async {
    final repo = _FakeRepo();
    final container = await _pump(tester, repo);
    await tester.tap(find.text('Add missed item'));
    await tester.pumpAndSettle();
    expect(find.text('Drag a box around the item on the photo'), findsOneWidget);

    final photo = find.byType(DetectionOverlay);
    final topLeft = tester.getTopLeft(photo);
    final scale = tester.getSize(photo).width / 1600;
    await tester.dragFrom(topLeft + const Offset(300, 200), const Offset(160, 120));
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('sofa')));
    await tester.pumpAndSettle();

    expect(repo.calls, ['add:sofa']);
    final box = repo.addedBox!;
    expect(box['x']!, closeTo(300 / scale, 1));
    expect(box['y']!, closeTo(200 / scale, 1));
    expect(box['w']!, closeTo(160 / scale, 2));
    expect(box['h']!, closeTo(120 / scale, 2));
    expect(container.read(currentAnalysisProvider)!.analysis.detectedFurniture.last.userAdded, isTrue);
  });

  testWidgets('a tiny drag is not added', (tester) async {
    final repo = _FakeRepo();
    await _pump(tester, repo);
    await tester.tap(find.text('Add missed item'));
    await tester.pumpAndSettle();
    final topLeft = tester.getTopLeft(find.byType(DetectionOverlay));
    await tester.dragFrom(topLeft + const Offset(300, 200), const Offset(8, 8));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500)); // the top notification is showing
    expect(find.byType(BottomSheet), findsNothing);
    expect(repo.calls, isEmpty);
    expect(find.text('The box is too small. Drag a bigger area.'), findsOneWidget);
  });

  testWidgets('a server error is shown and the list stays as it was', (tester) async {
    final repo = _FakeRepo()..failNext = true;
    final container = await _pump(tester, repo);
    await tester.tap(find.byTooltip('Remove'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500)); // the top notification is showing
    // No connection: says so, instead of blaming the AI service.
    expect(find.textContaining('No internet connection'), findsOneWidget);
    expect(container.read(currentAnalysisProvider)!.analysis.detectedFurniture, hasLength(1));
  });

  group('photo viewer', () {
    Future<void> openViewer(WidgetTester tester, {bool boxes = true}) async {
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Builder(
          builder: (context) => Scaffold(
            body: TapToZoom(
              onOpen: () => showPhotoViewer(
                context,
                hasBoxes: boxes,
                builder: (_, show) => Text(show ? 'boxes on' : 'boxes off'),
              ),
              child: const SizedBox(width: 200, height: 200, child: Text('thumbnail')),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('thumbnail'));
      await tester.pumpAndSettle();
    }

    testWidgets('tapping the photo opens it full screen; the boxes can be hidden', (tester) async {
      await openViewer(tester);
      expect(find.text('Pinch to zoom, drag to move'), findsOneWidget);
      expect(find.text('boxes on'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('boxes off'), findsOneWidget);
    });

    testWidgets('double tap zooms in, double tap again zooms out', (tester) async {
      await openViewer(tester);
      final viewer = find.byType(InteractiveViewer);
      Matrix4 matrix() => tester.widget<InteractiveViewer>(viewer).transformationController!.value;
      expect(matrix().getMaxScaleOnAxis(), 1.0);

      final centre = tester.getCenter(viewer);
      await tester.tapAt(centre);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(centre);
      await tester.pumpAndSettle();
      expect(matrix().getMaxScaleOnAxis(), closeTo(2.5, 0.01));

      await tester.tapAt(centre);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(centre);
      await tester.pumpAndSettle();
      expect(matrix().getMaxScaleOnAxis(), closeTo(1.0, 0.01));
    });

    testWidgets('the close button returns to the previous screen', (tester) async {
      await openViewer(tester, boxes: false);
      expect(find.byType(Switch), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('thumbnail'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsNothing);
    });
  });
}
