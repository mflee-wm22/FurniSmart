import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/theme/app_theme.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/features/recommendations/widgets/layout_plan_view.dart';
import 'package:furnismart/l10n/l10n.dart';

final _plan = LayoutPlan.fromJson({
  'room_length_m': 6.2,
  'room_width_m': 5.3,
  'items': [
    {'furniture_type': 'rug', 'x_m': 1.5, 'y_m': 1.95, 'width_m': 2, 'depth_m': 1.4, 'status': 'existing'},
    {'furniture_type': 'tv stand', 'x_m': 0.4, 'y_m': 0, 'width_m': 1.6, 'depth_m': 0.45, 'status': 'existing'},
    {'furniture_type': 'cabinet', 'x_m': 4.6, 'y_m': 0, 'width_m': 1.0, 'depth_m': 0.45, 'status': 'existing'},
    {'furniture_type': 'dining table', 'x_m': 2.9, 'y_m': 2.4, 'width_m': 1.4, 'depth_m': 0.9, 'status': 'existing'},
    {'furniture_type': 'potted plant', 'x_m': 0, 'y_m': 4.9, 'width_m': 0.4, 'depth_m': 0.4, 'status': 'existing'},
    {'furniture_type': 'sofa', 'x_m': 2.0, 'y_m': 0, 'width_m': 2.2, 'depth_m': 0.95, 'status': 'suggested'},
    {'furniture_type': 'coffee table', 'x_m': 2.5, 'y_m': 1.4, 'width_m': 1.2, 'depth_m': 0.6, 'status': 'suggested'},
  ],
});

Widget _app(Locale locale) => MaterialApp(
      theme: AppTheme.light(),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: LayoutPlanView(plan: _plan))),
    );

void main() {
  testWidgets('layout plan draws every item with its translated name', (tester) async {
    await tester.pumpWidget(_app(const Locale('zh')));
    await tester.pumpAndSettle();
    final t = lookupAppLocalizations(const Locale('zh'));
    for (final name in [t.furnSofa, t.furnCoffeeTable, t.furnTvStand, t.furnRug]) {
      expect(find.text(name), findsWidgets, reason: name);
    }
    expect(find.text(t.layoutSuggested), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
