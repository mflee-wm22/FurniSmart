import 'package:flutter/material.dart';

import '../../data/models/room_analysis.dart';
import '../../l10n/l10n.dart';

/// Room photo with YOLOv8 bounding boxes drawn on top (RSW3 UD1 step 7).
/// Boxes are in original-image pixels, so they are scaled to the shown size.
class DetectionOverlay extends StatelessWidget {
  const DetectionOverlay({super.key, required this.analysis});

  final RoomAnalysis analysis;

  static const _palette = [
    Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFF43A047),
    Color(0xFFFB8C00), Color(0xFF8E24AA), Color(0xFF00ACC1),
  ];

  @override
  Widget build(BuildContext context) {
    final aspect = analysis.imageWidth / analysis.imageHeight;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: AspectRatio(
        aspectRatio: aspect,
        child: LayoutBuilder(builder: (context, constraints) {
          final scale = constraints.maxWidth / analysis.imageWidth;
          final classes = analysis.detectedFurniture.map((d) => d.className).toSet().toList();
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
              for (final d in analysis.detectedFurniture)
                Positioned(
                  left: d.bboxX * scale,
                  top: d.bboxY * scale,
                  width: d.bboxWidth * scale,
                  height: d.bboxHeight * scale,
                  child: _Box(
                    label: '${context.l10n.furniture(d.className)} ${(d.confidenceScore * 100).round()}%',
                    colour: _palette[classes.indexOf(d.className) % _palette.length],
                  ),
                ),
            ],
          );
        }),
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.label, required this.colour});
  final String label;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(border: Border.all(color: colour, width: 2)),
      child: Align(
        alignment: Alignment.topLeft,
        child: Container(
          color: colour,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 11)),
        ),
      ),
    );
  }
}
