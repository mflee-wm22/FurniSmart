import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../data/models/recommendations.dart';
import '../../../l10n/l10n.dart';

/// Top-down 2D plan. Existing furniture is filled, suggested furniture is
/// outlined with a dashed border. The wall seen in the photo is at the top.
class LayoutPlanView extends StatelessWidget {
  const LayoutPlanView({super.key, required this.plan});

  final LayoutPlan plan;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final existing = scheme.primary;
    final suggested = scheme.tertiary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t.layoutBackWall, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 4),
        AspectRatio(
          aspectRatio: plan.roomLengthM / plan.roomWidthM,
          child: LayoutBuilder(builder: (context, c) {
            final scale = c.maxWidth / plan.roomLengthM; // px per metre
            return Semantics(
              label: t.layoutTitle,
              child: Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  border: Border(
                    top: BorderSide(color: scheme.onSurface, width: 4), // the wall in the photo
                    left: BorderSide(color: scheme.outline, width: 2),
                    right: BorderSide(color: scheme.outline, width: 2),
                    bottom: BorderSide(color: scheme.outline, width: 2),
                  ),
                ),
                child: Stack(
                  children: [
                    for (final item in _paintOrder(plan.items))
                      Positioned(
                        left: item.xM * scale,
                        top: item.yM * scale,
                        width: math.max(item.widthM * scale, 6),
                        height: math.max(item.depthM * scale, 6),
                        child: _Piece(item: item, colour: item.suggested ? suggested : existing),
                      ),
                  ],
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 4),
        Text(t.layoutCamera, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            _Legend(colour: existing, label: t.layoutExisting, dashed: false),
            _Legend(colour: suggested, label: t.layoutSuggested, dashed: true),
            Text('${plan.roomLengthM.toStringAsFixed(1)} × ${plan.roomWidthM.toStringAsFixed(1)} m',
                style: Theme.of(context).textTheme.labelMedium),
          ],
        ),
        const SizedBox(height: 4),
        Text(t.layoutNote, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }

  /// Rugs first so they appear under the furniture standing on them.
  static List<LayoutItem> _paintOrder(List<LayoutItem> items) =>
      [...items.where((i) => i.furnitureType == 'rug'), ...items.where((i) => i.furnitureType != 'rug')];
}

class _Piece extends StatelessWidget {
  const _Piece({required this.item, required this.colour});
  final LayoutItem item;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final isRug = item.furnitureType == 'rug';
    final fill = isRug
        ? colour.withValues(alpha: 0.12)
        : item.suggested
            ? colour.withValues(alpha: 0.15)
            : colour.withValues(alpha: 0.85);
    final textColour = (!item.suggested && !isRug) ? Colors.white : Theme.of(context).colorScheme.onSurface;

    return CustomPaint(
      painter: _BorderPainter(colour: colour, dashed: item.suggested),
      child: Container(
        color: fill,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(2),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(t.furniture(item.furnitureType),
              style: TextStyle(color: textColour, fontSize: 11, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}

class _BorderPainter extends CustomPainter {
  _BorderPainter({required this.colour, required this.dashed});
  final Color colour;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final rect = Offset.zero & size;
    if (!dashed) {
      canvas.drawRect(rect, paint);
      return;
    }
    const dash = 5.0, gap = 3.0;
    void line(Offset a, Offset b) {
      final length = (b - a).distance;
      final dir = (b - a) / length;
      for (double d = 0; d < length; d += dash + gap) {
        canvas.drawLine(a + dir * d, a + dir * math.min(d + dash, length), paint);
      }
    }

    line(rect.topLeft, rect.topRight);
    line(rect.topRight, rect.bottomRight);
    line(rect.bottomRight, rect.bottomLeft);
    line(rect.bottomLeft, rect.topLeft);
  }

  @override
  bool shouldRepaint(_BorderPainter old) => old.colour != colour || old.dashed != dashed;
}

class _Legend extends StatelessWidget {
  const _Legend({required this.colour, required this.label, required this.dashed});
  final Color colour;
  final String label;
  final bool dashed;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 16,
            height: 12,
            child: CustomPaint(
              painter: _BorderPainter(colour: colour, dashed: dashed),
              child: ColoredBox(color: colour.withValues(alpha: dashed ? 0.15 : 0.85)),
            ),
          ),
          const SizedBox(width: 6),
          Text(label, style: Theme.of(context).textTheme.labelMedium),
        ],
      );
}
