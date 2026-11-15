import 'dart:math' as math;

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
    this.onlyId,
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

  /// Draw only this item's box (the "please check" questions).
  final String? onlyId;

  static const _palette = [
    Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFF43A047),
    Color(0xFFFB8C00), Color(0xFF8E24AA), Color(0xFF00ACC1),
  ];

  @override
  Widget build(BuildContext context) {
    final aspect = analysis.imageWidth / analysis.imageHeight;
    final classes = analysis.detectedFurniture.map((d) => d.className).toSet().toList();
    // Big boxes first, so a small item inside a big one is still tappable.
    final boxes = [...analysis.detectedFurniture.where((d) => onlyId == null || d.id == onlyId)]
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
            if (showBoxes) ...[
              for (final d in boxes)
                Positioned(
                  left: d.bboxX * scale,
                  top: d.bboxY * scale,
                  width: d.bboxWidth * scale,
                  height: d.bboxHeight * scale,
                  child: _Box(
                    colour: _palette[classes.indexOf(d.className) % _palette.length],
                    selected: d.id == selectedId,
                    onTap: onTapItem == null ? null : () => onTapItem!(d),
                  ),
                ),
              // Labels are placed on their own so they never sit on top of each other.
              ..._labels(context, boxes, classes, scale, constraints.maxWidth, constraints.maxHeight),
            ],
            if (layer != null) layer!(context, scale),
          ],
        );
      }),
    );
    return rounded ? ClipRRect(borderRadius: BorderRadius.circular(12), child: content) : content;
  }

  static const _labelHeight = 16.0;

  /// A small name tag for every box. It goes just above its box (so the item itself stays visible),
  /// inside the box when there is no room above, and is nudged down until it covers no other tag.
  List<Widget> _labels(BuildContext context, List<DetectedFurniture> boxes, List<String> classes, double scale,
      double maxWidth, double maxHeight) {
    final t = context.l10n;
    final taken = <Rect>[];
    final tags = <Widget>[];
    // Top to bottom, so a tag that has to move moves away from the ones already placed.
    final ordered = [...boxes]..sort((a, b) => a.bboxY.compareTo(b.bboxY));
    for (final d in ordered) {
      final unsure = d.needsCheck && !d.confirmed;
      final text = '${t.furniture(d.className)}${d.userAdded ? ' ✎' : ''}${unsure ? ' ?' : ''}';
      final width = (text.length * 6.4 + 10).clamp(24.0, maxWidth);
      final left = (d.bboxX * scale).clamp(0.0, math.max(0.0, maxWidth - width)).toDouble();
      var top = d.bboxY * scale - _labelHeight;
      if (top < 0) top = d.bboxY * scale; // no room above: inside the top edge
      var rect = Rect.fromLTWH(left, top, width, _labelHeight);
      for (var tries = 0; tries < 12 && taken.any((r) => r.overlaps(rect)); tries++) {
        rect = rect.shift(Offset(0, _labelHeight + 1));
      }
      if (rect.bottom > maxHeight) rect = rect.shift(Offset(0, maxHeight - rect.bottom));
      taken.add(rect);
      final colour = _palette[classes.indexOf(d.className) % _palette.length];
      tags.add(Positioned(
        left: rect.left,
        top: rect.top,
        width: rect.width,
        height: rect.height,
        child: _Tag(
          text: text,
          colour: colour,
          onTap: onTapItem == null ? null : () => onTapItem!(d),
        ),
      ));
    }
    return tags;
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.colour, this.onTap});
  final String text;
  final Color colour;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tag = DecoratedBox(
      decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(3)),
      child: Center(
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: const TextStyle(color: Colors.white, fontSize: 10.5, height: 1.1)),
      ),
    );
    return onTap == null ? IgnorePointer(child: tag) : GestureDetector(onTap: onTap, child: tag);
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.colour, required this.selected, this.onTap});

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
    );
    return onTap == null ? IgnorePointer(child: box) : GestureDetector(behavior: HitTestBehavior.translucent, onTap: onTap, child: box);
  }
}
