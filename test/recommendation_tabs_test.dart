import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/core/settings/app_settings.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/analysis/current_analysis_controller.dart';
import 'package:furnismart/features/recommendations/recommendations_screen.dart';
import 'package:furnismart/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'report_test_data.dart';

class _Repo extends Fake implements FurniSmartRepository {}

Future<ProviderContainer> _container(_Repo repo, Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  final c = ProviderContainer(overrides: [
    furniSmartRepositoryProvider.overrideWithValue(repo),
    currentSessionProvider.overrideWithValue(null),
    sharedPreferencesProvider.overrideWithValue(p),
  ]);
  addTearDown(c.dispose);
  return c;
}

void main() {
  testWidgets('"Get recommendations" opens the Layout page even if another tab was open', (tester) async {
    final c = await _container(_Repo(), {});
    c.read(currentAnalysisProvider.notifier)
      ..setAnalysis(sampleRoom())
      ..setRecommendations(sampleRecs());
    Widget app(String? open) => UncontrolledProviderScope(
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
            home: RecommendationsScreen(openLayout: open),
          ),
        );
    await tester.pumpWidget(app(null));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Size & tips'));
    await tester.pumpAndSettle();
    expect(DefaultTabController.maybeOf(tester.element(find.byType(TabBarView))), isNull);
    TabController tabs() => tester.widget<TabBar>(find.byType(TabBar)).controller!;
    expect(tabs().index, 2);
    await tester.pumpWidget(app('1'));       // the Room tab's button was pressed
    await tester.pumpAndSettle();
    expect(tabs().index, 0);
  });
}
