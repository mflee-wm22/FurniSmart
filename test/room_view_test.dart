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
import 'package:furnismart/l10n/l10n.dart';

/// A 1x1 PNG.
final _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1,
  8, 6, 0, 0, 0, 0x1F, 0x15, 0xC4, 0x89, 0, 0, 0, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF,
  0xC0, 0, 0, 3, 1, 1, 0, 0x18, 0xDD, 0x8D, 0xB0, 0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _Repo extends Fake implements FurniSmartRepository {
  final sent = <LayoutPlan>[];
  final views = <String>[];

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
      // The 3D view looks at the room's own plan (sharing is only for that): no one signed in here.
      overrides: [currentSessionProvider.overrideWithValue(null), ...overrides],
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

  testWidgets('the plan has a 3D view button that opens the plan as it is now', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    LayoutPlan? room;
    await tester.pumpWidget(_app(Scaffold(
      body: SingleChildScrollView(
        child: LayoutEditor(
          plan: _plan,
          edited: false,
          onSave: (_) async {},
          onReset: () async {},
          onShow3D: (p) => room = p,
        ),
      ),
    )));
    await tester.pump();
    await tester.ensureVisible(find.text('3D view'));
    await tester.tap(find.text('3D view'));
    await tester.pump();
    expect(room!.items.map((i) => i.furnitureType), ['sofa', 'coffee table']);
    expect(find.text('New pieces in my photo'), findsNothing);       // the photo view was taken out (v1.27)
  });
}
