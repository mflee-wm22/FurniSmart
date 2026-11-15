import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/data/models/compatibility_result.dart';
import 'package:furnismart/data/models/history.dart';
import 'package:furnismart/data/models/room_analysis.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/analysis/current_analysis_controller.dart';
import 'package:furnismart/features/compatibility/compatibility_screen.dart';
import 'package:furnismart/l10n/l10n.dart';

const _colour = DominantColour(hexCode: '#AABBCC', proportionPct: 40, hue: 210, saturationPct: 20, valuePct: 80);

RoomAnalysis _room(String id, String title, {bool saved = false}) => RoomAnalysis(
      id: id,
      title: title,
      imageUrl: 'https://example.invalid/$id.jpg',
      imageWidth: 100,
      imageHeight: 100,
      isEmptyRoom: false,
      isSaved: saved,
      dominantColours: const [_colour],
      wallColour: null,
      floorColour: null,
      detectedFurniture: const [],
      createdAt: DateTime(2026, 11, 17),
    );

CompatibilityResult _check(String id, String room, double score, {bool clash = false}) => CompatibilityResult(
      id: id,
      analysisId: room,
      productImageUrl: 'https://example.invalid/p$id.jpg',
      productColour: _colour,
      matchedRoomHex: '#AABBCC',
      compatibilityScorePct: score,
      hasColourClash: clash,
      createdAt: DateTime(2026, 11, 17, 10),
    );

class _FakeRepo extends Fake implements FurniSmartRepository {
  final deleted = <String>[];
  final loaded = <String>[];

  @override
  Future<HistoryPage> history({int limit = 20, int offset = 0}) async => HistoryPage(
        items: [
          HistoryItem(
            id: 'room10',
            title: 'Room 10',
            imageUrl: 'https://example.invalid/r10.jpg',
            isEmptyRoom: false,
            createdAt: DateTime(2026, 11, 16),
            palette: const ['#AABBCC'],
            furnitureCount: 3,
            hasRecommendations: true,
            compatibilityCheckCount: 2,
          ),
        ],
        nextOffset: null,
      );

  @override
  Future<AnalysisDetail> analysisDetail(String analysisId) async {
    loaded.add(analysisId);
    return AnalysisDetail(
      analysis: _room('room10', 'Room 10', saved: true),
      recommendations: null,
      compatibilityChecks: [_check('c2', 'room10', 90), _check('c1', 'room10', 30, clash: true)],
    );
  }

  @override
  Future<void> deleteCompatibilityCheck(String checkId) async => deleted.add(checkId);
}

class _Seeded extends CurrentAnalysisController {
  _Seeded(this.initial);
  final CurrentAnalysis? initial;

  @override
  CurrentAnalysis? build() => initial;
}

Future<ProviderContainer> _pump(WidgetTester tester, _FakeRepo repo, CurrentAnalysis? seed) async {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    furniSmartRepositoryProvider.overrideWithValue(repo),
    currentSessionProvider.overrideWithValue(null), // no Supabase in tests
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
      home: const CompatibilityScreen(),
    ),
  ));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('an unsaved room warns that results vanish after 24 hours and offers to save it', (tester) async {
    await _pump(tester, _FakeRepo(), CurrentAnalysis(analysis: _room('draft', 'My draft')));
    expect(find.textContaining('is not in History yet'), findsOneWidget);
    expect(find.text('Save room to History'), findsOneWidget);
    expect(find.textContaining('Not saved yet'), findsOneWidget);
  });

  testWidgets('a saved room says every result is kept with it automatically', (tester) async {
    await _pump(tester, _FakeRepo(), CurrentAnalysis(analysis: _room('r1', 'Living', saved: true)));
    expect(find.textContaining('kept automatically with “Living”'), findsOneWidget);
    expect(find.textContaining('is not in History yet'), findsNothing);
  });

  testWidgets('another room from History can be chosen, and its earlier results appear', (tester) async {
    final repo = _FakeRepo();
    await _pump(tester, repo, CurrentAnalysis(analysis: _room('r1', 'Living', saved: true)));
    expect(find.text('Comparing against: Living'), findsOneWidget);

    await tester.tap(find.text('Change room'));
    await tester.pumpAndSettle();
    expect(find.text('Compare against which room?'), findsOneWidget);
    expect(find.text('Room 10'), findsOneWidget);
    await tester.tap(find.text('Room 10'));
    await tester.pumpAndSettle();

    expect(repo.loaded, ['room10']);
    expect(find.text('Comparing against: Room 10'), findsOneWidget);
    expect(find.text('90%'), findsOneWidget, reason: 'the newest check of that room is the report');
    expect(find.text('30% compatible'), findsOneWidget, reason: 'older checks are listed');
  });

  testWidgets('a check can be deleted after confirming, and disappears from the list', (tester) async {
    final repo = _FakeRepo();
    final container = await _pump(
      tester,
      repo,
      CurrentAnalysis(
        analysis: _room('r1', 'Living', saved: true),
        checks: [_check('new', 'r1', 80), _check('old', 'r1', 40)],
      ),
    );
    await tester.tap(find.byTooltip('Delete this check').first);
    await tester.pumpAndSettle();
    expect(find.text('Delete this result and its product photo?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(repo.deleted, hasLength(1));
    expect(container.read(currentAnalysisProvider)!.checks, hasLength(1));
  });

  testWidgets('the verdict is in words, not only a number', (tester) async {
    await _pump(
      tester,
      _FakeRepo(),
      CurrentAnalysis(analysis: _room('r1', 'Living', saved: true), checks: [_check('a', 'r1', 20, clash: true)]),
    );
    expect(find.text('May clash'), findsOneWidget);
    expect(find.textContaining('sits awkwardly with your wall or floor'), findsOneWidget);
    expect(find.text('Closest colour in your room'), findsOneWidget);
  });

  testWidgets('a product with several colours lists each one with its share and match', (tester) async {
    const two = [
      ProductColourScore(hexCode: '#961E1E', proportionPct: 70, scorePct: 35, matchedRoomHex: '#AABBCC'),
      ProductColourScore(hexCode: '#1E3CA0', proportionPct: 30, scorePct: 80, matchedRoomHex: '#AABBCC'),
    ];
    final multi = CompatibilityResult(
      id: 'm',
      analysisId: 'r1',
      productImageUrl: 'https://example.invalid/pm.jpg',
      productColour: _colour,
      productColours: two,
      matchedRoomHex: '#AABBCC',
      compatibilityScorePct: 49,
      hasColourClash: true,
      createdAt: DateTime(2026, 11, 17, 10),
    );
    await _pump(tester, _FakeRepo(), CurrentAnalysis(analysis: _room('r1', 'Living', saved: true), checks: [multi]));
    expect(find.text('Colours found in this product'), findsOneWidget);
    expect(find.text('70% of the product • 35% match'), findsOneWidget);
    expect(find.text('30% of the product • 80% match'), findsOneWidget);
  });

  testWidgets('the result says why in words, and what the product does to the whole room', (tester) async {
    final result = CompatibilityResult(
      id: 'w',
      analysisId: 'r1',
      productImageUrl: 'https://example.invalid/pw.jpg',
      productColour: _colour,
      productColours: const [
        ProductColourScore(
            hexCode: '#5E8C61', proportionPct: 100, scorePct: 82, matchedRoomHex: '#F0EEE9',
            reason: 'neutral_room', against: 'wall'),
      ],
      roomEffect: const RoomEffect(harmonyBefore: 100, harmonyAfter: 64, mainColoursBefore: 3, mainColoursAfter: 4),
      matchedRoomHex: '#F0EEE9',
      compatibilityScorePct: 82,
      hasColourClash: false,
      createdAt: DateTime(2026, 11, 17, 10),
    );
    await _pump(tester, _FakeRepo(), CurrentAnalysis(analysis: _room('r1', 'Living', saved: true), checks: [result]));
    expect(find.textContaining('no strong colour'), findsOneWidget);
    expect(find.text('Your room with it'), findsOneWidget);
    expect(find.text('Main colours in the room: 3 → 4'), findsOneWidget);
    expect(find.textContaining('60-30-10'), findsOneWidget);
  });

  testWidgets('the product photo in a result can be enlarged', (tester) async {
    await _pump(tester, _FakeRepo(),
        CurrentAnalysis(analysis: _room('r1', 'Living', saved: true), checks: [_check('a', 'r1', 70)]));
    await tester.tap(find.byIcon(Icons.zoom_out_map).first);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('with no working room, a saved room can still be picked', (tester) async {
    await _pump(tester, _FakeRepo(), null);
    expect(find.text('Change room'), findsOneWidget);
    expect(find.textContaining('Choose a saved room'), findsOneWidget);
  });
}
