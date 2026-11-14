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
      if (mounted) showSnack(context, e.message, error: true);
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
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(currentAnalysisProvider);
    if (current == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Compatibility Check')),
        body: MessageView(
          icon: Icons.compare_outlined,
          message: 'You need a room colour palette first. Analyse a room, or open one from History.',
          actionLabel: 'Analyse a room',
          onAction: () => context.go(Routes.analysis),
        ),
      );
    }
    final theme = Theme.of(context);
    final latest = current.checks.isEmpty ? null : current.checks.first;

    return Scaffold(
      appBar: AppBar(title: const Text('Compatibility Check'), actions: const [SaveAnalysisButton()]),
      body: BusyOverlay(
        busy: _busy,
        message: 'Checking colour compatibility...',
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Comparing against: ${current.analysis.title}', style: theme.textTheme.titleSmall),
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
                label: const Text('Calculate Compatibility'),
              ),
              TextButton(onPressed: () => setState(() => _product = null), child: const Text('Cancel')),
            ] else
              OutlinedButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Upload Product Image'),
              ),
            const SizedBox(height: 4),
            Text('Tip: crop the screenshot so the product fills most of the image.',
                style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
            if (latest != null) ...[
              const SizedBox(height: 24),
              CompatibilityReport(result: latest),
            ],
            if (current.checks.length > 1) ...[
              const SizedBox(height: 24),
              Text('Earlier checks for this room', style: theme.textTheme.titleSmall),
              for (final c in current.checks.skip(1))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: ColourChip(hex: c.productColour.hexCode, size: 36),
                  title: Text('${c.compatibilityScorePct.round()}% compatible'),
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
              const WarningBanner(
                danger: true,
                title: 'Colour Clash Detected',
                message: 'This product undertone conflicts with dominant room colours.',
              ),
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
            Text('Colour compatibility', style: theme.textTheme.titleSmall),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                Column(children: [
                  const Text('Product'),
                  const SizedBox(height: 4),
                  ColourChip(hex: result.productColour.hexCode),
                ]),
                const Icon(Icons.compare_arrows),
                Column(children: [
                  const Text('Closest room colour'),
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
