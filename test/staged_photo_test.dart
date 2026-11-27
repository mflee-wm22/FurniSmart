import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/recommendations/layout/layout_editor.dart';
import 'package:furnismart/features/recommendations/layout/room_view_screen.dart';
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
  final views = <String>[];

  @override
  Future<(Uint8List, StagingCounts)> stagedPhoto(String analysisId, LayoutPlan plan, {bool moves = true}) async {
    sent.add(plan);
    modes.add(moves);
    return (_png, StagingCounts.parse('kept=3;drawn=2;hidden=1;blocked=1'));
  }

  @override
  Future<Uint8List> roomView(String analysisId, LayoutPlan plan, String view) async {
    sent.add(plan);
    views.add(view);
    return _png;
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
    final c = StagingCounts.parse('kept=2;moved=1;drawn=3;removed=4;hidden=5;blocked=6');
    expect((c.kept, c.moved, c.drawn, c.removed, c.hidden, c.blocked), (2, 1, 3, 4, 5, 6));
    final none = StagingCounts.parse(null);
    expect((none.kept, none.drawn, none.blocked), (0, 0, 0));
  });

  testWidgets('the photo view only adds new pieces and says which it left out', (tester) async {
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
    expect(repo.modes, [false]);                                   // the photo never moves real pieces
    expect(find.text('New pieces in your photo'), findsOneWidget);
    expect(find.text('New: 2'), findsOneWidget);
    expect(find.text('Whole plan'), findsNothing);                 // no mode switch any more
    expect(find.textContaining('1 new piece would stand where your own furniture is'), findsOneWidget);
    expect(find.textContaining('1 piece is where this photo cannot see'), findsOneWidget);

    // From here the 3D view of the same plan opens.
    await tester.ensureVisible(find.text('3D view'));
    await tester.tap(find.text('3D view'));
    await tester.pumpAndSettle();
    expect(repo.views, ['front']);
  });

  testWidgets('the 3D view shows each side once and keeps the pictures', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    await tester.pumpWidget(_app(
      const RoomViewScreen(analysisId: 'a2', plan: _plan),
      overrides: [furniSmartRepositoryProvider.overrideWithValue(repo)],
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('3D view of your plan'), findsOneWidget);
    expect(repo.views, ['front']);
    await tester.tap(find.text('Left corner'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Front'));
    await tester.pump();
    expect(repo.views, ['front', 'left']);                         // front again came from memory
    expect(repo.sent.every((p) => p.items.length == 2), isTrue);
  });

  testWidgets('the plan has buttons for the 3D view and the photo, with the plan as it is now', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    LayoutPlan? photo, room;
    await tester.pumpWidget(_app(Scaffold(
      body: SingleChildScrollView(
        child: LayoutEditor(
          plan: _plan,
          edited: false,
          onSave: (_) async {},
          onReset: () async {},
          onShowInPhoto: (p) => photo = p,
          onShow3D: (p) => room = p,
        ),
      ),
    )));
    await tester.pump();
    await tester.ensureVisible(find.text('3D view'));
    await tester.tap(find.text('3D view'));
    await tester.pump();
    await tester.ensureVisible(find.text('New pieces in my photo'));
    await tester.tap(find.text('New pieces in my photo'));
    await tester.pump();
    expect(room!.items.map((i) => i.furnitureType), ['sofa', 'coffee table']);
    expect(photo!.items.map((i) => i.furnitureType), ['sofa', 'coffee table']);
  });
}
