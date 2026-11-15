import 'package:flutter/material.dart';

import '../../data/models/room_analysis.dart';
import '../../l10n/l10n.dart';

/// Room photo with the detected furniture boxes drawn on top (RSW3 UD1 step 7).
/// Boxes are in original-image pixels, so they are scaled to the size shown.
///
/// Reused by the zoom viewer (boxes can be hidden) and the detection editor
/// (boxes are tappable, and [layer] adds a drawing surface on top).
class DetectionOverlay extends StatelessWidget {
  const DetectionOverlay({
    super.key,
    required this.analysis,
    this.showBoxes = true,
    this.selectedId,
    this.onTapItem,
    this.layer,
    this.rounded = true,
  });

  final RoomAnalysis analysis;
  final bool showBoxes;

  /// The box drawn thicker (editor).
  final String? selectedId;

  /// Makes boxes tappable.
  final ValueChanged<DetectedFurniture>? onTapItem;

  /// Extra widget stacked above the boxes. Gets the pixels-per-image-pixel scale.
  final Widget Function(BuildContext context, double scale)? layer;

  final bool rounded;

  static const _palette = [
    Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFF43A047),
    Color(0xFFFB8C00), Color(0xFF8E24AA), Color(0xFF00ACC1),
  ];

  @override
  Widget build(BuildContext context) {
    final aspect = analysis.imageWidth / analysis.imageHeight;
    final classes = analysis.detectedFurniture.map((d) => d.className).toSet().toList();
    // Big boxes first, so a small item inside a big one is still tappable.
    final boxes = [...analysis.detectedFurniture]
      ..sort((a, b) => (b.bboxWidth * b.bboxHeight).compareTo(a.bboxWidth * a.bboxHeight));

    final content = AspectRatio(
      aspectRatio: aspect,
      child: LayoutBuilder(builder: (context, constraints) {
        final scale = constraints.maxWidth / analysis.imageWidth;
        return Stack(
          fit: StackFit.expand,
          children: [
            Image.network(
              analysis.imageUrl,
              fit: BoxFit.fill,
              loadingBuilder: (_, child, progress) =>
                  progress == null ? child : const Center(child: CircularProgressIndicator()),
              errorBuilder: (_, _, _) => const ColoredBox(
                color: Colors.black12,
                child: Center(child: Icon(Icons.broken_image_outlined, size: 48)),
              ),
            ),
            if (showBoxes)
              for (final d in boxes)
                Positioned(
                  left: d.bboxX * scale,
                  top: d.bboxY * scale,
                  width: d.bboxWidth * scale,
                  height: d.bboxHeight * scale,
                  child: _Box(
                    label: '${context.l10n.furniture(d.className)}${d.userAdded ? ' ✎' : ' ${(d.confidenceScore * 100).round()}%'}',
                    colour: _palette[classes.indexOf(d.className) % _palette.length],
                    selected: d.id == selectedId,
                    onTap: onTapItem == null ? null : () => onTapItem!(d),
                  ),
                ),
            if (layer != null) layer!(context, scale),
          ],
        );
      }),
    );
    return rounded ? ClipRRect(borderRadius: BorderRadius.circular(12), child: content) : content;
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.label, required this.colour, required this.selected, this.onTap});

  final String label;
  final Color colour;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final box = DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: colour, width: selected ? 4 : 2),
        color: selected ? colour.withValues(alpha: 0.18) : null,
      ),
      child: Align(
        alignment: Alignment.topLeft,
        child: Container(
          color: colour,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 11)),
        ),
      ),
    );
    return onTap == null ? box : GestureDetector(behavior: HitTestBehavior.translucent, onTap: onTap, child: box);
  }
}
