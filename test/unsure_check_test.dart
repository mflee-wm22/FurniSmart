import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/data/models/room_analysis.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/analysis/current_analysis_controller.dart';
import 'package:furnismart/features/analysis/unsure_check.dart';
import 'package:furnismart/l10n/l10n.dart';

DetectedFurniture _item(String id, String type, {bool unsure = false, String? alt, bool confirmed = false}) =>
    DetectedFurniture(
      id: id,
      className: type,
      bboxX: 200,
      bboxY: 300,
      bboxWidth: 400,
      bboxHeight: 300,
      confidenceScore: unsure ? 0.33 : 0.9,
      recolorable: true,
      needsCheck: unsure,
      altClassName: alt,
      confirmed: confirmed,
    );

RoomAnalysis _analysis(List<DetectedFurniture> items) => RoomAnalysis(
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
      detectedFurniture: items,
      createdAt: DateTime(2026, 11, 17),
    );

class _FakeRepo extends Fake implements FurniSmartRepository {
  final calls = <String>[];

  @override
  Future<void> confirmFurniture(String analysisId, String furnitureId) async => calls.add('confirm:$furnitureId');

  @override
  Future<DetectedFurniture> relabelFurniture(String analysisId, String furnitureId, String className) async {
    calls.add('relabel:$furnitureId:$className');
    return _item(furnitureId, className, confirmed: true);
  }

  @override
  Future<void> deleteFurniture(String analysisId, String furnitureId) async => calls.add('delete:$furnitureId');

  @override
  Future<void> saveRoomType(String analysisId, String? roomType) async {}
}

class _Seeded extends CurrentAnalysisController {
  _Seeded(this.initial);
  final CurrentAnalysis initial;

  @override
  CurrentAnalysis? build() => initial;
}

Future<ProviderContainer> _pump(WidgetTester tester, _FakeRepo repo, List<DetectedFurniture> items) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    furniSmartRepositoryProvider.overrideWithValue(repo),
    currentAnalysisProvider.overrideWith(() => _Seeded(CurrentAnalysis(analysis: _analysis(items)))),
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
      home: const Scaffold(body: UnsureCheckCard()),
    ),
  ));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('nothing is shown when the app is sure about everything', (tester) async {
    await _pump(tester, _FakeRepo(), [_item('f1', 'sofa'), _item('f2', 'chair', unsure: true, confirmed: true)]);
    expect(find.textContaining('to check'), findsNothing);
  });

  testWidgets('one question per unsure item: the second choice, yes, then all done', (tester) async {
    final repo = _FakeRepo();
    final container = await _pump(tester, repo, [
      _item('f1', 'sofa'),
      _item('f2', 'armchair', unsure: true, alt: 'sofa'),
      _item('f3', 'rug', unsure: true),
    ]);
    expect(find.text('2 items to check'), findsOneWidget);

    await tester.tap(find.text('Check now'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.text('Is this right: single sofa?'), findsOneWidget);
    await tester.tap(find.text('No, change to sofa'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['relabel:f2:sofa']);

    expect(find.text('2 of 2'), findsOneWidget);
    expect(find.text('Is this right: rug?'), findsOneWidget);
    expect(find.textContaining('No, change to'), findsNothing, reason: 'no second choice for this one');
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['relabel:f2:sofa', 'confirm:f3']);

    expect(find.text('All checked. Thank you!'), findsOneWidget);
    final items = container.read(currentAnalysisProvider)!.analysis.detectedFurniture;
    expect(unsureItems(container.read(currentAnalysisProvider)!.analysis), isEmpty);
    expect(items.map((f) => f.className), ['sofa', 'sofa', 'rug']);
  });

  testWidgets('"not furniture" removes the item', (tester) async {
    final repo = _FakeRepo();
    final container = await _pump(tester, repo, [_item('f1', 'lamp', unsure: true)]);
    await tester.tap(find.text('Check now'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not furniture: remove'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['delete:f1']);
    expect(container.read(currentAnalysisProvider)!.analysis.detectedFurniture, isEmpty);
  });
}
