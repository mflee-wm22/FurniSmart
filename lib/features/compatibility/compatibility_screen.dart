import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/routes.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/image_pick.dart';
import '../../data/models/compatibility_result.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/colour_palette.dart';
import '../../shared/widgets/feedback.dart';
import '../../shared/widgets/save_analysis_button.dart';
import '../analysis/current_analysis_controller.dart';

/// Compatibility Check Module (RSW3 UD3). Compares a product photo or
/// screenshot (IKEA, Lazada, Shopee, ...) against the current room palette.
class CompatibilityScreen extends ConsumerStatefulWidget {
  const CompatibilityScreen({super.key});

  @override
  ConsumerState<CompatibilityScreen> createState() => _CompatibilityScreenState();
}

class _CompatibilityScreenState extends ConsumerState<CompatibilityScreen> {
  PickedImage? _product;
  bool _busy = false;

  Future<void> _pick() async {
    try {
      final img = await ImagePick.pick(ImageSource.gallery);
      if (img != null) setState(() => _product = img);
    } on ImagePickFailure catch (e) {
      if (mounted) showSnack(context, e.text(context.l10n), error: true);
    }
  }

  Future<void> _calculate(String analysisId) async {
    final img = _product;
    if (img == null) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(furniSmartRepositoryProvider)
          .checkCompatibility(analysisId, img.bytes, filename: img.filename);
      ref.read(currentAnalysisProvider.notifier).addCheck(result);
      if (mounted) setState(() => _product = null);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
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
        appBar: AppBar(title: Text(t.compTitle)),
        body: MessageView(
          icon: Icons.compare_outlined,
          message: t.compNeedPalette,
          actionLabel: t.recAnalyseRoom,
          onAction: () => context.go(Routes.analysis),
        ),
      );
    }
    final theme = Theme.of(context);
    final latest = current.checks.isEmpty ? null : current.checks.first;

    return Scaffold(
      appBar: AppBar(title: Text(t.compTitle), actions: const [SaveAnalysisButton()]),
      body: BusyOverlay(
        busy: _busy,
        message: t.compBusy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(t.compAgainst(current.analysis.title), style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            ColourPalette(colours: current.analysis.dominantColours),
            const SizedBox(height: 24),
            if (_product != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(_product!.bytes, height: 240, fit: BoxFit.contain),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _calculate(current.analysis.id),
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
            Text(t.compTip,
                style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
            if (latest != null) ...[
              const SizedBox(height: 24),
              CompatibilityReport(result: latest),
            ],
            if (current.checks.length > 1) ...[
              const SizedBox(height: 24),
              Text(t.compEarlier, style: theme.textTheme.titleSmall),
              for (final c in current.checks.skip(1))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: ColourChip(hex: c.productColour.hexCode, size: 36),
                  title: Text(t.compPercent(c.compatibilityScorePct.round().toString())),
                  trailing: c.hasColourClash ? const Icon(Icons.warning_amber, color: StatusColours.danger) : null,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "View Compatibility Score (Percentage)" with swatches and clash banner.
class CompatibilityReport extends StatelessWidget {
  const CompatibilityReport({super.key, required this.result});
  final CompatibilityResult result;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final score = result.compatibilityScorePct;
    final colour = result.hasColourClash
        ? StatusColours.danger
        : score >= 75
            ? StatusColours.good
            : StatusColours.warning;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            if (result.hasColourClash) ...[
              WarningBanner(danger: true, title: t.compClashTitle, message: t.compClashMessage),
              const SizedBox(height: 16),
            ],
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
                  Text(t.compClosest),
                  const SizedBox(height: 4),
                  ColourChip(hex: result.matchedRoomHex),
                ]),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
