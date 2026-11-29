import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/network/api_exception.dart';
import 'package:furnismart/data/models/piece_colours.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/features/recommendations/layout/layout_editor.dart';
import 'package:furnismart/features/recommendations/layout/layout_planner.dart';
import 'package:furnismart/features/recommendations/layout/plan_compare.dart' show samePlan;
import 'package:furnismart/features/recommendations/layout/plan_pieces.dart';
import 'package:furnismart/l10n/l10n.dart';

LayoutItem _item(String type, double x, double y, double w, double d, {bool suggested = false}) =>
    LayoutItem(furnitureType: type, xM: x, yM: y, widthM: w, depthM: d, suggested: suggested);

/// A tidy living room: sofa on the back wall, coffee table in front, TV stand opposite.
LayoutPlan _goodPlan() => LayoutPlan(roomLengthM: 5, roomWidthM: 4, items: [
      _item('sofa', 1.5, 0, 2.1, 0.9),
      _item('coffee table', 1.95, 1.3, 1.1, 0.6, suggested: true),
      _item('tv stand', 1.7, 3.4, 1.6, 0.45, suggested: true),
    ]);

class _Harness {
  _Harness({this.failSave = false});

  final bool failSave;
  final saved = <LayoutPlan>[];
  int resets = 0;

  Future<void> onSave(LayoutPlan plan) async {
    if (failSave) throw ApiException.serviceUnavailable;
    saved.add(plan);
  }

  Future<void> onReset() async => resets++;
}

Future<void> _pump(WidgetTester tester, _Harness h,
    {LayoutPlan? plan, bool edited = false, List<String> colours = const [], PieceColours? pieceColours}) async {
  tester.view.physicalSize = const Size(800, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: LayoutEditor(
          plan: plan ?? _goodPlan(),
          edited: edited,
          colours: colours,
          pieceColours: pieceColours,
          onSave: h.onSave,
          onReset: h.onReset,
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Finder _piece(String name) =>
    find.descendant(of: find.byType(PlanPiece), matching: find.text(name));

/// Pixels per metre of the plan, measured from a piece of known width.
double _scale(WidgetTester tester, String name, double widthM) =>
    tester.getSize(find.ancestor(of: _piece(name), matching: find.byType(PlanPiece))).width / widthM;

LayoutItem _savedItem(_Harness h, String type) => h.saved.last.items.firstWhere((i) => i.furnitureType == type);

Color? _fillOf(WidgetTester tester, String name) {
  final piece = find.ancestor(of: _piece(name), matching: find.byType(PlanPiece));
  final box = tester.widget<DecoratedBox>(find.descendant(of: piece, matching: find.byType(DecoratedBox)).first);
  return (box.decoration as BoxDecoration).color;
}

/// Taps "Arrange for me".
Future<void> _arrange(WidgetTester tester) async {
  await tester.tap(find.text('Arrange for me'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  group('colours on the plan', () {
    const green = '#5FA55A', blue = '#4A6FA5';

    testWidgets("with the room's piece colours every piece has its 3D view colour (v1.29)", (tester) async {
      const colours = PieceColours(style: {'coffee table': '#8FA9B8'}, defaults: {'sofa': '#963C28'});
      await _pump(tester, _Harness(), pieceColours: colours);
      Color solid(Color c) => c.withValues(alpha: 1);
      expect(solid(_fillOf(tester, 'sofa')!), const Color(0xFF963C28), reason: 'an existing piece too');
      expect(solid(_fillOf(tester, 'coffee table')!), const Color(0xFF8FA9B8));
    });

    testWidgets('a suggested piece is painted in the best recommended colour, an existing one is not', (tester) async {
      await _pump(tester, _Harness(), colours: [green, blue]);
      final suggested = _fillOf(tester, 'coffee table')!;
      expect((suggested.g * 255).round(), greaterThan((suggested.r * 255).round()), reason: 'it is green');
      expect(_fillOf(tester, 'sofa'), isNot(equals(suggested)));
    });

    testWidgets('a piece can be given another recommended colour, which is saved with the plan', (tester) async {
      final h = _Harness();
      await _pump(tester, h, colours: [green, blue]);
      await tester.tap(_piece('coffee table'));
      await tester.pump();
      await tester.tap(find.text('Colour'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Colour for'), findsOneWidget);

      // The second recommended colour (the sheet's InkWells: green, blue, then the "default" button).
      await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.byType(InkWell)).at(1));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(_savedItem(h, 'coffee table').colourHex, blue);
      expect(_savedItem(h, 'sofa').colourHex, isNull);
    });

    testWidgets('without recommended colours there is no Colour tool and nothing is painted', (tester) async {
      await _pump(tester, _Harness());
      await tester.tap(_piece('coffee table'));
      await tester.pump();
      expect(find.text('Colour'), findsNothing);
    });

    test('a colour survives the round trip to the server and back', () {
      final item = LayoutItem(furnitureType: 'sofa', xM: 0, yM: 0, widthM: 2, depthM: 1, suggested: false, colourHex: green);
      expect(LayoutItem.fromJson(item.toJson()).colourHex, green);
      expect(item.copyWith(xM: 1).colourHex, green);
      expect(item.withColour(null).colourHex, isNull);
      expect(_item('sofa', 0, 0, 1, 1).toJson().containsKey('colour_hex'), isFalse);
    });
  });

  testWidgets('a tidy layout scores 100 and says so', (tester) async {
    await _pump(tester, _Harness());
    expect(find.text('100'), findsOneWidget);
    expect(find.text('Looks good! No problems found.'), findsOneWidget);
    expect(find.textContaining('comfortable for watching'), findsOneWidget);
  });

  testWidgets('dragging a piece onto another gives instant feedback, undo takes it back', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    final pxPerMetre = _scale(tester, 'coffee table', 1.1);

    // Pull the coffee table up onto the sofa.
    await tester.drag(_piece('coffee table'), Offset(0, -1.0 * pxPerMetre));
    await tester.pump();
    expect(find.textContaining('overlap'), findsWidgets);
    expect(find.text('100'), findsNothing);

    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(find.textContaining('overlap'), findsNothing);
    expect(find.text('100'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2)); // let any autosave timer finish
  });

  testWidgets('a move is saved automatically after a short pause, with the new position', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    final pxPerMetre = _scale(tester, 'coffee table', 1.1);

    await tester.drag(_piece('coffee table'), Offset(0.5 * pxPerMetre, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.saved, isEmpty, reason: 'must wait for the pause before saving');

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(h.saved, hasLength(1));
    expect(_savedItem(h, 'coffee table').xM, greaterThan(1.95));
    expect(find.text('All changes saved'), findsOneWidget);
  });

  testWidgets('pieces snap to the wall and stay inside the room', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    final pxPerMetre = _scale(tester, 'TV cabinet', 1.6);

    await tester.drag(_piece('TV cabinet'), Offset(0, 5 * pxPerMetre)); // far beyond the room
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    final tv = _savedItem(h, 'tv stand');
    expect(tv.yM + tv.depthM, closeTo(4.0, 1e-6), reason: 'magnets to the front wall, never outside');
  });

  testWidgets('mirror flips every piece left to right', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    await tester.tap(find.text('Flip left ↔ right'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(_savedItem(h, 'sofa').xM, closeTo(5 - 1.5 - 2.1, 1e-6));
    expect(_savedItem(h, 'tv stand').xM, closeTo(5 - 1.7 - 1.6, 1e-6));
  });

  testWidgets('tapping a piece lets you rotate it', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    expect(find.text('Rotate'), findsNothing);
    await tester.tap(_piece('sofa'));
    await tester.pump();
    expect(find.text('Rotate'), findsOneWidget);
    expect(find.text('Selected: sofa'), findsOneWidget);

    await tester.tap(find.text('Rotate'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    final sofa = _savedItem(h, 'sofa');
    expect((sofa.widthM, sofa.depthM), (0.9, 2.1));
  });

  testWidgets('a selected piece can be removed', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    await tester.tap(_piece('coffee table'));
    await tester.pump();
    await tester.tap(find.text('Remove'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(h.saved.last.items.map((i) => i.furnitureType), isNot(contains('coffee table')));
  });

  testWidgets('add a piece: it lands in free space and is marked as suggested', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    await tester.tap(find.text('Add a piece'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('single sofa'));
    await tester.pumpAndSettle();
    expect(find.text('Size of the single sofa'), findsOneWidget, reason: 'the real size is asked for');
    await tester.tap(find.text('Save')); // keep the catalogue size
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();

    final added = h.saved.last.items.last;
    expect(added.furnitureType, 'armchair');
    expect(added.suggested, isTrue);
    expect((added.widthM, added.depthM), (0.85, 0.85));
    // Not on top of anything.
    for (final o in h.saved.last.items.where((i) => i != added)) {
      final apart = added.xM + added.widthM <= o.xM || o.xM + o.widthM <= added.xM ||
          added.yM + added.depthM <= o.yM || o.yM + o.depthM <= added.yM;
      expect(apart, isTrue, reason: 'overlaps ${o.furnitureType}');
    }
  });

  testWidgets('dragging a piece up or down moves it and does not scroll the page', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable).first);
    final before = scrollable.position.pixels;
    final pxPerMetre = _scale(tester, 'coffee table', 1.1);

    await tester.drag(_piece('coffee table'), Offset(0, 0.6 * pxPerMetre));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();

    expect(scrollable.position.pixels, before);
    expect(_savedItem(h, 'coffee table').yM, greaterThan(1.3));
  });

  testWidgets('a plain tap selects a piece but changes and saves nothing', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    await tester.tap(_piece('sofa'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Rotate'), findsOneWidget);
    expect(h.saved, isEmpty);
    expect(find.text('Undo').evaluate().isNotEmpty, isTrue);
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Undo')).onPressed, isNull);
  });

  testWidgets('a failed save is shown and can be retried by tapping', (tester) async {
    final h = _Harness(failSave: true);
    await _pump(tester, h);
    await tester.tap(find.text('Flip left ↔ right'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Could not save. Tap to retry.'), findsOneWidget);
  });

  testWidgets('"back to suggested layout" only appears after an edit and asks first', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    expect(find.text('Back to suggested layout'), findsNothing);

    await tester.tap(find.text('Flip left ↔ right'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Back to suggested layout'), findsOneWidget);

    await tester.tap(find.text('Back to suggested layout'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Back to suggested layout')));
    await tester.pumpAndSettle();
    expect(h.resets, 1);
  });

  testWidgets('an already edited layout offers the reset button straight away', (tester) async {
    await _pump(tester, _Harness(), edited: true);
    expect(find.text('Back to suggested layout'), findsOneWidget);
    expect(find.text('Edited by you'), findsOneWidget);
  });

  // --- v1.3: custom sizes, doors and windows, arrange for me ----------------------------

  LayoutPlan messy() => LayoutPlan(roomLengthM: 5, roomWidthM: 4, items: [
        _item('sofa', 1, 1, 2.1, 0.9),
        _item('coffee table', 1.5, 1.2, 1.1, 0.6),
        _item('tv stand', 1.2, 1.0, 1.6, 0.45),
        _item('armchair', 1.8, 1.0, 0.85, 0.85),
      ]);

  Finder field(int index) => find.byType(TextFormField).at(index);

  testWidgets('a custom size can be entered when adding a piece', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    await tester.tap(find.text('Add a piece'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('side table'));
    await tester.pumpAndSettle();
    await tester.enterText(field(0), '70');
    await tester.enterText(field(1), '45');
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    final added = h.saved.last.items.last;
    expect((added.widthM, added.depthM), (0.7, 0.45));
  });

  testWidgets('sizes that make no sense are refused with the allowed range', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    await tester.tap(find.text('Add a piece'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('side table'));
    await tester.pumpAndSettle();

    await tester.enterText(field(0), '900'); // wider than the 5 m room
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a number between 10 and 500 cm.'), findsOneWidget);

    await tester.enterText(field(0), 'abc');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter a number between'), findsOneWidget);
    expect(h.saved, isEmpty);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(h.saved, isEmpty, reason: 'cancel adds nothing');
  });

  testWidgets('resizing a selected piece keeps it inside the room', (tester) async {
    final h = _Harness();
    await _pump(tester, h, plan: LayoutPlan(roomLengthM: 5, roomWidthM: 4, items: [_item('bookshelf', 4.0, 0, 0.9, 0.35)]));
    await tester.tap(_piece('bookshelf'));
    await tester.pump();
    await tester.tap(find.text('Size'));
    await tester.pumpAndSettle();
    await tester.enterText(field(0), '200'); // wider: 4.0 + 2.0 would leave the room
    await tester.enterText(field(1), '40');
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    final shelf = h.saved.last.items.single;
    expect((shelf.widthM, shelf.depthM), (2.0, 0.4));
    expect(shelf.xM + shelf.widthM, lessThanOrEqualTo(5.0 + 1e-9));
  });

  testWidgets('"Arrange for me" removes the clutter, explains itself, and can be undone', (tester) async {
    final h = _Harness();
    await _pump(tester, h, plan: messy());
    expect(find.textContaining('overlap'), findsWidgets);

    await _arrange(tester);
    expect(find.text('Why it is arranged this way'), findsOneWidget);
    expect(find.textContaining('The sofa is against'), findsOneWidget);
    expect(find.textContaining('overlap'), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(h.saved, isNotEmpty, reason: 'the arrangement is saved like any edit');

    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(find.text('Why it is arranged this way'), findsNothing);
    expect(find.textContaining('overlap'), findsWidgets, reason: 'back to the messy plan');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('"Arrange for me" uses the best layout first, then another one at random each time', (tester) async {
    LayoutEditor.arrangeRandom = math.Random(7);
    final h = _Harness();
    await _pump(tester, h, plan: messy());
    final layouts = arrangeLayouts(messy());
    expect(layouts.length, greaterThan(1));
    Offset sofaAt(LayoutPlan p) {
      final sofa = p.items.firstWhere((i) => i.furnitureType == 'sofa');
      return Offset(sofa.xM, sofa.yM);
    }

    Future<Offset> press() async {
      await _arrange(tester);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      return sofaAt(h.saved.last);
    }

    final first = await press();
    expect(first, sofaAt(messy().withItems(layouts.first.items)), reason: 'the best one first');
    expect(find.text('Why it is arranged this way'), findsOneWidget);
    var before = first;
    for (var i = 0; i < 4; i++) {
      final next = await press();
      final plan = h.saved.last;
      expect(samePlan(plan, messy().withItems(layouts.first.items)) || next != before, isTrue,
          reason: 'never the layout that is already on screen');
      expect(layouts.any((l) => samePlan(messy().withItems(l.items), plan)), isTrue, reason: "one of the planner's");
      before = next;
    }
  });

  testWidgets('a manual change hides the explanation, which no longer applies', (tester) async {
    final h = _Harness();
    await _pump(tester, h, plan: messy());
    await _arrange(tester);
    expect(find.text('Why it is arranged this way'), findsOneWidget);
    await tester.tap(find.text('Flip left ↔ right'));
    await tester.pump();
    expect(find.text('Why it is arranged this way'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('doors and windows can be added, are drawn, and are saved with the plan', (tester) async {
    final h = _Harness();
    await _pump(tester, h);
    expect(find.byType(OpeningSymbol), findsNothing, reason: 'no door or window: nothing is drawn');

    await tester.tap(find.text('Add door'));
    await tester.pump();
    await tester.tap(find.text('Add window'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.byType(OpeningSymbol), findsNWidgets(2));
    final openings = h.saved.last.openings;
    expect(openings.map((o) => o.kind), ['door', 'window']);
    expect(openings.every((o) => o.wall == 'top'), isTrue);
    expect(openings[0].offsetM + openings[0].widthM <= openings[1].offsetM + 1e-9 ||
        openings[1].offsetM + openings[1].widthM <= openings[0].offsetM + 1e-9, isTrue,
        reason: 'the window must not sit on top of the door');
  });

  testWidgets('a door can be dragged along its wall and moved to the next wall', (tester) async {
    final h = _Harness();
    final plan = LayoutPlan(
      roomLengthM: 5,
      roomWidthM: 4,
      items: [_item('sofa', 1.5, 3.0, 2.1, 0.9)],
      openings: const [LayoutOpening(kind: 'door', wall: 'top', offsetM: 0.5, widthM: 0.9)],
    );
    await _pump(tester, h, plan: plan);
    final symbol = find.byType(OpeningSymbol);
    final pxPerMetre = _scale(tester, 'sofa', 2.1);

    await tester.drag(symbol, Offset(1.5 * pxPerMetre, 0));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(h.saved.last.openings.single.offsetM, greaterThan(1.0));
    expect(h.saved.last.openings.single.wall, 'top');

    await tester.tap(symbol);
    await tester.pump();
    await tester.tap(find.text('Move to next wall'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(h.saved.last.openings.single.wall, 'right');
  });

  testWidgets('furniture in front of a door is called out', (tester) async {
    final h = _Harness();
    await _pump(
      tester,
      h,
      plan: LayoutPlan(
        roomLengthM: 5,
        roomWidthM: 4,
        items: [_item('sofa', 0.5, 0.1, 2.1, 0.9)],
        openings: const [LayoutOpening(kind: 'door', wall: 'top', offsetM: 0.8, widthM: 0.9)],
      ),
    );
    expect(find.textContaining('blocks the door'), findsOneWidget);
    expect(find.textContaining('space in front of the door is clear'), findsNothing);
  });

  testWidgets('a door and window are listed in the legend only when there are some', (tester) async {
    await _pump(tester, _Harness());
    expect(find.text('door'), findsNothing);
    await tester.tap(find.text('Add door'));
    await tester.pump();
    expect(find.text('door'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('colours put on the plan elsewhere while a move is not saved yet are kept by the save', (tester) async {
    final h = _Harness();
    final plan = _goodPlan();
    await _pump(tester, h, plan: plan);
    await tester.tap(find.text('Flip left ↔ right'));                  // a change, saved in 1.2 s
    await tester.pump(const Duration(milliseconds: 300));
    // Meanwhile a colour set is used on the style page: the same plan, coloured.
    final coloured = plan.withItems([for (final i in plan.items) i.withColour('#123456')]);
    await _pump(tester, h, plan: coloured);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    final last = h.saved.last;
    expect(last.items.every((i) => i.colourHex == '#123456'), isTrue, reason: 'the colours stay');
    final sofa = last.items.firstWhere((i) => i.furnitureType == 'sofa');
    final before = plan.items.firstWhere((i) => i.furnitureType == 'sofa');
    expect(sofa.xM, isNot(closeTo(before.xM, 0.001)), reason: 'and so does the move');
  });
}
