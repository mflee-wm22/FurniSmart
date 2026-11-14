import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/routes.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/utils/image_pick.dart';
import '../../shared/widgets/colour_palette.dart';
import '../../shared/widgets/detection_overlay.dart';
import '../../shared/widgets/feedback.dart';
import '../../shared/widgets/save_analysis_button.dart';
import 'current_analysis_controller.dart';

/// Room Analysis Module (RSW3 UD1): capture/upload -> analyse -> palette + boxes.
class RoomAnalysisScreen extends ConsumerStatefulWidget {
  const RoomAnalysisScreen({super.key});

  @override
  ConsumerState<RoomAnalysisScreen> createState() => _RoomAnalysisScreenState();
}

class _RoomAnalysisScreenState extends ConsumerState<RoomAnalysisScreen> {
  PickedImage? _picked;
  bool _busy = false;

  Future<void> _pick(ImageSource source) async {
    try {
      final img = await ImagePick.pick(source);
      if (img != null) setState(() => _picked = img);
    } on ImagePickFailure catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _analyse() async {
    final img = _picked;
    if (img == null) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(furniSmartRepositoryProvider)
          .analyseRoom(img.bytes, filename: img.filename);
      ref.read(currentAnalysisProvider.notifier).setAnalysis(result);
      if (mounted) setState(() => _picked = null);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(currentAnalysisProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Room Analysis'),
        actions: [if (_picked == null) const SaveAnalysisButton()],
      ),
      body: BusyOverlay(
        busy: _busy,
        message: 'Analysing your room...\nThe first request can take up to a minute while the server wakes up.',
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_picked != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(_picked!.bytes, fit: BoxFit.contain),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _analyse,
                icon: const Icon(Icons.auto_awesome),
                label: const Text('Analyze Room'),
              ),
              const SizedBox(height: 8),
              TextButton(onPressed: () => setState(() => _picked = null), child: const Text('Cancel')),
            ] else if (current != null) ...[
              DetectionOverlay(analysis: current.analysis),
              const SizedBox(height: 12),
              if (current.analysis.isEmptyRoom)
                const WarningBanner(
                  title: 'Empty room',
                  message: 'No standard furniture items detected.',
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final entry in _countByClass(current.analysis.detectedFurniture.map((d) => d.className)))
                      Chip(label: Text('${entry.key} x${entry.value}')),
                  ],
                ),
              const SizedBox(height: 24),
              Text('Dominant colours', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              ColourPalette(colours: current.analysis.dominantColours),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () => context.go(Routes.recommendations),
                icon: const Icon(Icons.lightbulb_outline),
                label: const Text('Get Recommendations'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => context.go(Routes.compatibility),
                icon: const Icon(Icons.compare_outlined),
                label: const Text('Check a Product'),
              ),
              const SizedBox(height: 32),
              Text('Analyse another room', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              _PickButtons(onPick: _pick),
            ] else ...[
              const SizedBox(height: 24),
              Icon(Icons.photo_camera_back_outlined, size: 72, color: theme.colorScheme.primary),
              const SizedBox(height: 16),
              Text(
                'Take or upload a photo of your room. We will extract its main colours and detect the furniture already in it.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 8),
              Text(
                'Tip: stand in a corner, use daylight, and capture as much of the floor as possible.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 32),
              _PickButtons(onPick: _pick),
            ],
          ],
        ),
      ),
    );
  }

  static Iterable<MapEntry<String, int>> _countByClass(Iterable<String> names) {
    final counts = <String, int>{};
    for (final n in names) {
      counts[n] = (counts[n] ?? 0) + 1;
    }
    return counts.entries;
  }
}

class _PickButtons extends StatelessWidget {
  const _PickButtons({required this.onPick});
  final void Function(ImageSource) onPick;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.tonalIcon(
          onPressed: () => onPick(ImageSource.camera),
          icon: const Icon(Icons.photo_camera_outlined),
          label: const Text('Capture Room Photo via Camera'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => onPick(ImageSource.gallery),
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Upload Room Photo from Gallery'),
        ),
      ],
    );
  }
}
