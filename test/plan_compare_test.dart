import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/data/models/room_analysis.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/analysis/current_analysis_controller.dart';
import 'package:furnismart/features/recommendations/layout/plan_compare.dart';
import 'package:furnismart/l10n/l10n.dart';

import 'report_test_data.dart';

class _FakeRepo extends Fake implements FurniSmartRepository {
  final saves = <List<String>>[];

  @override
  Future<List<SavedPlan>> saveSavedPlans(String analysisId, List<SavedPlan> plans) async {
    saves.add([for (final p in plans) p.name]);
    return plans;
  }
}

LayoutPlan _crowded(LayoutPlan base) =>
    // The sofa moved onto the coffee table: an overlap, so a worse plan.
    base.withItems([
      for (final i in base.items)
        i.furnitureType == 'sofa' ? LayoutItem.fromJson({...i.toJson(), 'x_m': 1.0, 'y_m': 1.0}) : i,
    ]);

void main() {
  test('plan figures: score, problems and free floor', () {
    final plan = sampleRecs().layout!;
    final good = PlanFigures(plan), bad = PlanFigures(_crowded(plan));
    expect(good.freePct, greaterThan(0));
    expect(good.freePct, lessThan(100));
    expect(bad.problems, greaterThan(good.problems));
    expect(bad.score, lessThan(good.score));
  });

  testWidgets('save plans A and B, compare, and the better one is marked', (tester) async {
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final repo = _FakeRepo();
    final c = ProviderContainer(overrides: [
      furniSmartRepositoryProvider.overrideWithValue(repo),
      currentSessionProvider.overrideWithValue(null),
    ]);
    addTearDown(c.dispose);
    final ctrl = c.read(currentAnalysisProvider.notifier)
      ..setAnalysis(sampleRoom())
      ..setRecommendations(sampleRecs());

    await tester.pumpWidget(UncontrolledProviderScope(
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
        home: const Scaffold(body: SingleChildScrollView(child: PlanCompareCard())),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Compare'), findsNothing);              // nothing saved yet

    await tester.tap(find.text('Save this plan as Plan A'));
    await tester.pumpAndSettle();
    expect(find.text('Plan A'), findsOneWidget);

    // Nothing changed since: saving it again would be a duplicate, so the button is off.
    expect(find.textContaining('This plan is the same as Plan A'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Save this plan as Plan B')).onPressed, isNull);

    // A worse arrangement becomes the current plan, saved as Plan B.
    ctrl.setRecommendations(sampleRecs().withLayout(_crowded(sampleRecs().layout!), edited: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save this plan as Plan B'));
    await tester.pumpAndSettle();
    expect(repo.saves.last, ['Plan A', 'Plan B']);

    await tester.tap(find.text('Compare'));
    // The plan pictures are drawn off-screen in the background: pump frames, don't wait for them.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Current plan'), findsOneWidget);
    expect(find.text('Fit score'), findsOneWidget);
    // Current (crowded) vs Plan A (good): Plan A wins the score.
    final scoreA = PlanFigures(sampleRecs().layout!).score.toString();
    expect(find.text(scoreA), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsWidgets);
    expect(find.text('Use this plan'), findsOneWidget);       // only saved plans can be used
  });

  test('the same plan with its pieces in another order is still the same', () {
    final plan = sampleRecs().layout!;
    expect(samePlan(plan, plan.withItems(plan.items.reversed.toList())), isTrue);
    expect(samePlan(plan, _crowded(plan)), isFalse);
  });
}
