import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/recommendations.dart';
import '../../../data/models/room_analysis.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/feedback.dart';
import '../../analysis/current_analysis_controller.dart';
import '../../report/plan_image.dart';
import '../piece_colours_provider.dart';
import 'layout_check_text.dart';
import 'layout_checker.dart';

/// Numbers that make two plans easy to compare.
class PlanFigures {
  PlanFigures(this.plan) : report = checkLayout(plan);

  final LayoutPlan plan;
  final LayoutReport report;

  int get score => report.score;
  int get problems => report.errors + report.warnings;
  int get pieces => plan.items.length;

  /// Share of the floor not covered by furniture (rugs do not count), 0-100.
  double get freePct {
    final area = plan.roomLengthM * plan.roomWidthM;
    if (area <= 0) return 0;
    final used = plan.items.where((i) => i.furnitureType != 'rug').fold<double>(0, (s, i) => s + i.widthM * i.depthM);
    return (100 - used / area * 100).clamp(0, 100).toDouble();
  }

  List<LayoutCheck> get issues => [for (final c in report.checks) if (c.status != CheckStatus.pass) c];
}

/// True when two plans have the same room, pieces and doors/windows (to the centimetre),
/// whatever order the pieces are listed in.
bool samePlan(LayoutPlan a, LayoutPlan b) {
  String cm(double v) => (v * 100).round().toString();
  List<String> keys(LayoutPlan p) => [
        for (final i in p.items)
          'i:${i.furnitureType}:${cm(i.xM)}:${cm(i.yM)}:${cm(i.widthM)}:${cm(i.depthM)}:${i.suggested}:${i.colourHex ?? ''}',
        for (final o in p.openings) 'o:${o.kind}:${o.wall}:${cm(o.offsetM)}:${cm(o.widthM)}',
      ]..sort();
  if (cm(a.roomLengthM) != cm(b.roomLengthM) || cm(a.roomWidthM) != cm(b.roomWidthM)) return false;
  final ka = keys(a), kb = keys(b);
  if (ka.length != kb.length) return false;
  for (var i = 0; i < ka.length; i++) {
    if (ka[i] != kb[i]) return false;
  }
  return true;
}

/// Below the 2D plan (v1.28): one button that opens the plan comparison in a sheet, so the
/// page stays short. It says how many plans are saved.
class PlanCompareButton extends ConsumerWidget {
  const PlanCompareButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final saved = ref.watch(currentAnalysisProvider.select((c) => c?.analysis.savedPlans.length ?? 0));
    return OutlinedButton.icon(
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
            child: const SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(0, 0, 0, 16),
              child: PlanCompareCard(bare: true),
            ),
          ),
        ),
      ),
      icon: const Icon(Icons.compare),
      label: Text(saved == 0 ? t.cmpOpen : '${t.cmpOpen} · ${t.cmpOpenCount(saved)}'),
    );
  }
}

/// Save the plan as A/B/C, see the saved ones, open the comparison.
class PlanCompareCard extends ConsumerStatefulWidget {
  const PlanCompareCard({super.key, this.bare = false});

  /// In the sheet of [PlanCompareButton]: no card around it.
  final bool bare;

  @override
  ConsumerState<PlanCompareCard> createState() => _PlanCompareCardState();
}

class _PlanCompareCardState extends ConsumerState<PlanCompareCard> {
  bool _busy = false;

  static String nextName(AppLocalizations t, List<SavedPlan> saved) {
    for (final letter in const ['A', 'B', 'C']) {
      final name = t.cmpPlanName(letter);
      if (!saved.any((p) => p.name == name)) return name;
    }
    return t.cmpPlanName('${saved.length + 1}');
  }

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted && done != null) showSnack(context, done);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final current = ref.watch(currentAnalysisProvider);
    final plan = current?.recommendations?.layout;
    if (current == null || plan == null) return const SizedBox.shrink();
    final saved = current.analysis.savedPlans;
    final full = saved.length >= 3;
    final name = nextName(t, saved);
    // Saving the same arrangement twice would only make a pointless comparison.
    final duplicate = saved.where((p) => samePlan(p.plan, plan)).firstOrNull;

    final content = Padding(
        padding: widget.bare ? const EdgeInsets.fromLTRB(16, 0, 16, 0) : const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.compare, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Text(t.cmpTitle, style: theme.textTheme.titleMedium),
          ]),
          const SizedBox(height: 4),
          Text(t.cmpHint, style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy || full || duplicate != null
                ? null
                : () => _run(() => ref.read(currentAnalysisProvider.notifier).savePlanForCompare(name),
                    done: t.cmpSaved(name)),
            icon: const Icon(Icons.bookmark_add_outlined),
            label: Text(t.cmpSave(name)),
          ),
          if (duplicate != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: [
                Icon(Icons.info_outline, size: 16, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Expanded(child: Text(t.cmpDuplicate(duplicate.name), style: theme.textTheme.bodySmall)),
              ]),
            )
          else if (full)
            Padding(padding: const EdgeInsets.only(top: 4), child: Text(t.cmpFull, style: theme.textTheme.bodySmall)),
          for (var i = 0; i < saved.length; i++)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: _ScoreBadge(score: PlanFigures(saved[i].plan).score),
              title: Text(saved[i].name),
              subtitle: Text(t.cmpSavedOn(
                  DateFormat.MMMd(Localizations.localeOf(context).toLanguageTag()).add_jm().format(saved[i].savedAt))),
              trailing: IconButton(
                tooltip: t.actionDelete,
                icon: const Icon(Icons.delete_outline),
                onPressed: _busy
                    ? null
                    : () async {
                        final ok = await confirmDialog(context,
                            title: t.cmpDeleteTitle(saved[i].name), message: t.cmpDeleteMessage);
                        if (ok && mounted) {
                          await _run(() => ref.read(currentAnalysisProvider.notifier).deleteSavedPlan(i),
                              done: t.msgDeleted);
                        }
                      },
              ),
            ),
          if (saved.isNotEmpty) ...[
            const SizedBox(height: 4),
            FilledButton.icon(
              onPressed: _busy
                  ? null
                  : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ComparePlansScreen())),
              icon: const Icon(Icons.compare_arrows),
              label: Text(t.cmpCompare),
            ),
          ],
        ]),
      );
    return widget.bare ? content : Card(child: content);
  }
}

class _ScoreBadge extends StatelessWidget {
  const _ScoreBadge({required this.score});
  final int score;
  static const size = 40.0;

  @override
  Widget build(BuildContext context) {
    final colour = score >= 80 ? StatusColours.good : score >= 60 ? StatusColours.warning : StatusColours.danger;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: colour, width: 3)),
      child: Text('$score', style: TextStyle(fontWeight: FontWeight.w700, color: colour, fontSize: size * 0.36)),
    );
  }
}

/// Two plans side by side: picture, fit score, problems, free floor, pieces, and what is wrong in each.
class ComparePlansScreen extends ConsumerStatefulWidget {
  const ComparePlansScreen({super.key});

  @override
  ConsumerState<ComparePlansScreen> createState() => _ComparePlansScreenState();
}

class _ComparePlansScreenState extends ConsumerState<ComparePlansScreen> {
  // -1 = the current plan, 0.. = saved plans.
  int _left = -1;
  int _right = 0;
  bool _busy = false;

  Future<void> _use(int index, SavedPlan saved) async {
    final t = context.l10n;
    final ok = await confirmDialog(context,
        title: t.cmpUse, message: t.cmpUseConfirm(saved.name), confirmLabel: t.cmpUse);
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(currentAnalysisProvider.notifier).useSavedPlan(index);
      if (mounted) showSnack(context, t.cmpUsed(saved.name));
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
    final plan = current?.recommendations?.layout;
    if (current == null || plan == null) return Scaffold(appBar: AppBar(title: Text(t.cmpTitle)));
    final saved = current.analysis.savedPlans;
    final pieceColours = ref.watch(pieceColoursProvider).value;
    final names = <int, String>{-1: t.cmpCurrent, for (var i = 0; i < saved.length; i++) i: saved[i].name};
    final left = names.containsKey(_left) ? _left : -1;
    final right = names.containsKey(_right) ? _right : (saved.isEmpty ? -1 : 0);
    LayoutPlan planOf(int i) => i < 0 ? plan : saved[i].plan;
    final a = PlanFigures(planOf(left)), b = PlanFigures(planOf(right));

    Widget picker(int value, ValueChanged<int> onChanged) => DropdownButton<int>(
          value: value,
          isExpanded: true,
          items: [for (final e in names.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => v == null ? null : setState(() => onChanged(v)),
        );

    Widget column(int index, PlanFigures f) {
      final sizeChanged = index >= 0 &&
          ((f.plan.roomLengthM - plan.roomLengthM).abs() > 0.05 || (f.plan.roomWidthM - plan.roomWidthM).abs() > 0.05);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _PlanPicture(
            plan: f.plan,
            colours: current.recommendations!.colourRecommendations.map((c) => c.recommendedHex).toList(),
            colourOf: pieceColours?.of),
        if (index >= 0) ...[
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: _busy || sizeChanged ? null : () => _use(index, saved[index]),
            child: Text(t.cmpUse),
          ),
          if (sizeChanged) Text(t.cmpSizeChanged, style: Theme.of(context).textTheme.bodySmall),
        ],
      ]);
    }

    return Scaffold(
      appBar: AppBar(title: Text(t.cmpTitle)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: picker(left, (v) => _left = v)),
          const SizedBox(width: 12),
          Expanded(child: picker(right, (v) => _right = v)),
        ]),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: column(left, a)),
          const SizedBox(width: 12),
          Expanded(child: column(right, b)),
        ]),
        const SizedBox(height: 16),
        _MetricRow(label: t.cmpScore, a: '${a.score}', b: '${b.score}', better: _cmp(a.score, b.score)),
        _MetricRow(label: t.cmpProblems, a: '${a.problems}', b: '${b.problems}', better: _cmp(b.problems, a.problems)),
        _MetricRow(
            label: t.cmpFree,
            a: '${a.freePct.round()}%',
            b: '${b.freePct.round()}%',
            better: _cmp(a.freePct.round(), b.freePct.round())),
        _MetricRow(label: t.cmpPieces, a: '${a.pieces}', b: '${b.pieces}', better: 0),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _IssueList(issues: a.issues)),
          const SizedBox(width: 12),
          Expanded(child: _IssueList(issues: b.issues)),
        ]),
      ]),
    );
  }

  /// 1: left is better, -1: right is better, 0: the same.
  static int _cmp(num left, num right) => left == right ? 0 : (left > right ? 1 : -1);
}

class _PlanPicture extends StatefulWidget {
  const _PlanPicture({required this.plan, required this.colours, this.colourOf});
  final LayoutPlan plan;
  final List<String> colours;
  final String? Function(LayoutItem item)? colourOf;

  @override
  State<_PlanPicture> createState() => _PlanPictureState();
}

class _PlanPictureState extends State<_PlanPicture> {
  Future<Uint8List>? _png;
  LayoutPlan? _for;
  Object? _colourFor;

  @override
  Widget build(BuildContext context) {
    // Drawn again for another plan, or when the room's piece colours arrive.
    if (!identical(_for, widget.plan) || _colourFor != widget.colourOf) {
      _for = widget.plan;
      _colourFor = widget.colourOf;
      final t = context.l10n;
      _png = renderPlanPng(widget.plan,
          label: t.furniture, colours: widget.colours, maxWidthPx: 600, colourOf: widget.colourOf);
    }
    return AspectRatio(
      aspectRatio: widget.plan.roomLengthM / widget.plan.roomWidthM,
      child: FutureBuilder<Uint8List>(
        future: _png,
        builder: (_, snap) => snap.hasData
            ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(snap.data!, fit: BoxFit.contain))
            : const Center(child: CircularProgressIndicator()),
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.label, required this.a, required this.b, required this.better});
  final String label;
  final String a;
  final String b;
  final int better;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    Widget value(String text, bool wins) => Expanded(
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(text, style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: wins ? FontWeight.w700 : FontWeight.w400, color: wins ? StatusColours.good : null)),
            if (wins) ...[
              const SizedBox(width: 4),
              Tooltip(message: t.cmpBetter, child: const Icon(Icons.check_circle, size: 16, color: StatusColours.good)),
            ],
          ]),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(children: [
        Text(label, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        Row(children: [value(a, better > 0), value(b, better < 0)]),
        const Divider(height: 12),
      ]),
    );
  }
}

class _IssueList extends StatelessWidget {
  const _IssueList({required this.issues});
  final List<LayoutCheck> issues;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    if (issues.isEmpty) {
      return Row(children: [
        const Icon(Icons.check_circle, size: 16, color: StatusColours.good),
        const SizedBox(width: 6),
        Expanded(child: Text(t.cmpNoProblems, style: theme.textTheme.bodySmall)),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final c in issues)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(c.status == CheckStatus.error ? Icons.error : Icons.warning_amber,
                size: 16, color: c.status == CheckStatus.error ? StatusColours.danger : StatusColours.warning),
            const SizedBox(width: 6),
            Expanded(child: Text(t.layoutCheckText(c), style: theme.textTheme.bodySmall)),
          ]),
        ),
    ]);
  }
}
