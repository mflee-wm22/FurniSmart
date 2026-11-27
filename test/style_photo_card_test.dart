import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/core/providers.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/data/repositories/furnismart_repository.dart';
import 'package:furnismart/features/analysis/current_analysis_controller.dart';
import 'package:furnismart/features/recommendations/widgets/colour_schemes.dart';
import 'package:furnismart/features/recommendations/widgets/style_photo_card.dart';
import 'package:furnismart/l10n/l10n.dart';

import 'report_test_data.dart';

/// A 1x1 PNG.
final _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1,
  8, 6, 0, 0, 0, 0x1F, 0x15, 0xC4, 0x89, 0, 0, 0, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF,
  0xC0, 0, 0, 3, 1, 1, 0, 0x18, 0xDD, 0x8D, 0xB0, 0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _Repo extends Fake implements FurniSmartRepository {
  final previews = <Map<String, String>>[];
  final saved = <LayoutPlan>[];

  @override
  Future<Uint8List> recolourPreview(String analysisId, Map<String, String> colours) async {
    previews.add(Map.of(colours));
    return _png;
  }

  @override
  Future<(LayoutPlan, SpaceSummary)> saveLayout(String analysisId, LayoutPlan plan) async {
    saved.add(plan);
    return (
      plan,
      const SpaceSummary(roomAreaM2: 20, occupiedAreaM2: 5, remainingAreaM2: 15, occupancyPct: 25, highOccupancy: false),
    );
  }

  @override
  Future<void> saveStyle(String analysisId, String? style) async {}

  /// What the server keeps for the room (v1.25).
  ColourSets stored = const ColourSets();

  @override
  Future<ColourSets> saveColourSets(String analysisId, ColourSets sets) async => stored = sets;
}

void main() {
  setUp(LegacyColourSets.clearMemory);

  testWidgets('a style repaints the photo by itself, can go back to the own colours, and is saved to the plan',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    final container = ProviderContainer(overrides: [
      furniSmartRepositoryProvider.overrideWithValue(repo),
      currentSessionProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    // The plan's sofa is the photo's sofa (f1).
    final recs = sampleRecs();
    final plan = recs.layout!;
    final linked = plan.withItems([
      for (final i in plan.items)
        i.furnitureType == 'sofa'
            ? LayoutItem(furnitureType: 'sofa', xM: i.xM, yM: i.yM, widthM: i.widthM, depthM: i.depthM,
                suggested: false, photoId: 'f1', photoXM: i.xM, photoYM: i.yM)
            : i,
    ]);
    final ctrl = container.read(currentAnalysisProvider.notifier);
    ctrl.setAnalysis(sampleRoom());
    ctrl.setRecommendations(recs.withLayout(linked, edited: false));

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
        home: Scaffold(
          body: SingleChildScrollView(
            child: StylePhotoCard(
              analysis: container.read(currentAnalysisProvider)!.analysis,
              styleKey: 'muji',
              styleName: 'MUJI',
              palette: const ['#EDE3D1', '#B58A5B'],
              picksByType: const {
                'sofa': ['#EDE3D1', '#9CAF88'],
                'coffee table': ['#B58A5B'],
              },
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Repainted by itself in the style's first sofa colour.
    expect(repo.previews.single, {'f1': '#EDE3D1'});
    expect(find.text('Your room in MUJI colours'), findsOneWidget);

    // Keep my colours: nothing repainted; then back to the style.
    await tester.tap(find.text('Keep my colours'));
    await tester.pump();
    expect(find.text('Showing your furniture in its own colours.'), findsOneWidget);
    await tester.tap(find.text("Use the style's colours"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(repo.previews, hasLength(1), reason: 'the same picture again comes from memory');

    // Save as a colour set (named by default "MUJI 1"): the photo's sofa and the new coffee table
    // get the style's colours in the plan.
    await tester.ensureVisible(find.text('Save as a colour set'));
    await tester.tap(find.text('Save as a colour set'));
    await tester.pumpAndSettle();
    expect(find.text('Name this colour set'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final stored = repo.saved.single;
    expect(stored.items.firstWhere((i) => i.furnitureType == 'sofa').colourHex, '#EDE3D1');
    expect(stored.items.firstWhere((i) => i.furnitureType == 'coffee table').colourHex, '#B58A5B');
    expect(stored.items.firstWhere((i) => i.furnitureType == 'sofa').photoId, 'f1');
    expect(find.text('Saved as “MUJI 1”'), findsOneWidget);
    expect(find.text('My colour sets (1/3)'), findsOneWidget);

    // A second set that keeps the photo's own colours; then back to the first one.
    await tester.ensureVisible(find.text('Keep my colours'));
    await tester.tap(find.text('Keep my colours'));
    await tester.pump();
    await tester.ensureVisible(find.text('Save as a colour set'));
    await tester.tap(find.text('Save as a colour set'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'As it is');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(repo.saved.last.items.firstWhere((i) => i.furnitureType == 'sofa').colourHex, isNull);
    expect(find.text('My colour sets (2/3)'), findsOneWidget);
    await tester.ensureVisible(find.text('MUJI 1'));
    await tester.tap(find.text('MUJI 1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(repo.saved.last.items.firstWhere((i) => i.furnitureType == 'sofa').colourHex, '#EDE3D1');
    expect(find.text('Saved as “MUJI 1”'), findsOneWidget);
    // Kept on the server, so another phone sees them too.
    expect(repo.stored.sets.map((s) => s.name), ['MUJI 1', 'As it is']);
    expect(repo.stored.activeSet?.name, 'MUJI 1');
  });

  testWidgets('the new pieces (not in the photo) get the style colour, can be given another, and are saved with the set',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 3400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    final container = ProviderContainer(overrides: [
      furniSmartRepositoryProvider.overrideWithValue(repo),
      currentSessionProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    final ctrl = container.read(currentAnalysisProvider.notifier);
    ctrl.setAnalysis(sampleRoom());
    ctrl.setRecommendations(sampleRecs());          // new: a coffee table and a rug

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
        home: Scaffold(
          body: SingleChildScrollView(
            child: StylePhotoCard(
              analysis: container.read(currentAnalysisProvider)!.analysis,
              styleKey: 'muji',
              styleName: 'MUJI',
              palette: const ['#EDE3D1', '#B58A5B', '#333333'],
              picksByType: const {
                'sofa': ['#EDE3D1'],
                'coffee table': ['#B58A5B', '#6B4F3A'],
                'rug': ['#EDE3D1'],
              },
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Colours of the new pieces'), findsOneWidget);
    expect(find.text('Preview these colours in 3D'), findsOneWidget);

    // The coffee table gets a colour of the style's palette that is not its first pick.
    await tester.ensureVisible(find.widgetWithText(ActionChip, 'coffee table'));
    await tester.tap(find.widgetWithText(ActionChip, 'coffee table'));
    await tester.pumpAndSettle();
    expect(find.text('This style recommends'), findsOneWidget);
    expect(find.text('Other colours of this style'), findsOneWidget);
    await tester.tap(find.text('#333333'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Save as a colour set'));
    await tester.tap(find.text('Save as a colour set'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final plan = repo.saved.single;
    expect(plan.items.firstWhere((i) => i.furnitureType == 'coffee table').colourHex, '#333333');
    expect(plan.items.firstWhere((i) => i.furnitureType == 'rug').colourHex, '#EDE3D1');
    expect(repo.stored.sets.single.styleColours['coffee table'], '#333333');
    expect(find.text('Saved as “MUJI 1”'), findsOneWidget);

    // Another colour for it: no longer the saved set.
    await tester.ensureVisible(find.widgetWithText(ActionChip, 'coffee table'));
    await tester.tap(find.widgetWithText(ActionChip, 'coffee table'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('#6B4F3A'));
    await tester.pumpAndSettle();
    expect(find.text('Save as a colour set'), findsOneWidget);
  });
}
