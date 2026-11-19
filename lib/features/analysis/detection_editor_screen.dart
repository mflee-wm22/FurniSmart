import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../core/theme/app_theme.dart';
import '../../data/furniture_types.dart';
import '../../data/models/room_analysis.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/detection_overlay.dart';
import '../../shared/widgets/feedback.dart';
import '../../shared/widgets/photo_viewer.dart';
import '../recommendations/layout/piece_gesture.dart';
import 'current_analysis_controller.dart';

/// Lets the user correct what the detector found: change a wrong type, remove a
/// wrong box, or draw a box around something it missed. The detector is never
/// perfect (RSW3 NFR4), and every recommendation is built on this list.
class DetectionEditorScreen extends ConsumerStatefulWidget {
  const DetectionEditorScreen({super.key});

  @override
  ConsumerState<DetectionEditorScreen> createState() => _DetectionEditorScreenState();
}

class _DetectionEditorScreenState extends ConsumerState<DetectionEditorScreen> {
  static const _minBoxPx = 24.0; // on screen, so a stray tap does not add an item

  String? _selectedId;
  bool _addMode = false;
  bool _busy = false;

  // The box being drawn, in image pixels.
  Offset? _from;
  Offset? _to;
  Offset _drawTravel = Offset.zero;

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    final t = context.l10n;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted && done != null) showSnack(context, done);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _pickType({String? current}) {
    final t = context.l10n;
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(t.detChooseType, style: Theme.of(ctx).textTheme.titleMedium),
            ),
            for (final type in detectableFurniture)
              ListTile(
                title: Text(t.furniture(type)),
                trailing: type == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, type),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _change(DetectedFurniture item) async {
    final type = await _pickType(current: item.className);
    if (type == null || type == item.className || !mounted) return;
    final t = context.l10n;
    await _run(() => ref.read(currentAnalysisProvider.notifier).relabelFurniture(item.id, type), done: t.detUpdated);
  }

  /// "This room is empty": the detector hallucinated furniture, remove all of it at once.
  Future<void> _removeAll() async {
    final t = context.l10n;
    final ok = await confirmDialog(context,
        title: t.detRemoveAllTitle, message: t.detRemoveAllMessage, confirmLabel: t.detDelete);
    if (!ok || !mounted) return;
    setState(() => _selectedId = null);
    await _run(ref.read(currentAnalysisProvider.notifier).deleteAllFurniture, done: t.detRemoved);
  }

  Future<void> _delete(DetectedFurniture item) async {
    final t = context.l10n;
    if (_selectedId == item.id) setState(() => _selectedId = null);
    await _run(() => ref.read(currentAnalysisProvider.notifier).deleteFurniture(item.id), done: t.detRemoved);
  }

  // --- drawing a box for a missed item ----------------------------------------

  void _drawStart(Offset local, double scale, RoomAnalysis a) {
    _drawTravel = Offset.zero;
    final p = Offset(local.dx / scale, local.dy / scale);
    setState(() {
      _from = _clamp(p, a);
      _to = _from;
    });
  }

  void _drawMove(Offset delta, double scale, RoomAnalysis a) {
    final from = _from;
    if (from == null) return;
    _drawTravel += delta / scale;
    setState(() => _to = _clamp(from + _drawTravel, a));
  }

  Future<void> _drawEnd(double scale, RoomAnalysis a) async {
    final from = _from, to = _to;
    setState(() {
      _from = null;
      _to = null;
    });
    if (from == null || to == null) return;
    final rect = Rect.fromPoints(from, to);
    if (rect.width * scale < _minBoxPx || rect.height * scale < _minBoxPx) {
      if (mounted) showSnack(context, context.l10n.detTooSmall, info: true);
      return;
    }
    final type = await _pickType();
    if (type == null || !mounted) return;
    final t = context.l10n;
    await _run(
      () => ref.read(currentAnalysisProvider.notifier).addFurniture(
            className: type,
            x: rect.left,
            y: rect.top,
            width: rect.width,
            height: rect.height,
          ),
      done: t.detAdded,
    );
    if (mounted) setState(() => _addMode = false);
  }

  Offset _clamp(Offset p, RoomAnalysis a) =>
      Offset(p.dx.clamp(0, a.imageWidth.toDouble()), p.dy.clamp(0, a.imageHeight.toDouble()));

  // --- build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final current = ref.watch(currentAnalysisProvider);
    if (current == null) return Scaffold(appBar: AppBar(title: Text(t.detTitle)));
    final analysis = current.analysis;
    final stale = analysis.recommendationsStale && current.recommendations != null;

    return Scaffold(
      appBar: AppBar(title: Text(t.detTitle)),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(t.detIntro, style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilterChip(
                      avatar: const Icon(Icons.add_box_outlined, size: 18),
                      label: Text(t.detAdd),
                      selected: _addMode,
                      onSelected: (v) => setState(() {
                        _addMode = v;
                        _selectedId = null;
                      }),
                    ),
                    const SizedBox(width: 8),
                    if (analysis.detectedFurniture.any((d) => !openingTypes.contains(d.className)))
                      ActionChip(
                        avatar: const Icon(Icons.layers_clear_outlined, size: 18),
                        label: Text(t.detRemoveAll),
                        onPressed: _busy ? null : _removeAll,
                      ),
                  ],
                ),
                if (_addMode)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 4),
                    child: Text(t.detDrawHint,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Theme.of(context).colorScheme.primary)),
                  ),
                const SizedBox(height: 8),
                // The zoom button sits on the photo's corner, like on the other screens.
                Stack(children: [
                  DetectionOverlay(
                    analysis: analysis,
                    selectedId: _selectedId,
                    onTapItem: _addMode ? null : (d) => setState(() => _selectedId = d.id),
                    layer: _addMode ? (context, scale) => _drawLayer(scale, analysis) : null,
                  ),
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Material(
                      color: Colors.black54,
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: IconButton(
                        tooltip: t.zoomTooltip,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.zoom_out_map, size: 20, color: Colors.white),
                        onPressed: () => showPhotoViewer(context,
                            title: analysis.title,
                            hasBoxes: true,
                            builder: (_, show) => DetectionOverlay(analysis: analysis, showBoxes: show, rounded: false)),
                      ),
                    ),
                  ),
                ]),
                if (stale) ...[
                  const SizedBox(height: 16),
                  WarningBanner(title: t.detStaleTitle, message: t.detStaleMessage),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _run(() => ref.read(currentAnalysisProvider.notifier).refreshRecommendations(keepEdits: true)),
                    icon: const Icon(Icons.refresh),
                    label: Text(t.detUpdateRecs),
                  ),
                ],
                const SizedBox(height: 16),
                if (analysis.detectedFurniture.isEmpty)
                  Padding(padding: const EdgeInsets.all(16), child: Center(child: Text(t.analysisEmptyMessage)))
                else
                  for (final item in _sorted(analysis.detectedFurniture)) _tile(t, item),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<DetectedFurniture> _sorted(List<DetectedFurniture> all) =>
      [...all]..sort((a, b) => (b.bboxWidth * b.bboxHeight).compareTo(a.bboxWidth * a.bboxHeight));

  Widget _drawLayer(double scale, RoomAnalysis analysis) {
    final from = _from, to = _to;
    return PieceGesture(
      onTouch: (p) => _drawStart(p, scale, analysis),
      onMove: (d) => _drawMove(d, scale, analysis),
      onRelease: () => _drawEnd(scale, analysis),
      child: CustomPaint(
        painter: _RectPainter(from == null || to == null ? null : Rect.fromPoints(from, to) * scale,
            Theme.of(context).colorScheme.primary),
        child: const SizedBox.expand(),
      ),
    );
  }

  Widget _tile(AppLocalizations t, DetectedFurniture item) {
    final selected = item.id == _selectedId;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      selected: selected,
      selectedTileColor: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.4),
      title: Text(t.furniture(item.className)),
      subtitle: Text(item.userAdded ? t.detByYou : '${(item.confidenceScore * 100).round()}%'),
      onTap: () => setState(() => _selectedId = item.id),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(tooltip: t.detChange, icon: const Icon(Icons.edit_outlined), onPressed: _busy ? null : () => _change(item)),
          IconButton(
            tooltip: t.detDelete,
            icon: Icon(Icons.delete_outline, color: _busy ? null : StatusColours.danger),
            onPressed: _busy ? null : () => _delete(item),
          ),
        ],
      ),
    );
  }
}

class _RectPainter extends CustomPainter {
  _RectPainter(this.rect, this.colour);

  final Rect? rect;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final r = rect;
    if (r == null) return;
    canvas.drawRect(r, Paint()..color = colour.withValues(alpha: 0.2));
    canvas.drawRect(
      r,
      Paint()
        ..color = colour
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_RectPainter old) => old.rect != rect || old.colour != colour;
}

extension on Rect {
  Rect operator *(double f) => Rect.fromLTRB(left * f, top * f, right * f, bottom * f);
}
