import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/colour_utils.dart';
import '../../../l10n/l10n.dart';
import 'furniture_symbol.dart';
import 'geometry.dart';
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
    this.colour,
    this.back = Wall.top,
  });

  final String type;
  final bool suggested;
  final CheckStatus? status;
  final bool selected;

  /// The wall the piece's back faces: the symbol (sofa back, bed headboard) is drawn on that side.
  final Wall back;

  /// The piece's own colour (the one recommended or chosen for it). Null = the theme colours.
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final base = colour ?? (suggested ? scheme.tertiary : scheme.primary);
    final outline = statusColour(status) ?? (colour != null && !suggested ? colour! : base);
    final isRug = type == 'rug';
    // A piece with its own colour is shown in that colour whether it is new or not (new ones stay
    // dashed); without one, existing pieces are solid and suggested pieces are a pale tint.
    final fill = isRug
        ? base.withValues(alpha: colour != null ? 0.35 : 0.12)
        : colour != null
            ? base.withValues(alpha: suggested ? 0.8 : 0.9)
            : suggested
                ? base.withValues(alpha: 0.15)
                : base.withValues(alpha: 0.85);
    final textColour = colour != null
        ? (isRug ? scheme.onSurface : onColour(Color.alphaBlend(fill, scheme.surfaceContainerHighest)))
        : (!suggested && !isRug) ? Colors.white : scheme.onSurface;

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
          child: CustomPaint(
            painter: FurnitureSymbolPainter(
              type: type,
              back: back,
              colour: textColour.withValues(alpha: 0.55),
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: DecoratedBox(
                    // A soft tag behind the name keeps it readable over the symbol's lines.
                    decoration: BoxDecoration(
                      color: Color.alphaBlend(fill, scheme.surfaceContainerHighest).withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Text(t.furniture(type),
                          style: TextStyle(color: textColour, fontSize: 11, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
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

/// A door or window symbol on a wall: a door is a leaf, a window is a pane with two lines.
class OpeningSymbol extends StatelessWidget {
  const OpeningSymbol({super.key, required this.isDoor, required this.selected});

  final bool isDoor;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final colour = isDoor ? const Color(0xFF8D6E63) : const Color(0xFF4FC3F7);
    return Semantics(
      label: isDoor ? t.furnDoor : t.furnWindow,
      selected: selected,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isDoor ? colour : colour.withValues(alpha: 0.55),
          border: Border.all(color: selected ? scheme.primary : colour, width: selected ? 3 : 1.5),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// The quarter circle a door sweeps when it opens. [hinge] is the corner of the swing box that
/// the door turns around; the fill must stay free of furniture.
class DoorSwingPainter extends CustomPainter {
  DoorSwingPainter({required this.wall, required this.colour});

  final String wall;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width;
    // Hinge corner and the quadrant that opens into the room.
    final (Offset hinge, double start) = switch (wall) {
      'bottom' => (Offset(0, size.height), -math.pi / 2),
      'right' => (Offset(size.width, 0), math.pi / 2),
      _ => (Offset.zero, 0.0), // top and left
    };
    final path = Path()
      ..moveTo(hinge.dx, hinge.dy)
      ..arcTo(Rect.fromCircle(center: hinge, radius: r), start, math.pi / 2, false)
      ..close();
    canvas.drawPath(path, Paint()..color = colour.withValues(alpha: 0.14));
    canvas.drawPath(
      path,
      Paint()
        ..color = colour.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(DoorSwingPainter old) => old.wall != wall || old.colour != colour;
}

class PlanLegend extends StatelessWidget {
  const PlanLegend({super.key, this.showOpenings = false});

  /// Add door and window to the legend (only when the plan has any).
  final bool showOpenings;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 16,
      runSpacing: 4,
      alignment: WrapAlignment.center,
      children: [
        // Pieces are drawn in their own colours (as in the 3D view, v1.29): the border tells them
        // apart - solid for pieces in the room, dashed for suggested ones.
        _swatch(context, scheme.onSurfaceVariant, t.layoutExisting, dashed: false, fill: 0.25),
        _swatch(context, scheme.onSurfaceVariant, t.layoutSuggested, dashed: true, fill: 0.08),
        if (showOpenings) ...[
          _swatch(context, const Color(0xFF8D6E63), t.furnDoor, dashed: false),
          _swatch(context, const Color(0xFF4FC3F7), t.furnWindow, dashed: false),
        ],
      ],
    );
  }

  Widget _swatch(BuildContext context, Color colour, String label, {required bool dashed, double? fill}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 16,
            height: 12,
            child: CustomPaint(
              painter: DashedBorderPainter(colour: colour, dashed: dashed),
              child: ColoredBox(color: colour.withValues(alpha: fill ?? (dashed ? 0.15 : 0.85))),
            ),
          ),
          const SizedBox(width: 6),
          Text(label, style: Theme.of(context).textTheme.labelMedium),
        ],
      );
}
