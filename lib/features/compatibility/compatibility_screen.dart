import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../app/routes.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/colour_utils.dart';
import '../../core/utils/image_pick.dart';
import '../../data/models/compatibility_result.dart';
import '../../data/models/history.dart';
import '../../data/models/room_analysis.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/colour_palette.dart';
import '../../shared/widgets/detection_overlay.dart';
import '../../shared/widgets/feedback.dart';
import '../../shared/widgets/photo_viewer.dart';
import '../../shared/widgets/save_analysis_button.dart';
import '../analysis/current_analysis_controller.dart';
import '../history/history_controller.dart';

/// Compatibility Check Module (RSW3 UD3). Compares a product photo or screenshot
/// (IKEA, Lazada, Shopee, ...) against the palette of ANY of the user's rooms:
/// the one being worked on, or one saved in History.
///
/// Every result is stored with the room it was checked against, so it is kept for
/// as long as that room is (saved rooms: forever; unsaved drafts: 24 hours).
class CompatibilityScreen extends ConsumerStatefulWidget {
  const CompatibilityScreen({super.key});

  @override
  ConsumerState<CompatibilityScreen> createState() => _CompatibilityScreenState();
}

/// The room a product is being compared against.
class _Target {
  const _Target({
    required this.analysis,
    required this.checks,
    required this.isCurrent,
  });
  final RoomAnalysis analysis;
  final List<CompatibilityResult> checks;
  final bool isCurrent; // the room being worked on (others come from History)
}

class _CompatibilityScreenState extends ConsumerState<CompatibilityScreen> {
  PickedImage? _product;
  bool _busy = false;

  /// A saved room picked from History. Null = the room being worked on.
  AnalysisDetail? _other;
  late List<CompatibilityResult> _otherChecks;

  Future<void> _pick() async {
    try {
      final img = await ImagePick.pick(ImageSource.gallery);
      if (img != null) setState(() => _product = img);
    } on ImagePickFailure catch (e) {
      if (mounted) showSnack(context, e.text(context.l10n), error: true);
    }
  }

  Future<void> _chooseRoom() async {
    final current = ref.read(currentAnalysisProvider);
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _RoomPicker(currentId: current?.analysis.id, currentTitle: current?.analysis.title),
    );
    if (picked == null || !mounted) return;
    if (picked == current?.analysis.id) {
      setState(() => _other = null);
      return;
    }
    setState(() => _busy = true);
    try {
      final detail = await ref.read(furniSmartRepositoryProvider).analysisDetail(picked);
      if (!mounted) return;
      setState(() {
        _other = detail;
        _otherChecks = [...detail.compatibilityChecks];
      });
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _calculate(_Target target) async {
    final img = _product;
    if (img == null) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(furniSmartRepositoryProvider)
          .checkCompatibility(target.analysis.id, img.bytes, filename: img.filename);
      if (target.isCurrent) {
        ref.read(currentAnalysisProvider.notifier).addCheck(result);
      } else if (mounted) {
        setState(() => _otherChecks = [result, ..._otherChecks]);
      }
      if (target.analysis.isSaved) ref.invalidate(historyProvider); // the check count changed
      if (mounted) setState(() => _product = null);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(_Target target, CompatibilityResult check) async {
    final t = context.l10n;
    if (!await confirmDialog(context, title: t.compDeleteCheck, message: t.compDeleteConfirm)) return;
    try {
      await ref.read(furniSmartRepositoryProvider).deleteCompatibilityCheck(check.id);
      if (target.isCurrent) {
        ref.read(currentAnalysisProvider.notifier).removeCheck(check.id);
      } else if (mounted) {
        setState(() => _otherChecks = [for (final c in _otherChecks) if (c.id != check.id) c]);
      }
      if (target.analysis.isSaved) ref.invalidate(historyProvider);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final current = ref.watch(currentAnalysisProvider);
    final other = _other;

    final _Target? target = other != null
        ? _Target(analysis: other.analysis, checks: _otherChecks, isCurrent: false)
        : current == null
            ? null
            : _Target(analysis: current.analysis, checks: current.checks, isCurrent: true);

    if (target == null) {
      return Scaffold(
        appBar: AppBar(title: Text(t.compTitle)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const _IntroCard(),
            const SizedBox(height: 16),
            Text(t.compPickRoomHint, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: _chooseRoom, icon: const Icon(Icons.history), label: Text(t.compChangeRoom)),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => context.go(Routes.analysis),
              icon: const Icon(Icons.add_a_photo_outlined),
              label: Text(t.recAnalyseRoom),
            ),
          ],
        ),
      );
    }

    final theme = Theme.of(context);
    final latest = target.checks.isEmpty ? null : target.checks.first;

    return Scaffold(
      appBar: AppBar(title: Text(t.compTitle), actions: [if (target.isCurrent) const SaveAnalysisButton()]),
      body: BusyOverlay(
        busy: _busy,
        message: t.compBusy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (latest == null) ...[const _IntroCard(), const SizedBox(height: 12)],
            _RoomCard(target: target, onChange: _chooseRoom),
            const SizedBox(height: 12),
            if (!target.analysis.isSaved)
              Card(
                color: theme.colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t.compUnsavedBanner(target.analysis.title)),
                    const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      onPressed: () => promptSaveAnalysis(context, ref),
                      icon: const Icon(Icons.bookmark_add_outlined),
                      label: Text(t.compSaveRoom),
                    ),
                  ]),
                ),
              )
            else
              Text(t.compSavedWith(target.analysis.title), style: theme.textTheme.bodySmall),
            const SizedBox(height: 16),
            if (_product != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: TapToZoom(
                  onOpen: () => showPhotoViewer(context,
                      title: t.compProduct, builder: (_, _) => Image.memory(_product!.bytes, fit: BoxFit.contain)),
                  child: Image.memory(_product!.bytes, height: 240, width: double.infinity, fit: BoxFit.contain),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _calculate(target),
                icon: const Icon(Icons.calculate_outlined),
                label: Text(t.compCalculate),
              ),
              TextButton(onPressed: () => setState(() => _product = null), child: Text(t.actionCancel)),
            ] else
              OutlinedButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(t.compUpload),
              ),
            const SizedBox(height: 4),
            Text(t.compTip, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
            if (latest != null) ...[
              const SizedBox(height: 24),
              CompatibilityReport(result: latest),
            ],
            if (target.checks.length > 1) ...[
              const SizedBox(height: 24),
              Text(t.compEarlier, style: theme.textTheme.titleSmall),
              for (final c in target.checks.skip(1))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(c.productImageUrl,
                        width: 48, height: 48, fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            SizedBox(width: 48, height: 48, child: ColoredBox(color: colorFromHex(c.productColour.hexCode)))),
                  ),
                  title: Text(t.compPercent(c.compatibilityScorePct.round().toString())),
                  subtitle: Text(DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag()).add_jm().format(c.createdAt)),
                  onTap: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      child: SingleChildScrollView(child: CompatibilityReport(result: c)),
                    ),
                  ),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (c.hasColourClash) const Icon(Icons.warning_amber, color: StatusColours.danger),
                    IconButton(
                      tooltip: t.compDeleteCheck,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _delete(target, c),
                    ),
                  ]),
                ),
            ],
            if (latest != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _delete(target, latest),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(t.compDeleteCheck),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RoomCard extends StatelessWidget {
  const _RoomCard({required this.target, required this.onChange});
  final _Target target;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final a = target.analysis;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              GestureDetector(
                onTap: () => showPhotoViewer(
                  context,
                  title: a.title,
                  hasBoxes: !a.isEmptyRoom,
                  builder: (_, show) => DetectionOverlay(analysis: a, showBoxes: show, rounded: false),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(a.imageUrl, width: 56, height: 56, fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox(width: 56, height: 56, child: Icon(Icons.image))),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.compAgainst(a.title), style: theme.textTheme.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text(
                    [if (target.isCurrent) t.compCurrentRoom, if (!a.isSaved) t.compUnsavedTag].join(' • '),
                    style: theme.textTheme.bodySmall,
                  ),
                ]),
              ),
              TextButton(onPressed: onChange, child: Text(t.compChangeRoom)),
            ]),
            const SizedBox(height: 8),
            ColourPalette(colours: a.dominantColours),
          ],
        ),
      ),
    );
  }
}

/// Bottom sheet: the room being worked on first, then every room saved in History.
class _RoomPicker extends ConsumerWidget {
  const _RoomPicker({required this.currentId, required this.currentTitle});
  final String? currentId;
  final String? currentTitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final history = ref.watch(historyProvider);
    final items = history.value?.items ?? const <HistoryItem>[];
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(t.compPickRoomTitle, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (currentId != null)
              ListTile(
                leading: const Icon(Icons.edit_location_alt_outlined),
                title: Text(currentTitle ?? ''),
                subtitle: Text(t.compCurrentRoom),
                onTap: () => Navigator.pop(context, currentId),
              ),
            if (history.isLoading && items.isEmpty) const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator())),
            for (final item in items.where((i) => i.id != currentId))
              ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(item.imageUrl, width: 48, height: 48, fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox(width: 48, height: 48, child: Icon(Icons.image))),
                ),
                title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Row(children: [
                  for (final hex in item.palette)
                    Container(
                      width: 14,
                      height: 14,
                      margin: const EdgeInsets.only(right: 3),
                      decoration: BoxDecoration(color: Color(int.parse('FF${hex.substring(1)}', radix: 16)), borderRadius: BorderRadius.circular(3)),
                    ),
                  if (item.compatibilityCheckCount > 0) Flexible(child: Text('  ${t.historyChecks(item.compatibilityCheckCount)}')),
                ]),
                onTap: () => Navigator.pop(context, item.id),
              ),
            if (!history.isLoading && items.where((i) => i.id != currentId).isEmpty)
              Padding(padding: const EdgeInsets.all(16), child: Text(t.compNoOtherRooms)),
          ],
        ),
      ),
    );
  }
}

/// Why one product colour scored as it did, in words (null for checks made before v1.7).
String? reasonText(AppLocalizations t, ProductColourScore c) {
  final where = c.against ?? 'room';
  return switch (c.reason) {
    'close' => t.compReasonClose(where),
    'neutral' => t.compReasonNeutral,
    'neutral_room' => t.compReasonNeutralRoom,
    'analogous' => t.compReasonAnalogous(where),
    'complementary' => t.compReasonComplementary(where),
    'clash' => t.compReasonClash(where),
    _ => null,
  };
}

/// "Your room with it": colour harmony and the number of main colours, before and after.
class _RoomEffectView extends StatelessWidget {
  const _RoomEffectView({required this.effect});
  final RoomEffect effect;

  static const _maxMainColours = 3;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final busy = effect.mainColoursAfter > _maxMainColours && effect.mainColoursAfter > effect.mainColoursBefore;
    final worse = effect.harmonyAfter < effect.harmonyBefore - 10;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(t.compRoomEffectTitle, style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        Text(t.compRoomEffectHarmony(effect.harmonyBefore.round().toString(), effect.harmonyAfter.round().toString())),
        Text(t.compRoomEffectMain(effect.mainColoursBefore, effect.mainColoursAfter)),
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(busy || worse ? Icons.info_outline : Icons.check_circle_outline,
              size: 18, color: busy || worse ? StatusColours.warning : StatusColours.good),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              busy ? t.compRoomEffectBusy(effect.mainColoursAfter) : worse ? t.compRoomEffectWorse : t.compRoomEffectFine,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ]),
      ],
    );
  }
}

/// A network photo that opens the full-screen pinch-to-zoom viewer when tapped.
class _ZoomablePhoto extends StatelessWidget {
  const _ZoomablePhoto({required this.url, required this.title, this.height});
  final String url;
  final String title;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: TapToZoom(
        onOpen: () => showPhotoViewer(context,
            title: title,
            builder: (_, _) => Image.network(url,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Icon(Icons.broken_image, color: Colors.white54, size: 64))),
        child: Image.network(url,
            height: height,
            width: double.infinity,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => SizedBox(height: height, child: const Icon(Icons.image))),
      ),
    );
  }
}

/// "View Compatibility Score (Percentage)": a plain-language verdict, the score,
/// and the two colours that were compared.
class CompatibilityReport extends StatelessWidget {
  const CompatibilityReport({super.key, required this.result});
  final CompatibilityResult result;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final score = result.compatibilityScorePct;
    final (colour, icon, verdict, hint) = result.hasColourClash
        ? (StatusColours.danger, Icons.error_outline, t.compVerdictClash, t.compVerdictClashHint)
        : score >= 75
            ? (StatusColours.good, Icons.check_circle_outline, t.compVerdictGood, t.compVerdictGoodHint)
            : (StatusColours.warning, Icons.info_outline, t.compVerdictOk, t.compVerdictOkHint);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(children: [
              Icon(icon, color: colour, size: 28),
              const SizedBox(width: 8),
              Expanded(child: Text(verdict, style: theme.textTheme.titleMedium?.copyWith(color: colour))),
            ]),
            const SizedBox(height: 4),
            Align(alignment: Alignment.centerLeft, child: Text(hint, style: theme.textTheme.bodyMedium)),
            if (result.productImageUrl.isNotEmpty) ...[
              const SizedBox(height: 12),
              _ZoomablePhoto(url: result.productImageUrl, title: t.compProduct, height: 180),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: 120,
              height: 120,
              child: Stack(fit: StackFit.expand, children: [
                CircularProgressIndicator(value: score / 100, strokeWidth: 10, color: colour,
                    backgroundColor: colour.withValues(alpha: 0.15)),
                Center(child: Text('${score.round()}%', style: theme.textTheme.headlineMedium)),
              ]),
            ),
            const SizedBox(height: 8),
            Text(t.compScoreLabel, style: theme.textTheme.titleSmall),
            const SizedBox(height: 16),
            if (result.productColours.length > 1) ...[
              Align(alignment: Alignment.centerLeft, child: Text(t.compProductColours, style: theme.textTheme.titleSmall)),
              const SizedBox(height: 4),
              Align(alignment: Alignment.centerLeft, child: Text(t.compMultiHint, style: theme.textTheme.bodySmall)),
              const SizedBox(height: 8),
              for (final c in result.productColours)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    ColourChip(hex: c.hexCode, size: 44),
                    const Icon(Icons.compare_arrows),
                    ColourChip(hex: c.matchedRoomHex, size: 44),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(
                          t.compColourLine(c.proportionPct.round().toString(), c.scorePct.round().toString()),
                          style: theme.textTheme.bodyMedium,
                        ),
                        if (reasonText(t, c) case final why?) Text(why, style: theme.textTheme.bodySmall),
                      ]),
                    ),
                  ]),
                ),
            ] else ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Column(children: [
                    Text(t.compProduct),
                    const SizedBox(height: 4),
                    ColourChip(hex: result.productColour.hexCode),
                  ]),
                  const Icon(Icons.compare_arrows),
                  Column(children: [
                    Text(t.compYourRoomColour, textAlign: TextAlign.center),
                    const SizedBox(height: 4),
                    ColourChip(hex: result.matchedRoomHex),
                  ]),
                ],
              ),
              if (result.productColours.isNotEmpty && reasonText(t, result.productColours.first) != null) ...[
                const SizedBox(height: 8),
                Text(reasonText(t, result.productColours.first)!, textAlign: TextAlign.center),
              ],
            ],
            if (result.roomEffect case final effect?) ...[
              const Divider(height: 32),
              _RoomEffectView(effect: effect),
            ],
          ],
        ),
      ),
    );
  }
}

/// Explains the tab in plain words, so a new user knows what "Match" checks.
class _IntroCard extends StatelessWidget {
  const _IntroCard();

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(
            backgroundColor: scheme.surface,
            foregroundColor: scheme.primary,
            child: const Icon(Icons.chair),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.compIntroTitle,
                  style: theme.textTheme.titleMedium?.copyWith(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(t.compIntroBody, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onPrimaryContainer)),
            ]),
          ),
        ]),
      ),
    );
  }
}
