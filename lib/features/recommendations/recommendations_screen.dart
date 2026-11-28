import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/validators.dart';
import '../../data/models/recommendations.dart';
import '../../data/models/room_analysis.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/colour_palette.dart';
import '../../shared/widgets/feedback.dart';
import '../../shared/widgets/first_tip.dart';
import '../../shared/widgets/save_analysis_button.dart';
import '../analysis/current_analysis_controller.dart';
import '../analysis/room_type_selector.dart';
import '../report/report_button.dart';
import 'layout/plan_compare.dart';
import 'layout/room_view_screen.dart';
import 'layout/layout_editor.dart';
import 'widgets/colour_preview_sheet.dart';
import 'widgets/measure_dialog.dart';
import 'widgets/style_tab.dart';

/// Recommendations Module (RSW3 UD2) plus v1.1 extras: optional room size,
/// 2D layout plan, style presets and furniture colour preview.
class RecommendationsScreen extends ConsumerStatefulWidget {
  const RecommendationsScreen({super.key, this.openLayout});

  /// Changes each time the user asks for the Layout page (see Routes.recommendationsLayout).
  final String? openLayout;

  @override
  ConsumerState<RecommendationsScreen> createState() => _RecommendationsScreenState();
}

class _RecommendationsScreenState extends ConsumerState<RecommendationsScreen> with SingleTickerProviderStateMixin {
  // Our own controller (not DefaultTabController) so the screen can go back to Layout: the
  // screen stays alive between visits and used to reopen on the last page seen, e.g. Colours.
  late final _tabs = TabController(length: 4, vsync: this);
  final _formKey = GlobalKey<FormState>();
  final _length = TextEditingController();
  final _width = TextEditingController();
  String? _prefilledFor;
  bool _busy = false;
  bool _autoSyncFailed = false;
  bool _syncScheduled = false;

  /// The room-size fields are folded into one line once there is a plan (v1.28).
  bool _sizeOpen = false;

  @override
  void didUpdateWidget(RecommendationsScreen old) {
    super.didUpdateWidget(old);
    if (widget.openLayout != null && widget.openLayout != old.openLayout) _showLayout();
  }

  void _showLayout() {
    if (_tabs.index != 0) _tabs.animateTo(0);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _length.dispose();
    _width.dispose();
    super.dispose();
  }

  /// Show the user's own dimensions again when a saved analysis is reopened.
  /// Estimated sizes are not put in the fields, so "empty = estimate" stays true.
  void _prefill(CurrentAnalysis current) {
    if (_prefilledFor == current.analysis.id) return;
    _prefilledFor = current.analysis.id;
    // Another room: start on its plan, not on the page the last room was left on.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _tabs.index = 0;
    });
    final recs = current.recommendations;
    final typed = recs != null && !recs.dimensionsEstimated;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _length.text = typed ? _fmt(recs.roomLengthM) : '';
      _width.text = typed ? _fmt(recs.roomWidthM) : '';
    });
  }

  static String _fmt(double v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  /// "Generate" / "Regenerate" button: uses the sizes typed in the form.
  Future<void> _generate(CurrentAnalysis current) async {
    final t = context.l10n;
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;
    final length = Validators.parseDimension(_length.text);
    final width = Validators.parseDimension(_width.text);
    if ((length == null) != (width == null)) {
      showSnack(context, t.valDimensionPair, error: true);
      return;
    }
    if (!await _confirmReplacingEdits(current.recommendations)) return;
    await _run(current.analysis.id, length, width);
  }

  /// "Update recommendations" after detections were corrected, and "back to the
  /// suggested layout": keeps the sizes the user typed (or lets the server estimate them again).
  ///
  /// [keepEdits]: keep the user's own layout and only add or remove the pieces that corrected
  /// detections changed (nothing is lost, so no question is asked).
  Future<void> _regenerateSameSize(CurrentAnalysis current, {bool confirm = true, bool keepEdits = false}) async {
    final recs = current.recommendations;
    if (confirm && !keepEdits && !await _confirmReplacingEdits(recs)) return;
    setState(() => _busy = true);
    try {
      await ref.read(currentAnalysisProvider.notifier).refreshRecommendations(keepEdits: keepEdits);
      _autoSyncFailed = false;
    } on ApiException catch (e) {
      _autoSyncFailed = true; // do not retry by itself; the button stays for the user
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Furniture or room type was corrected after the plan was made: bring the plan up to date by
  /// itself, keeping everything the user arranged.
  void _autoSync(CurrentAnalysis current) {
    final recs = current.recommendations;
    if (recs == null || !current.analysis.recommendationsStale || _busy || _autoSyncFailed || _syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _syncScheduled = false;
      if (!mounted) return;
      final latest = ref.read(currentAnalysisProvider);
      if (latest == null || !latest.analysis.recommendationsStale) return;
      await _regenerateSameSize(latest, confirm: false, keepEdits: true);
    });
  }

  /// Regenerating throws the hand-made layout away, so ask first.
  Future<bool> _confirmReplacingEdits(Recommendations? recs) async {
    if (recs == null || !recs.layoutEdited) return true;
    final t = context.l10n;
    return confirmDialog(context,
        title: t.recRegenerateConfirmTitle, message: t.recRegenerateConfirmMessage, confirmLabel: t.recRegenerate);
  }

  /// Room size from one piece the user measured (instead of the automatic guess).
  Future<void> _measure(CurrentAnalysis current) async {
    final picked = await showMeasureDialog(context, current.analysis);
    if (picked == null || !mounted) return;
    if (!await _confirmReplacingEdits(current.recommendations)) return;
    _length.clear();
    _width.clear();
    await _run(current.analysis.id, null, null, reference: picked);
  }

  Future<void> _run(String analysisId, double? length, double? width, {(String, double)? reference}) async {
    final t = context.l10n;
    setState(() => _busy = true);
    try {
      final recs = await ref.read(furniSmartRepositoryProvider).generateRecommendations(analysisId,
          lengthM: length, widthM: width, referenceFurnitureId: reference?.$1, referenceWidthM: reference?.$2);
      ref.read(currentAnalysisProvider.notifier).setRecommendations(recs);
      if (mounted) setState(() => _sizeOpen = false);
      _showLayout(); // the new plan is what the user wants to see
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final current = ref.watch(currentAnalysisProvider);
    if (current == null) {
      return Scaffold(
        appBar: AppBar(title: Text(t.recTitle)),
        body: MessageView(
          icon: Icons.lightbulb_outline,
          message: t.recNeedRoom,
          actionLabel: t.recAnalyseRoom,
          onAction: () => context.go(Routes.analysis),
        ),
      );
    }
    _prefill(current);
    _autoSync(current);
    final recs = current.recommendations;
    // Colours recommended for this room, best first: the plan paints new pieces with them.
    final planColours = recs == null
        ? const <String>[]
        : ([...recs.colourRecommendations]..sort((a, b) => b.harmonyScore.compareTo(a.harmonyScore)))
            .map((r) => r.recommendedHex)
            .toSet()
            .toList();
    // The chosen style's colours per type: new pieces in the 2D plan are drawn in them.
    final style = current.analysis.selectedStyle;
    final styleDetail = style == null ? null : ref.watch(styleDetailProvider((current.analysis.id, style))).value;
    final stylePicks = styleDetail == null ? const <String, List<String>>{} : picksByTypeOf(styleDetail);

    return Scaffold(
        appBar: AppBar(
          title: const RoomTitle(),
          actions: [
            if (recs != null)
              IconButton(tooltip: t.helpButton, icon: const Icon(Icons.help_outline), onPressed: _help),
            const ReportButton(),
            if (!current.analysis.isSaved) const SaveAnalysisButton(),
          ],
          bottom: recs == null
              ? null
              : TabBar(
                  controller: _tabs,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [
                    Tab(icon: const Icon(Icons.grid_view), text: t.tabLayout),
                    Tab(icon: const Icon(Icons.style_outlined), text: t.tabStyle),
                    Tab(icon: const Icon(Icons.palette_outlined), text: t.tabColours),
                    Tab(icon: const Icon(Icons.straighten), text: t.tabSize),
                  ],
                ),
        ),
        body: BusyOverlay(
          busy: _busy,
          message: t.recBusy,
          child: recs == null
              ? ListView(padding: const EdgeInsets.all(16), children: [_form(current, null)])
              : TabBarView(
                  controller: _tabs,
                  children: [
                    _scroll([
                      ..._staleBanner(current),
                      FirstTip(
                        id: 'layout',
                        icon: Icons.grid_view,
                        title: t.tipLayoutTitle,
                        lines: [
                          t.tipLayout1,
                          t.tipLayout2(t.layoutArrange),
                          t.tipLayout3(t.roomViewButton),
                          t.tipLayout4,
                        ],
                      ),
                      const RoomTypeSelector(),
                      const SizedBox(height: 16),
                      _form(current, recs),
                      const SizedBox(height: 16),
                      _LayoutCard(
                        recs: recs,
                        colours: planColours,
                        onSave: ref.read(currentAnalysisProvider.notifier).saveLayout,
                        onReset: () => _regenerateSameSize(current, confirm: false),
                        stylePicks: stylePicks,
                        onShow3D: (plan) => RoomViewScreen.open(context, analysisId: current.analysis.id, plan: plan),
                      ),
                    ]),
                    StyleTab(analysis: current.analysis),
                    _scroll([_ColourSection(recs: recs, analysis: current.analysis)]),
                    _scroll([
                      ..._staleBanner(current),
                      const RoomTypeSelector(),
                      const SizedBox(height: 16),
                      _SpaceSection(recs: recs),
                      const SizedBox(height: 16),
                      _ArrangementSection(recs: recs),
                    ]),
                  ],
                ),
      ),
    );
  }

  /// "How to use this page": every tab explained, whenever the user asks.
  void _help() {
    final t = context.l10n;
    showHelpSheet(context, title: t.helpButton, parts: [
      (Icons.grid_view, t.tabLayout, t.helpLayout(t.layoutArrange, t.roomViewButton)),
      (Icons.straighten, t.helpRoomSizeTitle, t.helpRoomSize),
      (Icons.style_outlined, t.tabStyle, t.helpStyle),
      (Icons.palette_outlined, t.tabColours, t.helpColours),
      (Icons.square_foot, t.tabSize, t.helpSize),
      (Icons.share_outlined, t.helpShareTitle, t.helpShare),
    ]);
  }

  Widget _scroll(List<Widget> children) => ListView(padding: const EdgeInsets.all(16), children: children);

  /// Shown when furniture was corrected after the recommendations were made.
  List<Widget> _staleBanner(CurrentAnalysis current) {
    if (!current.analysis.recommendationsStale) return const [];
    final t = context.l10n;
    return [
      WarningBanner(title: t.detStaleTitle, message: t.detStaleMessage),
      const SizedBox(height: 8),
      FilledButton.icon(
        onPressed: () => _regenerateSameSize(current, keepEdits: true),
        icon: const Icon(Icons.refresh),
        label: Text(t.detUpdateRecs),
      ),
      const SizedBox(height: 16),
    ];
  }

  /// With a plan, the room size is one line ("Room size: 4.0 × 3.2 m, estimated from the photo")
  /// with Change; an estimated size stands out and offers to measure a piece.
  Widget _sizeLine(CurrentAnalysis current, Recommendations recs) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final estimated = recs.dimensionsEstimated;
    final colour = estimated ? StatusColours.warning : theme.colorScheme.primary;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: estimated ? StatusColours.warning.withValues(alpha: 0.10) : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: estimated ? Border.all(color: StatusColours.warning) : null,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(estimated ? Icons.warning_amber_rounded : Icons.straighten, color: colour),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.recSizeRow(recs.roomLengthM.toStringAsFixed(1), recs.roomWidthM.toStringAsFixed(1)),
                  style: theme.textTheme.titleSmall),
              Text(estimated ? t.recSizeEstimatedTag : t.recSizeSetTag, style: theme.textTheme.bodySmall),
            ]),
          ),
          TextButton(onPressed: () => setState(() => _sizeOpen = true), child: Text(t.recSizeChange)),
        ]),
        if (estimated && current.analysis.detectedFurniture.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _measure(current),
              icon: const Icon(Icons.straighten, size: 18),
              label: Text(t.recMeasureInline),
            ),
          ),
      ]),
    );
  }

  Widget _form(CurrentAnalysis current, Recommendations? recs) {
    final t = context.l10n;
    if (recs != null && !_sizeOpen) return _sizeLine(current, recs);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Form(
          key: _formKey,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _DimensionField(controller: _length, label: t.recLength)),
              const SizedBox(width: 12),
              Expanded(child: _DimensionField(controller: _width, label: t.recWidth)),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(t.recDimsHint, style: Theme.of(context).textTheme.bodySmall),
        if (recs != null && recs.dimensionsEstimated) ...[
          const SizedBox(height: 8),
          WarningBanner(
            title: t.tabSize,
            message: t.recEstimated(recs.roomLengthM.toStringAsFixed(1), recs.roomWidthM.toStringAsFixed(1)),
          ),
          // Only while the size is a guess, and only if there is a piece to measure.
          if (current.analysis.detectedFurniture.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _measure(current),
                icon: const Icon(Icons.straighten, size: 18),
                label: Text(t.recMeasureInline),
              ),
            ),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => _generate(current),
          icon: const Icon(Icons.auto_awesome),
          label: Text(recs == null ? t.recGenerate : t.recRegenerate),
        ),
      ],
    );
  }
}

class _DimensionField extends StatelessWidget {
  const _DimensionField({required this.controller, required this.label});
  final TextEditingController controller;
  final String label;

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label, suffixText: 'm', errorMaxLines: 3),
        validator: (v) => Validators.optionalRoomDimension(context.l10n, v),
      );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.icon, required this.children});
  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
            ]),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _LayoutCard extends StatelessWidget {
  const _LayoutCard({
    required this.recs,
    required this.onSave,
    required this.onReset,
    required this.colours,
    this.stylePicks = const {},
    this.onShow3D,
  });

  final Recommendations recs;
  final List<String> colours;
  final Map<String, List<String>> stylePicks;
  final void Function(LayoutPlan plan)? onShow3D;
  final Future<void> Function(LayoutPlan plan) onSave;
  final Future<void> Function() onReset;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final plan = recs.layout;
    return _Section(
      title: t.layoutTitle,
      icon: Icons.grid_view,
      children: [
        plan == null
            ? Text(t.layoutLegacy)
            : LayoutEditor(
                plan: plan,
                edited: recs.layoutEdited,
                colours: colours,
                onSave: onSave,
                onReset: onReset,
                stylePicks: stylePicks,
                onShow3D: onShow3D,
              ),
        if (plan != null) ...[const SizedBox(height: 12), const PlanCompareButton()],
      ],
    );
  }
}

class _SpaceSection extends StatelessWidget {
  const _SpaceSection({required this.recs});
  final Recommendations recs;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final s = recs.spaceSummary;
    final ratio = (s.occupancyPct / 100).clamp(0.0, 1.0);
    return _Section(
      title: t.sizeTitle,
      icon: Icons.straighten,
      children: [
        if (s.highOccupancy) ...[
          WarningBanner(title: t.highOccupancyTitle, message: t.highOccupancyMessage),
          const SizedBox(height: 12),
        ],
        Text(t.spaceSummary(s.roomAreaM2.toStringAsFixed(1), s.occupiedAreaM2.toStringAsFixed(1),
            s.remainingAreaM2.toStringAsFixed(1))),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: ratio,
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
          color: s.highOccupancy ? StatusColours.warning : StatusColours.good,
        ),
        const SizedBox(height: 4),
        Text(t.spaceOccupied(s.occupancyPct.toStringAsFixed(0)), style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        for (final size in recs.sizeSuggestions)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(size.fits ? Icons.check_circle_outline : Icons.block,
                color: size.fits ? StatusColours.good : StatusColours.danger),
            title: Text(size.sizeLabel == null ? t.furniture(size.furnitureType) : t.sizeLabel(size.sizeLabel!)),
            subtitle: Text(t.message(size.message.code, size.message.params)),
          ),
      ],
    );
  }
}

class _ColourSection extends StatelessWidget {
  const _ColourSection({required this.recs, required this.analysis});
  final Recommendations recs;
  final RoomAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final labels = {
      HarmonyRule.complementary: (t.ruleComplementary, t.ruleComplementaryDesc),
      HarmonyRule.analogous: (t.ruleAnalogous, t.ruleAnalogousDesc),
      HarmonyRule.neutral: (t.ruleNeutral, t.ruleNeutralDesc),
    };
    final allHex = [for (final r in recs.colourRecommendations) r.recommendedHex];

    return _Section(
      title: t.coloursTitle,
      icon: Icons.palette_outlined,
      children: [
        for (final rule in HarmonyRule.values)
          if (recs.colourRecommendations.any((r) => r.ruleType == rule)) ...[
            Text(labels[rule]!.$1, style: Theme.of(context).textTheme.titleSmall),
            Text(labels[rule]!.$2, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                for (final r in recs.colourRecommendations.where((r) => r.ruleType == rule))
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () =>
                        showColourPreview(context, analysis: analysis, colours: allHex, initialHex: r.recommendedHex),
                    child: ColourChip(hex: r.recommendedHex, caption: '${r.harmonyScore.round()}'),
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],
        Text(t.harmonyNote, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => showColourPreview(context, analysis: analysis, colours: allHex),
          icon: const Icon(Icons.format_paint_outlined),
          label: Text(t.previewButton),
        ),
      ],
    );
  }
}

class _ArrangementSection extends StatelessWidget {
  const _ArrangementSection({required this.recs});
  final Recommendations recs;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final empty = recs.arrangementSuggestions.isNotEmpty && recs.arrangementSuggestions.first.scenario == 'empty';
    final tips = [
      for (final a in recs.arrangementSuggestions) t.message(a.message.code, a.message.params),
    ].where((text) => text.isNotEmpty);

    return _Section(
      title: empty ? t.tipsEmptyTitle : t.tipsTitle,
      icon: Icons.weekend_outlined,
      children: [
        for (final text in tips)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.arrow_right, size: 20)),
                const SizedBox(width: 4),
                Expanded(child: Text(text)),
              ],
            ),
          ),
      ],
    );
  }
}
