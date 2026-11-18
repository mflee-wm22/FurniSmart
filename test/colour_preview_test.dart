import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/data/models/room_analysis.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/recommendations/widgets/colour_preview_sheet.dart';
import 'package:furnismart/l10n/l10n.dart';

/// A 1x1 PNG.
final _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1,
  8, 6, 0, 0, 0, 0x1F, 0x15, 0xC4, 0x89, 0, 0, 0, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF,
  0xC0, 0, 0, 3, 1, 1, 0, 0x18, 0xDD, 0x8D, 0xB0, 0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _Repo extends Fake implements FurniSmartRepository {
  final requests = <Map<String, String>>[];

  @override
  Future<Uint8List> recolourPreview(String analysisId, Map<String, String> colours) async {
    requests.add(Map.of(colours));
    return _png;
  }
}

RoomAnalysis _room() => RoomAnalysis.fromJson({
      'id': 'a1', 'title': 'Bedroom', 'image_url': '', 'image_width': 400, 'image_height': 300,
      'is_empty_room': false, 'is_saved': true, 'dominant_colours': [], 'wall_colour': null, 'floor_colour': null,
      'created_at': '2026-11-19T08:00:00Z',
      'detected_furniture': [
        {'id': 'bed', 'class_name': 'bed', 'bbox_x': 200, 'bbox_y': 120, 'bbox_width': 180, 'bbox_height': 160,
         'confidence_score': 0.9, 'recolorable': true},
        {'id': 'tv', 'class_name': 'tv stand', 'bbox_x': 20, 'bbox_y': 150, 'bbox_width': 120, 'bbox_height': 90,
         'confidence_score': 0.8, 'recolorable': true},
      ],
    });

void main() {
  testWidgets('the bed stays white when the TV stand turns red', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    await tester.pumpWidget(ProviderScope(
      overrides: [furniSmartRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: ColourPreviewSheet(analysis: _room(), colours: const ['#F4F2EE', '#C0392B'], initialFurnitureType: 'bed'),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    // Opens with the bed in the first recommended colour (white).
    expect(repo.requests.last, {'bed': '#F4F2EE'});

    await tester.tap(find.text('TV stand'));
    await tester.pumpAndSettle();
    expect(repo.requests, hasLength(1), reason: 'choosing an item alone changes nothing');
    await tester.tap(find.bySemanticsLabel('#C0392B'));
    await tester.pumpAndSettle();
    expect(repo.requests.last, {'bed': '#F4F2EE', 'tv': '#C0392B'});     // both, in one picture
    expect(find.text('2 items recoloured'), findsOneWidget);

    // "Original colour" for the TV stand: only the bed is still changed.
    await tester.tap(find.byTooltip('Original colour'));
    await tester.pumpAndSettle();
    expect(find.text('1 item recoloured'), findsOneWidget);
    // That picture (bed only) was made before: shown from the cache, no new request.
    expect(repo.requests, hasLength(2));

    await tester.tap(find.text('Reset all'));
    await tester.pumpAndSettle();
    expect(find.text('Reset all'), findsNothing);
  });
}
