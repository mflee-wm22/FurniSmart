import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/validators.dart';
import '../../data/models/recommendations.dart';
import '../../shared/widgets/colour_palette.dart';
import '../../shared/widgets/feedback.dart';
import '../../shared/widgets/save_analysis_button.dart';
import '../analysis/current_analysis_controller.dart';

/// Recommendations Module (RSW3 UD2): dimensions -> size, colour, arrangement.
class RecommendationsScreen extends ConsumerStatefulWidget {
  const RecommendationsScreen({super.key});

  @override
  ConsumerState<RecommendationsScreen> createState() => _RecommendationsScreenState();
}

class _RecommendationsScreenState extends ConsumerState<RecommendationsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _length = TextEditingController();
  final _width = TextEditingController();
  String? _prefilledFor;
  bool _busy = false;

  @override
  void dispose() {
    _length.dispose();
    _width.dispose();
    super.dispose();
  }

  void _prefill(CurrentAnalysis current) {
    // When a saved analysis with dimensions is opened, show the old values.
    if (_prefilledFor == current.analysis.id) return;
    _prefilledFor = current.analysis.id;
    final recs = current.recommendations;
    // Changing a controller notifies its TextField, so do it after this build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _length.text = recs == null ? '' : _fmt(recs.roomLengthM);
      _width.text = recs == null ? '' : _fmt(recs.roomWidthM);
    });
  }

  static String _fmt(double v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  Future<void> _generate(String analysisId) async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final recs = await ref.read(furniSmartRepositoryProvider).generateRecommendations(
            analysisId,
            Validators.parseDimension(_length.text),
            Validators.parseDimension(_width.text),
          );
      ref.read(currentAnalysisProvider.notifier).setRecommendations(recs);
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
        appBar: AppBar(title: const Text('Recommendations')),
        body: MessageView(
          icon: Icons.lightbulb_outline,
          message: 'Analyse a room first, or open one from History.',
          actionLabel: 'Analyse a room',
          onAction: () => context.go(Routes.analysis),
        ),
      );
    }
    _prefill(current);
    final recs = current.recommendations;

    return Scaffold(
      appBar: AppBar(title: Text(current.analysis.title), actions: const [SaveAnalysisButton()]),
      body: BusyOverlay(
        busy: _busy,
        message: 'Generating recommendations...',
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Form(
              key: _formKey,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _DimensionField(controller: _length, label: 'Length (m)')),
                  const SizedBox(width: 12),
                  Expanded(child: _DimensionField(controller: _width, label: 'Width (m)')),
                ],
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => _generate(current.analysis.id),
              icon: const Icon(Icons.auto_awesome),
              label: Text(recs == null ? 'Generate Recommendations' : 'Regenerate'),
            ),
            if (recs != null) ...[
              const SizedBox(height: 24),
              _SpaceSection(recs: recs),
              const SizedBox(height: 24),
              _ColourSection(recs: recs),
              const SizedBox(height: 24),
              _ArrangementSection(recs: recs),
            ],
          ],
        ),
      ),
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
        validator: Validators.roomDimension,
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
              Text(title, style: Theme.of(context).textTheme.titleMedium),
            ]),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _SpaceSection extends StatelessWidget {
  const _SpaceSection({required this.recs});
  final Recommendations recs;

  @override
  Widget build(BuildContext context) {
    final s = recs.spaceSummary;
    final ratio = (s.occupancyPct / 100).clamp(0.0, 1.0);
    return _Section(
      title: 'Space-aware size suggestion',
      icon: Icons.straighten,
      children: [
        if (s.highOccupancy) ...[
          const WarningBanner(
            title: 'High space occupancy detected',
            message: 'Compact or multifunctional furniture recommended.',
          ),
          const SizedBox(height: 12),
        ],
        Text('Room ${s.roomAreaM2.toStringAsFixed(1)} m²  •  '
            'Furniture ~${s.occupiedAreaM2.toStringAsFixed(1)} m²  •  '
            'Free ~${s.remainingAreaM2.toStringAsFixed(1)} m²'),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: ratio,
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
          color: s.highOccupancy ? StatusColours.warning : StatusColours.good,
        ),
        const SizedBox(height: 4),
        Text('${s.occupancyPct.toStringAsFixed(0)}% occupied (estimated from standard furniture sizes)',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        for (final size in recs.sizeSuggestions)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(size.fits ? Icons.check_circle_outline : Icons.block,
                color: size.fits ? StatusColours.good : StatusColours.danger),
            title: Text(size.sizeLabel ?? size.furnitureType),
            subtitle: Text(size.message),
          ),
      ],
    );
  }
}

class _ColourSection extends StatelessWidget {
  const _ColourSection({required this.recs});
  final Recommendations recs;

  static const _labels = {
    HarmonyRule.complementary: ('Complementary', 'Opposite on the colour wheel: a bold accent.'),
    HarmonyRule.analogous: ('Analogous', 'Next to your room colours: calm and cohesive.'),
    HarmonyRule.neutral: ('Neutral', 'Whites, greys and beiges: safe with any palette.'),
  };

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: 'Colour-based furniture recommendation',
      icon: Icons.palette_outlined,
      children: [
        for (final rule in HarmonyRule.values)
          if (recs.colourRecommendations.any((r) => r.ruleType == rule)) ...[
            Text(_labels[rule]!.$1, style: Theme.of(context).textTheme.titleSmall),
            Text(_labels[rule]!.$2, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                for (final r in recs.colourRecommendations.where((r) => r.ruleType == rule))
                  ColourChip(hex: r.recommendedHex, caption: '${r.harmonyScore.round()}'),
              ],
            ),
            const SizedBox(height: 16),
          ],
        Text('Number on each colour = harmony score (0-100).', style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _ArrangementSection extends StatelessWidget {
  const _ArrangementSection({required this.recs});
  final Recommendations recs;

  @override
  Widget build(BuildContext context) {
    final empty = recs.arrangementSuggestions.isNotEmpty && recs.arrangementSuggestions.first.scenario == 'empty';
    return _Section(
      title: empty ? 'Starter layout for an empty room' : 'Furniture arrangement suggestion',
      icon: Icons.weekend_outlined,
      children: [
        for (final a in recs.arrangementSuggestions)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.arrow_right, size: 20)),
                const SizedBox(width: 4),
                Expanded(child: Text(a.message)),
              ],
            ),
          ),
      ],
    );
  }
}
