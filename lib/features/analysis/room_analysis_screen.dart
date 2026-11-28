import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../app/routes.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/settings/app_settings.dart';
import '../../core/utils/colour_utils.dart';
import '../../core/utils/image_pick.dart';
import '../../data/furniture_types.dart';
import '../../data/models/room_analysis.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/colour_palette.dart';
import '../../shared/widgets/detection_overlay.dart';
import '../../shared/widgets/feedback.dart';
import '../../shared/widgets/first_tip.dart';
import '../../shared/widgets/photo_viewer.dart';
import '../../shared/widgets/save_analysis_button.dart';
import '../report/report_button.dart';
import '../history/history_controller.dart';
import 'current_analysis_controller.dart';
import 'detection_editor_screen.dart';
import 'other_walls_card.dart';
import 'photo_check.dart';
import 'photo_guide.dart';
import 'lighting_help.dart';
import 'unsure_check.dart';
import 'room_type_selector.dart';

/// Room Analysis Module (RSW3 UD1): capture/upload -> analyse -> palette + boxes.
class RoomAnalysisScreen extends ConsumerStatefulWidget {
  const RoomAnalysisScreen({super.key});

  @override
  ConsumerState<RoomAnalysisScreen> createState() => _RoomAnalysisScreenState();
}

enum _Lighting { auto, tap, off }

class _RoomAnalysisScreenState extends ConsumerState<RoomAnalysisScreen> {
  PickedImage? _picked;
  ImageSource _source = ImageSource.camera;
  PhotoCheck? _check;
  bool _emptyRoom = false;
  bool _busy = false;
  _Lighting _lighting = _Lighting.auto;
  ({double x, double y})? _white;
  // The correction the backend made for the analysis with this id (not stored with the room).
  LightingFix? _fix;
  String? _fixFor;

  static const _guideHiddenKey = 'photo.guide.hidden';

  Future<void> _pick(ImageSource source) async {
    if (source == ImageSource.camera && !(ref.read(sharedPreferencesProvider).getBool(_guideHiddenKey) ?? false)) {
      final open = await showPhotoGuide(context, ref, hideKey: _guideHiddenKey);
      if (!open || !mounted) return;
    }
    try {
      final img = await ImagePick.pick(source);
      if (img == null) return;
      setState(() {
        _picked = img;
        _source = source;
        _check = null;
        _white = null;
        if (_lighting == _Lighting.tap) _lighting = _Lighting.auto;
      });
      final check = await PhotoCheck.run(img.bytes);
      if (mounted && identical(_picked, img)) setState(() => _check = check);
    } on ImagePickFailure catch (e) {
      if (mounted) showSnack(context, e.text(context.l10n), error: true);
    }
  }

  void _reset() => setState(() {
        _picked = null;
        _check = null;
        _emptyRoom = false;
        _white = null;
        _lighting = _Lighting.auto;
      });

  Future<void> _analyse() async {
    final img = _picked;
    if (img == null) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(furniSmartRepositoryProvider)
          .analyseRoom(img.bytes,
              filename: img.filename,
              emptyRoom: _emptyRoom,
              correctLighting: _lighting != _Lighting.off,
              whitePoint: _lighting == _Lighting.tap ? _white : null);
      ref.read(currentAnalysisProvider.notifier).setAnalysis(result);
      _fix = result.lightingFix;
      _fixFor = result.id;
      if (mounted) _reset();
      await _autoSave(result);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Every analysed room goes to History straight away, named after its type and the date
  /// ("Living room · 19 Nov"), so nothing is lost if the app is closed. Unsaved drafts used to be
  /// deleted after 24 hours. The bookmark button renames it; History can delete it.
  Future<void> _autoSave(RoomAnalysis result) async {
    if (!mounted) return;
    final t = context.l10n;
    final type = result.roomType == 'other' ? t.autoRoom : t.roomTypeName(result.roomType);
    final name = '$type · ${DateFormat.MMMd(Localizations.localeOf(context).toLanguageTag()).format(result.createdAt)}';
    try {
      await ref.read(currentAnalysisProvider.notifier).save(title: name);
      ref.invalidate(historyProvider);
      if (mounted) showSnack(context, t.autoSaved(name));
    } on ApiException {
      // Still a draft: the bookmark button offers to save it.
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final current = ref.watch(currentAnalysisProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        // A room is open: its name (tap to rename). Otherwise the screen's name.
        title: current != null && _picked == null ? const RoomTitle() : Text(t.analysisTitle),
        actions: [
          if (_picked == null) const ReportButton(),
          if (_picked == null && current != null && !current.analysis.isSaved) const SaveAnalysisButton(),
        ],
      ),
      body: BusyOverlay(
        busy: _busy,
        message: t.analysisBusy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_picked != null) ...[
              if (_check != null && _check!.issues.isNotEmpty) ...[
                _PhotoIssues(issues: _check!.issues, onRetake: () => _pick(_source)),
                const SizedBox(height: 12),
              ],
              _WhitePointPhoto(
                bytes: _picked!.bytes,
                aspect: _check == null ? null : _check!.width / _check!.height,
                tapping: _lighting == _Lighting.tap,
                point: _white,
                onTap: (p) => setState(() => _white = p),
              ),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(child: Text(t.lightingTitle, style: theme.textTheme.titleSmall)),
                IconButton(
                  tooltip: t.lightingWhy,
                  icon: const Icon(Icons.help_outline),
                  onPressed: () => showLightingHelp(context),
                ),
              ]),
              SegmentedButton<_Lighting>(
                segments: [
                  ButtonSegment(value: _Lighting.auto, label: Text(t.lightingAuto), icon: const Icon(Icons.auto_fix_high)),
                  ButtonSegment(value: _Lighting.tap, label: Text(t.lightingTap), icon: const Icon(Icons.touch_app_outlined)),
                  ButtonSegment(value: _Lighting.off, label: Text(t.lightingOff), icon: const Icon(Icons.block)),
                ],
                selected: {_lighting},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => _lighting = v.first),
              ),
              const SizedBox(height: 6),
              Text(
                switch (_lighting) {
                  _Lighting.auto => t.lightingAutoHint,
                  _Lighting.tap => _white == null ? t.lightingTapHint : t.lightingTapDone,
                  _Lighting.off => t.lightingOffHint,
                },
                style: theme.textTheme.bodySmall?.copyWith(
                    color: _lighting == _Lighting.tap && _white == null ? theme.colorScheme.primary : null),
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
              FilledButton.icon(
                // "Tap white" needs a spot first.
                onPressed: _lighting == _Lighting.tap && _white == null ? null : _analyse,
                icon: const Icon(Icons.auto_awesome),
                label: Text(t.analysisAnalyze),
              ),
              const SizedBox(height: 8),
              TextButton(onPressed: _reset, child: Text(t.actionCancel)),
            ] else if (current != null) ...[
              FirstTip(
                id: 'analysis',
                icon: Icons.check_circle_outline,
                title: t.tipAnalysisTitle,
                lines: [t.tipAnalysis1(t.analysisFixDetections), t.tipAnalysis2(t.analysisGetRecommendations)],
                actionLabel: t.analysisGetRecommendations,
                onAction: () => context.go(Routes.recommendationsLayout()),
              ),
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
              const SizedBox(height: 16),
              const OtherWallsCard(),
              const SizedBox(height: 24),
              Text(t.analysisDominantColours, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              ColourPalette(colours: current.analysis.dominantColours),
              if (_fix != null && _fixFor == current.analysis.id) ...[
                const SizedBox(height: 8),
                Row(children: [
                  Icon(_fix!.warm ? Icons.wb_incandescent_outlined : Icons.auto_fix_high,
                      size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _fix!.manual ? t.lightingFixedManual : (_fix!.warm ? t.lightingFixedWarm : t.lightingFixed),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ]),
              ],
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
                onPressed: () => context.go(Routes.recommendationsLayout()),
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
              const SizedBox(height: 24),
              _PickButtons(onPick: _pick),
              const SizedBox(height: 24),
              const _HowItWorks(),
              const SizedBox(height: 24),
              const PhotoTipsCard(),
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

/// For someone new: the three steps from a photo to a shared report (v1.28).
class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final steps = [
      (Icons.photo_camera_outlined, t.homeStep1),
      (Icons.view_in_ar, t.homeStep2),
      (Icons.palette_outlined, t.homeStep3),
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(t.homeStepsTitle, style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: EdgeInsets.only(bottom: i == steps.length - 1 ? 0 : 12),
              child: Row(children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: scheme.primaryContainer,
                  child: Text('${i + 1}',
                      style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 12),
                Icon(steps[i].$1, size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(child: Text(steps[i].$2)),
              ]),
            ),
        ]),
      ),
    );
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

/// Warnings from [PhotoCheck] with a Retake button.
class _PhotoIssues extends StatelessWidget {
  const _PhotoIssues({required this.issues, required this.onRetake});
  final List<PhotoIssue> issues;
  final VoidCallback onRetake;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final serious = issues.any((i) => i != PhotoIssue.portrait);
    return Card(
      color: serious ? scheme.errorContainer : scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 4, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final issue in issues)
            Padding(
              padding: const EdgeInsets.only(bottom: 6, right: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(
                  switch (issue) {
                    PhotoIssue.dark => Icons.brightness_low,
                    PhotoIssue.bright => Icons.brightness_high,
                    PhotoIssue.blurry => Icons.blur_on,
                    PhotoIssue.portrait => Icons.screen_rotation,
                  },
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(switch (issue) {
                    PhotoIssue.dark => t.checkDark,
                    PhotoIssue.bright => t.checkBright,
                    PhotoIssue.blurry => t.checkBlurry,
                    PhotoIssue.portrait => t.checkPortrait,
                  }),
                ),
              ]),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(onPressed: onRetake, icon: const Icon(Icons.replay), label: Text(t.checkRetake)),
          ),
        ]),
      ),
    );
  }
}

/// The picked photo. In "Tap white" mode a tap marks the white reference spot.
class _WhitePointPhoto extends StatelessWidget {
  const _WhitePointPhoto({
    required this.bytes,
    required this.aspect,
    required this.tapping,
    required this.point,
    required this.onTap,
  });

  final Uint8List bytes;
  final double? aspect;
  final bool tapping;
  final ({double x, double y})? point;
  final ValueChanged<({double x, double y})> onTap;

  @override
  Widget build(BuildContext context) {
    final photo = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.memory(bytes, fit: aspect == null ? BoxFit.contain : BoxFit.fill, gaplessPlayback: true),
    );
    if (aspect == null) return photo;
    final scheme = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: aspect!,
      child: LayoutBuilder(builder: (context, box) {
        final p = point;
        return GestureDetector(
          onTapDown: tapping
              ? (d) => onTap((
                    x: (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
                    y: (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
                  ))
              : null,
          child: Stack(fit: StackFit.expand, children: [
            photo,
            if (tapping)
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.primary, width: 3),
                ),
              ),
            if (tapping && p != null)
              Positioned(
                left: p.x * box.maxWidth - 16,
                top: p.y * box.maxHeight - 16,
                child: IgnorePointer(
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 3),
                      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 4)],
                    ),
                    child: Center(
                      child: Container(
                          width: 6, height: 6, decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle)),
                    ),
                  ),
                ),
              ),
          ]),
        );
      }),
    );
  }
}
