import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/routes.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/utils/colour_utils.dart';
import '../../core/utils/image_pick.dart';
import '../../data/furniture_types.dart';
import '../../data/models/room_analysis.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/colour_palette.dart';
import '../../shared/widgets/detection_overlay.dart';
import '../../shared/widgets/feedback.dart';
import '../../shared/widgets/photo_viewer.dart';
import '../../shared/widgets/save_analysis_button.dart';
import '../report/report_button.dart';
import 'current_analysis_controller.dart';
import 'detection_editor_screen.dart';
import 'unsure_check.dart';
import 'room_type_selector.dart';

/// Room Analysis Module (RSW3 UD1): capture/upload -> analyse -> palette + boxes.
class RoomAnalysisScreen extends ConsumerStatefulWidget {
  const RoomAnalysisScreen({super.key});

  @override
  ConsumerState<RoomAnalysisScreen> createState() => _RoomAnalysisScreenState();
}

class _RoomAnalysisScreenState extends ConsumerState<RoomAnalysisScreen> {
  PickedImage? _picked;
  bool _emptyRoom = false;
  bool _busy = false;

  Future<void> _pick(ImageSource source) async {
    try {
      final img = await ImagePick.pick(source);
      if (img != null) setState(() => _picked = img);
    } on ImagePickFailure catch (e) {
      if (mounted) showSnack(context, e.text(context.l10n), error: true);
    }
  }

  Future<void> _analyse() async {
    final img = _picked;
    if (img == null) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(furniSmartRepositoryProvider)
          .analyseRoom(img.bytes, filename: img.filename, emptyRoom: _emptyRoom);
      ref.read(currentAnalysisProvider.notifier).setAnalysis(result);
      if (mounted) {
        setState(() {
          _picked = null;
          _emptyRoom = false;
        });
      }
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
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(t.analysisTitle),
        actions: [if (_picked == null) ...const [ReportButton(), SaveAnalysisButton()]],
      ),
      body: BusyOverlay(
        busy: _busy,
        message: t.analysisBusy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_picked != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(_picked!.bytes, fit: BoxFit.contain),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _emptyRoom,
                onChanged: (v) => setState(() => _emptyRoom = v),
                title: Text(t.analysisEmptySwitch),
                subtitle: Text(t.analysisEmptySwitchHint),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(onPressed: _analyse, icon: const Icon(Icons.auto_awesome), label: Text(t.analysisAnalyze)),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => setState(() {
                  _picked = null;
                  _emptyRoom = false;
                }),
                child: Text(t.actionCancel),
              ),
            ] else if (current != null) ...[
              TapToZoom(
                onOpen: () => showPhotoViewer(
                  context,
                  title: current.analysis.title,
                  hasBoxes: true,
                  builder: (_, show) =>
                      DetectionOverlay(analysis: current.analysis, showBoxes: show, rounded: false),
                ),
                child: DetectionOverlay(analysis: current.analysis),
              ),
              const SizedBox(height: 12),
              if (current.analysis.isEmptyRoom)
                WarningBanner(title: t.analysisEmptyTitle, message: t.analysisEmptyMessage)
              else ...[
                Text(
                  t.analysisDetected(current.analysis.detectedFurniture.where((d) => !openingTypes.contains(d.className)).length),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final entry in _countByClass(current.analysis.detectedFurniture.map((d) => d.className)))
                      Chip(label: Text('${t.furniture(entry.key)} ×${entry.value}')),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              const UnsureCheckCard(),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const DetectionEditorScreen()),
                ),
                icon: const Icon(Icons.edit_note),
                label: Text(t.analysisFixDetections),
              ),
              const SizedBox(height: 4),
              Text(t.analysisBuiltInHint, style: theme.textTheme.bodySmall),
              const SizedBox(height: 16),
              const RoomTypeSelector(),
              const SizedBox(height: 24),
              Text(t.analysisDominantColours, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              ColourPalette(colours: current.analysis.dominantColours),
              if (current.analysis.wallColour != null || current.analysis.floorColour != null) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    if (current.analysis.wallColour != null)
                      Expanded(child: _SurfaceTile(label: t.analysisWall, colour: current.analysis.wallColour!)),
                    if (current.analysis.wallColour != null && current.analysis.floorColour != null)
                      const SizedBox(width: 12),
                    if (current.analysis.floorColour != null)
                      Expanded(child: _SurfaceTile(label: t.analysisFloor, colour: current.analysis.floorColour!)),
                  ],
                ),
              ],
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () => context.go(Routes.recommendations),
                icon: const Icon(Icons.lightbulb_outline),
                label: Text(t.analysisGetRecommendations),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => context.go(Routes.compatibility),
                icon: const Icon(Icons.compare_outlined),
                label: Text(t.analysisCheckProduct),
              ),
              const SizedBox(height: 32),
              Text(t.analysisAnother, style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              _PickButtons(onPick: _pick),
            ] else ...[
              const SizedBox(height: 24),
              Icon(Icons.photo_camera_back_outlined, size: 72, color: theme.colorScheme.primary),
              const SizedBox(height: 16),
              Text(t.analysisIntro, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
              const SizedBox(height: 8),
              Text(t.analysisTip, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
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

class _SurfaceTile extends StatelessWidget {
  const _SurfaceTile({required this.label, required this.colour});
  final String label;
  final DominantColour colour;

  @override
  Widget build(BuildContext context) {
    final c = colorFromHex(colour.hexCode);
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: onColour(c), fontWeight: FontWeight.w600))),
          Text(colour.hexCode, style: TextStyle(color: onColour(c))),
        ],
      ),
    );
  }
}

class _PickButtons extends StatelessWidget {
  const _PickButtons({required this.onPick});
  final void Function(ImageSource) onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.tonalIcon(
          onPressed: () => onPick(ImageSource.camera),
          icon: const Icon(Icons.photo_camera_outlined),
          label: Text(t.analysisCamera),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => onPick(ImageSource.gallery),
          icon: const Icon(Icons.photo_library_outlined),
          label: Text(t.analysisGallery),
        ),
      ],
    );
  }
}
