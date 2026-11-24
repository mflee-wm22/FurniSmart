import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/recommendations/layout/layout_editor.dart';
import 'package:furnismart/features/recommendations/layout/staged_photo_screen.dart';
import 'package:furnismart/l10n/l10n.dart';

/// A 1x1 PNG.
final _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1,
  8, 6, 0, 0, 0, 0x1F, 0x15, 0xC4, 0x89, 0, 0, 0, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF,
  0xC0, 0, 0, 3, 1, 1, 0, 0x18, 0xDD, 0x8D, 0xB0, 0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _Repo extends Fake implements FurniSmartRepository {
  final sent = <LayoutPlan>[];
  final modes = <bool>[];

  @override
  Future<(Uint8List, StagingCounts)> stagedPhoto(String analysisId, LayoutPlan plan, {bool moves = true}) async {
    sent.add(plan);
    modes.add(moves);
    return (_png, StagingCounts.parse(moves ? 'kept=2;moved=1;drawn=3;removed=0;hidden=1' : 'kept=3;drawn=3'));
  }
}

const _plan = LayoutPlan(roomLengthM: 4, roomWidthM: 3.5, items: [
  LayoutItem(furnitureType: 'sofa', xM: 0.9, yM: 0, widthM: 2.1, depthM: 0.9, suggested: false,
      photoId: 'f1', photoXM: 0.9, photoYM: 0),
  LayoutItem(furnitureType: 'coffee table', xM: 1.4, yM: 1.4, widthM: 1.1, depthM: 0.6, suggested: true),
]);

Widget _app(Widget home, {List overrides = const []}) => ProviderScope(
      overrides: [...overrides],
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: home,
      ),
    );

void main() {
  test('a piece remembers where the photo put it through edits and saving', () {
    final sofa = _plan.items.first;
    final edited = sofa.copyWith(xM: 2.5).withColour('#223344');
    expect((edited.photoId, edited.photoXM, edited.photoYM), ('f1', 0.9, 0.0));
    final again = LayoutItem.fromJson(edited.toJson());
    expect((again.photoId, again.photoXM, again.photoYM, again.xM), ('f1', 0.9, 0.0, 2.5));
    // A new piece has none, and sends none.
    expect(_plan.items.last.toJson().containsKey('photo_id'), isFalse);
  });

  test('the counts header is read, missing parts are zero', () {
    final c = StagingCounts.parse('kept=2;moved=1;drawn=3;removed=4;hidden=5');
    expect((c.kept, c.moved, c.drawn, c.removed, c.hidden), (2, 1, 3, 4, 5));
    final none = StagingCounts.parse(null);
    expect((none.kept, none.drawn), (0, 0));
  });

  testWidgets('the photo view shows the picture, what changed and what the photo cannot show', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    await tester.pumpWidget(_app(
      const StagedPhotoScreen(analysisId: 'a1', photoUrl: '', plan: _plan),
      overrides: [furniSmartRepositoryProvider.overrideWithValue(repo)],
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(repo.sent.single.items, hasLength(2));
    expect(find.text('Your plan in your photo'), findsOneWidget);
    expect(find.text('New: 3'), findsOneWidget);
    expect(find.text('Moved: 1'), findsOneWidget);
    expect(find.text('Removed: 0'), findsNothing);                 // nothing removed: no chip
    expect(find.textContaining('1 piece is where this photo cannot see'), findsOneWidget);

    // "New pieces only": asked again without moves, nothing moved any more.
    await tester.tap(find.text('New pieces only'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(repo.modes, [true, false]);
    expect(find.text('Moved: 1'), findsNothing);
    expect(find.text('Unchanged: 3'), findsOneWidget);
    // Back to the whole plan: shown again from memory, not asked again.
    await tester.tap(find.text('Whole plan'));
    await tester.pump();
    expect(repo.modes, [true, false]);
    expect(find.text('Moved: 1'), findsOneWidget);
  });

  testWidgets('the plan has a button that opens the photo view with the plan as it is now', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    LayoutPlan? opened;
    await tester.pumpWidget(_app(Scaffold(
      body: SingleChildScrollView(
        child: LayoutEditor(
          plan: _plan,
          edited: false,
          onSave: (_) async {},
          onReset: () async {},
          onShowInPhoto: (p) => opened = p,
        ),
      ),
    )));
    await tester.pump();
    await tester.ensureVisible(find.text('See it in my photo'));
    await tester.tap(find.text('See it in my photo'));
    await tester.pump();
    expect(opened, isNotNull);
    expect(opened!.items.map((i) => i.furnitureType), ['sofa', 'coffee table']);
  });
}
