import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/data/models/history.dart';
import 'package:furnismart/data/models/room_analysis.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/analysis/current_analysis_controller.dart';
import 'package:furnismart/features/analysis/room_type_selector.dart';
import 'package:furnismart/l10n/l10n.dart';

RoomAnalysis _analysis({String type = 'living_room', bool chosen = false}) => RoomAnalysis(
      id: 'a1',
      title: 'Room',
      imageUrl: 'https://example.invalid/room.jpg',
      imageWidth: 1600,
      imageHeight: 1200,
      isEmptyRoom: false,
      isSaved: false,
      dominantColours: const [],
      wallColour: null,
      floorColour: null,
      detectedFurniture: const [],
      createdAt: DateTime(2026, 11, 17),
      roomType: type,
      roomTypeChosen: chosen,
    );

class _FakeRepo extends Fake implements FurniSmartRepository {
  final saved = <String?>[];
  String guess = 'bedroom'; // what the server would guess once the user goes back to "Auto"

  @override
  Future<void> saveRoomType(String analysisId, String? roomType) async => saved.add(roomType);

  @override
  Future<AnalysisDetail> analysisDetail(String analysisId) async => AnalysisDetail(
        analysis: _analysis(type: guess),
        recommendations: null,
        compatibilityChecks: const [],
      );
}

class _Seeded extends CurrentAnalysisController {
  _Seeded(this.initial);
  final CurrentAnalysis initial;

  @override
  CurrentAnalysis? build() => initial;
}

Future<ProviderContainer> _pump(WidgetTester tester, _FakeRepo repo, RoomAnalysis analysis) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    furniSmartRepositoryProvider.overrideWithValue(repo),
    currentAnalysisProvider.overrideWith(() => _Seeded(CurrentAnalysis(analysis: analysis))),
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
      home: const Scaffold(body: Padding(padding: EdgeInsets.all(16), child: RoomTypeSelector())),
    ),
  ));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('a guess is shown as "Auto · type"', (tester) async {
    await _pump(tester, _FakeRepo(), _analysis());
    expect(find.text('Auto · Living room'), findsOneWidget);
    expect(find.text('Guessed from the furniture. Wrong? Tap the right one.'), findsOneWidget);
  });

  testWidgets('choosing Bedroom saves it, shows it as chosen and marks recommendations out of date', (tester) async {
    final repo = _FakeRepo();
    final container = await _pump(tester, repo, _analysis());
    await tester.tap(find.text('Bedroom'));
    await tester.pumpAndSettle();

    expect(repo.saved, ['bedroom']);
    final a = container.read(currentAnalysisProvider)!.analysis;
    expect((a.roomType, a.roomTypeChosen, a.recommendationsStale), ('bedroom', true, true));
    expect(find.text('You chose this. The advice follows it.'), findsOneWidget);
  });

  testWidgets('"Auto" hands the decision back to the guess', (tester) async {
    final repo = _FakeRepo();
    final container = await _pump(tester, repo, _analysis(type: 'study', chosen: true));
    await tester.tap(find.text('Auto'));
    await tester.pumpAndSettle();

    expect(repo.saved, [null]);
    final a = container.read(currentAnalysisProvider)!.analysis;
    expect((a.roomType, a.roomTypeChosen), ('bedroom', false), reason: 'takes the server guess');
  });

  testWidgets('the old record without room type fields still loads', (tester) async {
    final a = RoomAnalysis.fromJson({
      'id': 'x', 'title': 't', 'image_url': 'u', 'image_width': 1, 'image_height': 1,
      'is_empty_room': true, 'is_saved': true, 'dominant_colours': [], 'wall_colour': null,
      'floor_colour': null, 'detected_furniture': [], 'created_at': '2026-11-16T00:00:00Z',
    });
    expect((a.roomType, a.roomTypeChosen), ('other', false));
  });
}
