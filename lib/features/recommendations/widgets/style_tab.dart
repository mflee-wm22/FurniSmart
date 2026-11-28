import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../../core/utils/colour_utils.dart';
import '../../../data/models/recommendations.dart';
import '../../../data/models/room_analysis.dart';
import '../../../data/models/style.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/colour_palette.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/first_tip.dart';
import '../../analysis/current_analysis_controller.dart';
import 'colour_preview_sheet.dart';
import 'style_photo_card.dart';

final _styleOverviewProvider = FutureProvider.autoDispose.family<StyleOverview, String>(
    (ref, analysisId) => ref.read(furniSmartRepositoryProvider).styleOverview(analysisId));

/// One style's colours for this room (palette and the best colours per furniture type).
final styleDetailProvider = FutureProvider.autoDispose.family<StyleRecommendation, (String, String)>(
    (ref, key) => ref.read(furniSmartRepositoryProvider).styleRecommendation(key.$1, key.$2));

/// "Lazy styling": pick MUJI / Nordic / Modern / Industrial / Cream and get a
/// colour for each furniture piece, checked against the wall and floor.
class StyleTab extends ConsumerStatefulWidget {
  const StyleTab({super.key, required this.analysis});
  final RoomAnalysis analysis;

  @override
  ConsumerState<StyleTab> createState() => _StyleTabState();
}

class _StyleTabState extends ConsumerState<StyleTab> {
  String? _selected;

  /// Show the choice at once, remember it on the server (so History shows it too).
  Future<void> _choose(String key) async {
    setState(() => _selected = key);
    try {
      await ref.read(currentAnalysisProvider.notifier).chooseStyle(key);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final overview = ref.watch(_styleOverviewProvider(widget.analysis.id));

    return overview.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => MessageView(
        icon: Icons.cloud_off,
        message: e is ApiException ? t.apiError(e) : t.errGeneric,
        actionLabel: t.actionRetry,
        onAction: () => ref.invalidate(_styleOverviewProvider(widget.analysis.id)),
      ),
      data: (o) {
        final style = _selected ?? widget.analysis.selectedStyle ?? o.matches.first.style;
        final scores = {for (final m in o.matches) m.style: m.score};
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            FirstTip(
              id: 'style',
              icon: Icons.style_outlined,
              title: t.tipStyleTitle,
              lines: [t.tipStyle1, t.tipStyle2, t.tipStyle3],
            ),
            Text(t.styleIntro, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 12),
            _SurfaceRow(wall: o.wallColour, floor: o.floorColour),
            const SizedBox(height: 12),
            Text(t.styleClosest(t.styleName(o.matches.first.style)), style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            SizedBox(
              height: 92,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final key in styleKeys)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _StyleCard(
                        styleKey: key,
                        score: key == roomStyle ? null : scores[key] ?? 0,
                        selected: key == style,
                        onTap: () => _choose(key),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _StyleDetail(analysis: widget.analysis, styleKey: style, onPickStyle: _choose),
          ],
        );
      },
    );
  }
}

class _SurfaceRow extends StatelessWidget {
  const _SurfaceRow({required this.wall, required this.floor});
  final DominantColour? wall;
  final DominantColour? floor;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    if (wall == null && floor == null) return const SizedBox.shrink();
    return Row(
      children: [
        if (wall != null) ...[_Surface(label: t.analysisWall, hex: wall!.hexCode), const SizedBox(width: 16)],
        if (floor != null) _Surface(label: t.analysisFloor, hex: floor!.hexCode),
      ],
    );
  }
}

class _Surface extends StatelessWidget {
  const _Surface({required this.label, required this.hex});
  final String label;
  final String hex;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: colorFromHex(hex),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            ),
          ),
          const SizedBox(width: 8),
          Text(label),
        ],
      );
}

class _StyleCard extends StatelessWidget {
  const _StyleCard({required this.styleKey, required this.score, required this.selected, required this.onTap});
  final String styleKey;

  /// How close the room already is; null for "For your room" (made for it).
  final double? score;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          width: 120,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? scheme.primary : Colors.transparent, width: 2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(t.styleName(styleKey),
                  style: Theme.of(context).textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (score case final score?) ...[
                Text(t.styleMatch(score.round().toString()), style: Theme.of(context).textTheme.bodySmall),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: score / 100, minHeight: 6),
                ),
              ] else
                Row(children: [
                  Icon(Icons.auto_awesome, size: 16, color: scheme.primary),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(t.styleRoomCard,
                        style: Theme.of(context).textTheme.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                ]),
            ],
          ),
        ),
      ),
    );
  }
}

/// A style's colours per furniture type, best first.
Map<String, List<String>> picksByTypeOf(StyleRecommendation d) {
  final out = <String, List<String>>{};
  for (final p in d.picks) {
    out.putIfAbsent(p.furnitureType, () => []).add(p.hexCode);
  }
  return out;
}

/// The furniture types this room has (seen in the photo or on its plan): the style list shows
/// only those, not every type the server gives colours for. Before there is anything (an empty
/// room without a plan) the usual living-room pieces are shown.
Set<String> roomFurnitureTypes(RoomAnalysis analysis, LayoutPlan? plan) {
  final types = {
    for (final f in analysis.detectedFurniture) f.className,
    for (final i in plan?.items ?? const <LayoutItem>[]) i.furnitureType,
  };
  return types.isEmpty ? {'sofa', 'armchair', 'coffee table', 'tv stand', 'rug'} : types;
}

class _StyleDetail extends ConsumerWidget {
  const _StyleDetail({required this.analysis, required this.styleKey, this.onPickStyle});
  final RoomAnalysis analysis;
  final String styleKey;
  final ValueChanged<String>? onPickStyle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final detail = ref.watch(styleDetailProvider((analysis.id, styleKey)));
    final plan = ref.watch(currentAnalysisProvider.select((c) => c?.recommendations?.layout));
    final inRoom = roomFurnitureTypes(analysis, plan);
    final theme = Theme.of(context);

    return detail.when(
      loading: () => const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
      error: (e, _) => Text(e is ApiException ? t.apiError(e) : t.errGeneric,
          style: TextStyle(color: theme.colorScheme.error)),
      data: (d) {
        final byType = <String, List<StylePick>>{};
        for (final p in d.picks) {
          byType.putIfAbsent(p.furnitureType, () => []).add(p);
        }
        // In the preview each item only offers this style's colours for its type.
        final picksByType = picksByTypeOf(d);
        final name = t.styleName(styleKey);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t.styleDescription(styleKey), style: theme.textTheme.bodyMedium),
            if (styleKey == roomStyle) const _HarmonyRules(),
            const SizedBox(height: 12),
            Text(t.stylePalette, style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                height: 28,
                child: Row(children: [for (final h in d.palette) Expanded(child: ColoredBox(color: colorFromHex(h)))]),
              ),
            ),
            const SizedBox(height: 16),
            Text(t.stylePicks, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            for (final entry in byType.entries.where((e) => inRoom.contains(e.key)))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(t.furniture(entry.key)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final p in entry.value)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Tooltip(
                          message: '${p.hexCode} • ${p.score.round()}',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => showColourPreview(context,
                                analysis: analysis,
                                colours: d.palette,
                                initialHex: p.hexCode,
                                initialFurnitureType: entry.key,
                                picksByType: picksByType,
                                styleName: name),
                            child: ColourChip(hex: p.hexCode, size: 40),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            StylePhotoCard(
              analysis: analysis,
              styleKey: styleKey,
              styleName: name,
              palette: d.palette,
              picksByType: picksByType,
              onPickStyle: onPickStyle,
            ),
          ],
        );
      },
    );
  }
}

/// "For your room": the colour rules its colours come from (complementary, analogous, neutral),
/// each with its colours and how well they fit the room. Tap a colour to try it in the photo.
class _HarmonyRules extends ConsumerWidget {
  const _HarmonyRules();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final current = ref.watch(currentAnalysisProvider);
    final recs = current?.recommendations;
    if (current == null || recs == null || recs.colourRecommendations.isEmpty) return const SizedBox.shrink();
    final labels = {
      HarmonyRule.complementary: (t.ruleComplementary, t.ruleComplementaryDesc),
      HarmonyRule.analogous: (t.ruleAnalogous, t.ruleAnalogousDesc),
      HarmonyRule.neutral: (t.ruleNeutral, t.ruleNeutralDesc),
    };
    final all = [for (final r in recs.colourRecommendations) r.recommendedHex];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        margin: EdgeInsets.zero,
        child: ExpansionTile(
          shape: const Border(),
          leading: Icon(Icons.palette_outlined, color: theme.colorScheme.primary),
          title: Text(t.styleRoomWhy, style: theme.textTheme.titleSmall),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final rule in HarmonyRule.values)
              if (recs.colourRecommendations.any((r) => r.ruleType == rule)) ...[
                Text(labels[rule]!.$1, style: theme.textTheme.titleSmall),
                Text(labels[rule]!.$2, style: theme.textTheme.bodySmall),
                const SizedBox(height: 6),
                Wrap(spacing: 10, runSpacing: 6, children: [
                  for (final r in recs.colourRecommendations.where((r) => r.ruleType == rule))
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => showColourPreview(context,
                          analysis: current.analysis, colours: all, initialHex: r.recommendedHex),
                      child: ColourChip(hex: r.recommendedHex, caption: '${r.harmonyScore.round()}'),
                    ),
                ]),
                const SizedBox(height: 12),
              ],
            Text(t.harmonyNote, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
