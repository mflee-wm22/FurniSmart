import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/core/settings/app_settings.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/analysis/current_analysis_controller.dart';
import 'package:furnismart/features/recommendations/layout/room_view_screen.dart';
import 'package:furnismart/features/recommendations/recommendations_screen.dart';
import 'package:furnismart/l10n/l10n.dart';
import 'package:furnismart/shared/widgets/first_tip.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'report_test_data.dart';

class _Repo extends Fake implements FurniSmartRepository {}

Future<(ProviderContainer, SharedPreferences)> _container(Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  final c = ProviderContainer(overrides: [
    furniSmartRepositoryProvider.overrideWithValue(_Repo()),
    currentSessionProvider.overrideWithValue(null),
    sharedPreferencesProvider.overrideWithValue(p),
  ]);
  addTearDown(c.dispose);
  return (c, p);
}

Widget _app(ProviderContainer c, Widget home) => UncontrolledProviderScope(
      container: c,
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
  testWidgets('a first-time tip shows until "Got it", and the tutorial brings it back', (tester) async {
    final (c, prefs) = await _container({});
    Widget tip() => _app(c, const Scaffold(body: FirstTip(id: 'demo', title: 'Hello', lines: ['Line one'])));
    await tester.pumpWidget(tip());
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('Line one'), findsOneWidget);

    await tester.tap(find.text('Got it'));
    await tester.pump();
    expect(find.text('Hello'), findsNothing);
    expect(prefs.getBool('tip.demo'), isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(tip());
    expect(find.text('Hello'), findsNothing, reason: 'remembered');

    await FirstTip.showAllAgain(prefs);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(tip());
    expect(find.text('Hello'), findsOneWidget);
  });

  testWidgets('the Layout page: a tip, the room size on one line, plan comparison and help behind buttons',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final (c, _) = await _container({});
    c.read(currentAnalysisProvider.notifier)
      ..setAnalysis(sampleRoom())
      ..setRecommendations(sampleRecs());
    await tester.pumpWidget(_app(c, const RecommendationsScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Your room, seen from above'), findsOneWidget);
    // The size is one line (estimated here), the fields only after "Change".
    expect(find.text('Room size: 4.0 × 3.0 m'), findsOneWidget);
    expect(find.text('estimated from the photo'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNWidgets(2));

    // Plan comparison: one button, its card in a sheet.
    expect(find.text('Compare plans'), findsNothing);
    await tester.dragUntilVisible(find.text('Save and compare plans'), find.byType(TabBarView), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save and compare plans'));
    await tester.pumpAndSettle();
    expect(find.text('Compare plans'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10)); // close the sheet
    await tester.pumpAndSettle();

    // Help: every tab explained.
    await tester.tap(find.byTooltip('How to use this page'));
    await tester.pumpAndSettle();
    expect(find.text('How to use this page'), findsOneWidget);
    expect(find.text('Room size'), findsOneWidget);
    await tester.dragUntilVisible(find.text('Report'), find.byType(BottomSheet), const Offset(0, -200));
    expect(find.text('Report'), findsOneWidget);
  });

  test('the 3D view keeps a picture per plan for the report', () {
    final plan = sampleRecs().layout!;
    final moved = plan.withItems([plan.items.first.copyWith(xM: 2), ...plan.items.skip(1)]);
    final jpeg = Uint8List.fromList([1, 2, 3]);
    RoomViewScreen.keepShot('a1', plan, jpeg);
    expect(RoomViewScreen.shotFor('a1', plan), jpeg);
    expect(RoomViewScreen.shotFor('a1', moved), isNull, reason: 'another arrangement');
    expect(RoomViewScreen.shotFor('a2', plan), isNull, reason: 'another room');
  });
}
