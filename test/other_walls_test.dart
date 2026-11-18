import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/data/models/room_analysis.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/analysis/current_analysis_controller.dart';
import 'package:furnismart/features/analysis/other_walls_card.dart';
import 'package:furnismart/l10n/l10n.dart';

import 'report_test_data.dart';

RoomAnalysis _withPhotos(List<Map<String, dynamic>> photos) {
  final base = sampleRoom();
  return base.withExtraPhotos([for (final p in photos) RoomPhoto.fromJson(p)]);
}

class _FakeRepo extends Fake implements FurniSmartRepository {
  final calls = <String>[];

  @override
  Future<RoomAnalysis> addWallPhoto(String analysisId, String wall, Uint8List imageBytes,
      {required String filename}) async {
    calls.add('add $wall');
    return _withPhotos([
      {'wall': wall, 'image_url': '', 'detected_furniture': ['wardrobe', 'window']},
    ]);
  }

  @override
  Future<RoomAnalysis> removeWallPhoto(String analysisId, String wall) async {
    calls.add('remove $wall');
    return _withPhotos([]);
  }
}

void main() {
  test('extra photos are read from the server answer and kept by copies', () {
    final room = RoomAnalysis.fromJson({
      ...{
        'id': 'a1', 'title': 'R', 'image_url': '', 'image_width': 400, 'image_height': 300,
        'is_empty_room': false, 'is_saved': true, 'dominant_colours': [], 'wall_colour': null,
        'floor_colour': null, 'detected_furniture': [], 'created_at': '2026-11-16T08:00:00Z',
      },
      'extra_photos': [
        {'id': 'p1', 'wall': 'left', 'image_url': 'u', 'image_width': 1, 'image_height': 1,
         'detected_furniture': ['bed'], 'created_at': '2026-11-16T08:00:00Z'},
      ],
    });
    expect(room.photoOf('left')!.detected, ['bed']);
    expect(room.photoOf('right'), isNull);
    expect(room.copyWith(title: 'X').withStyle('nordic').photoOf('left'), isNotNull);
  });

  test('adding a wall photo marks the recommendations out of date', () async {
    final repo = _FakeRepo();
    final c = ProviderContainer(overrides: [
      furniSmartRepositoryProvider.overrideWithValue(repo),
      currentSessionProvider.overrideWithValue(null),
    ]);
    addTearDown(c.dispose);
    final ctrl = c.read(currentAnalysisProvider.notifier);
    ctrl.setAnalysis(sampleRoom());
    ctrl.setRecommendations(sampleRecs());
    await ctrl.addWallPhoto('left', Uint8List(3), 'upload.jpg');
    final now = c.read(currentAnalysisProvider)!;
    expect(now.analysis.photoOf('left')!.detected, ['wardrobe', 'window']);
    expect(now.analysis.recommendationsStale, isTrue);
    expect(now.analysis.title, 'Living room');     // the rest of the room is untouched
    await ctrl.removeWallPhoto('left');
    expect(c.read(currentAnalysisProvider)!.analysis.extraPhotos, isEmpty);
    expect(repo.calls, ['add left', 'remove left']);
  });

  testWidgets('the card shows the main photo, three optional walls, and removes a photo', (tester) async {
    final repo = _FakeRepo();
    final container = ProviderContainer(overrides: [
      furniSmartRepositoryProvider.overrideWithValue(repo),
      currentSessionProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    container.read(currentAnalysisProvider.notifier).setAnalysis(_withPhotos([
      {'wall': 'right', 'image_url': '', 'detected_furniture': ['desk', 'chair', 'window']},
    ]));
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
        home: const Scaffold(body: SingleChildScrollView(child: OtherWallsCard())),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Main photo'), findsOneWidget);
    expect(find.text('Add'), findsNWidgets(2));            // left and behind you
    expect(find.text('desk, chair, window'), findsOneWidget);   // right wall: what was found, by name
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Remove this photo?'), findsOneWidget);   // asks first
    expect(repo.calls, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['remove right']);
    expect(find.text('Add'), findsNWidgets(3));
  });
}
