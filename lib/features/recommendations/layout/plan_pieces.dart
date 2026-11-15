import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../l10n/l10n.dart';
import 'layout_checker.dart';

/// Colour that tells the user how a piece is doing. Null = nothing to report.
Color? statusColour(CheckStatus? status) => switch (status) {
      CheckStatus.error => StatusColours.danger,
      CheckStatus.warning => StatusColours.warning,
      _ => null,
    };

/// One piece of furniture on the top-down plan.
/// Existing pieces are filled, suggested pieces are dashed. A coloured outline
/// shows a problem (amber = worth a look, red = conflict).
class PlanPiece extends StatelessWidget {
  const PlanPiece({
    super.key,
    required this.type,
    required this.suggested,
    this.status,
    this.selected = false,
  });

  final String type;
  final bool suggested;
  final CheckStatus? status;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final base = suggested ? scheme.tertiary : scheme.primary;
    final outline = statusColour(status) ?? base;
    final isRug = type == 'rug';
    final fill = isRug
        ? base.withValues(alpha: 0.12)
        : suggested
            ? base.withValues(alpha: 0.15)
            : base.withValues(alpha: 0.85);
    final textColour = (!suggested && !isRug) ? Colors.white : scheme.onSurface;

    return Semantics(
      label: t.furniture(type),
      selected: selected,
      child: CustomPaint(
        painter: DashedBorderPainter(
          colour: outline,
          dashed: suggested && status == null,
          width: selected ? 3.5 : (status == null ? 1.5 : 2.5),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            boxShadow: selected ? [BoxShadow(color: outline.withValues(alpha: 0.35), blurRadius: 8)] : null,
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(t.furniture(type),
                    style: TextStyle(color: textColour, fontSize: 11, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DashedBorderPainter extends CustomPainter {
  DashedBorderPainter({required this.colour, required this.dashed, this.width = 1.5});

  final Color colour;
  final bool dashed;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    final rect = Offset.zero & size;
    if (!dashed) {
      canvas.drawRect(rect.deflate(width / 2), paint);
      return;
    }
    const dash = 5.0, gap = 3.0;
    void line(Offset a, Offset b) {
      final length = (b - a).distance;
      if (length == 0) return;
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
  bool shouldRepaint(DashedBorderPainter old) =>
      old.colour != colour || old.dashed != dashed || old.width != width;
}

class PlanLegend extends StatelessWidget {
  const PlanLegend({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 16,
      runSpacing: 4,
      alignment: WrapAlignment.center,
      children: [
        _swatch(context, scheme.primary, t.layoutExisting, dashed: false),
        _swatch(context, scheme.tertiary, t.layoutSuggested, dashed: true),
      ],
    );
  }

  Widget _swatch(BuildContext context, Color colour, String label, {required bool dashed}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 16,
            height: 12,
            child: CustomPaint(
              painter: DashedBorderPainter(colour: colour, dashed: dashed),
              child: ColoredBox(color: colour.withValues(alpha: dashed ? 0.15 : 0.85)),
            ),
          ),
          const SizedBox(width: 6),
          Text(label, style: Theme.of(context).textTheme.labelMedium),
        ],
      );
}
