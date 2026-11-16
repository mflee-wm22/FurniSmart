import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'geometry.dart';

/// Top-down furniture symbols, as on an architect's floor plan: a sofa shows its back and arms,
/// a bed its pillows and blanket, a wardrobe its doors. [back] is the wall the piece's back
/// faces (sofa back, bed headboard, wardrobe back), so the user can see which way it points.
class FurnitureSymbolPainter extends CustomPainter {
  FurnitureSymbolPainter({required this.type, required this.back, required this.colour});

  final String type;
  final Wall back;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    // Draw in the piece's own frame: back at the top, width = length along its back wall.
    final along = back.alongX ? size.width : size.height;
    final depth = back.alongX ? size.height : size.width;
    final angle = switch (back) {
      Wall.top => 0.0,
      Wall.right => math.pi / 2,
      Wall.bottom => math.pi,
      Wall.left => -math.pi / 2,
    };
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(angle);
    canvas.translate(-along / 2, -depth / 2);
    _draw(canvas, along, depth);
    canvas.restore();
  }

  void _draw(Canvas c, double w, double d) {
    final line = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final shade = Paint()..color = colour.withValues(alpha: 0.18);
    RRect rr(double x, double y, double rw, double rh, [double r = 3]) =>
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, rw, rh), Radius.circular(r));
    void box(double x, double y, double rw, double rh, {bool fill = false, double r = 3}) {
      if (rw <= 0 || rh <= 0) return;
      if (fill) c.drawRRect(rr(x, y, rw, rh, r), shade);
      c.drawRRect(rr(x, y, rw, rh, r), line);
    }

    switch (type) {
      case 'sofa' || 'armchair':
        final backD = d * 0.24;
        final arm = math.min(w * 0.13, d * 0.22);
        box(0, 0, w, backD, fill: true);                       // backrest
        box(0, backD, arm, d - backD, fill: true);             // arms
        box(w - arm, backD, arm, d - backD, fill: true);
        final seatW = w - 2 * arm;
        final n = type == 'armchair' ? 1 : (seatW / (d * 0.72)).round().clamp(1, 4);
        for (var k = 0; k < n; k++) {
          box(arm + seatW * k / n + 1, backD + 1, seatW / n - 2, d - backD - 3);
        }
      case 'ottoman':
        box(d * 0.06, d * 0.06, w - d * 0.12, d * 0.88, r: 6);
        c.drawCircle(Offset(w / 2, d / 2), 1.5, line);
      case 'chair':
        box(w * 0.1, d * 0.08, w * 0.8, d * 0.84, r: 4);       // seat
        box(w * 0.1, d * 0.08, w * 0.8, d * 0.2, fill: true);  // back
      case 'bed':
        box(0, 0, w, d * 0.05, fill: true);                    // headboard
        final pillows = w / d >= 0.6 ? 2 : 1;
        for (var k = 0; k < pillows; k++) {
          final pw = (w - 6) / pillows;
          box(3 + pw * k + 2, d * 0.08, pw - 4, d * 0.14, r: 5);
        }
        box(1, d * 0.3, w - 2, d * 0.7 - 1, fill: true);      // blanket
        c.drawLine(Offset(1, d * 0.38), Offset(w - 1, d * 0.38), line); // its folded top
      case 'dining table' || 'coffee table':
        final inset = math.min(w, d) * 0.08;
        box(inset, inset, w - 2 * inset, d - 2 * inset, r: 5);
      case 'side table':
        final r = math.min(w, d) / 2 - 1;
        c.drawCircle(Offset(w / 2, d / 2), r, line);
        c.drawCircle(Offset(w / 2, d / 2), r * 0.4, shade);   // a lamp on it
      case 'desk':
        box(w * 0.3, d * 0.1, w * 0.4, d * 0.1, fill: true);   // screen at the back
        box(w * 0.35, d * 0.45, w * 0.3, d * 0.16);            // keyboard
      case 'wardrobe' || 'cabinet':
        final doors = (w / (d * (type == 'wardrobe' ? 0.9 : 1.1))).round().clamp(1, 4);
        for (var k = 1; k < doors; k++) {
          c.drawLine(Offset(w * k / doors, 0), Offset(w * k / doors, d), line);
        }
        if (type == 'wardrobe') {
          // Hanging rail with a few hangers, as on floor plans.
          c.drawLine(Offset(w * 0.05, d / 2), Offset(w * 0.95, d / 2), line);
          for (var x = w * 0.12; x < w * 0.9; x += math.max(w / 9, 6)) {
            c.drawLine(Offset(x - 3, d * 0.3), Offset(x + 3, d * 0.7), line);
          }
        }
        for (var k = 0; k < doors; k++) {                       // handles at the front
          final cx = w * (k + 0.5) / doors;
          c.drawLine(Offset(cx - 3, d - 3), Offset(cx + 3, d - 3), line);
        }
      case 'bookshelf':
        final bays = (w / (d * 1.4)).round().clamp(1, 6);
        for (var k = 1; k < bays; k++) {
          c.drawLine(Offset(w * k / bays, 0), Offset(w * k / bays, d), line);
        }
        c.drawRect(Rect.fromLTWH(0, 0, w, d * 0.4), shade);    // the books
      case 'tv stand':
        box(w * 0.12, d * 0.05, w * 0.76, d * 0.18, fill: true, r: 1); // the TV on it
      case 'refrigerator':
        c.drawLine(Offset(0, d * 0.85), Offset(w, d * 0.85), line);
        c.drawLine(Offset(w * 0.75, d * 0.87), Offset(w * 0.75, d - 2), line);
      case 'lamp':
        final r = math.min(w, d) / 2 - 1;
        c.drawCircle(Offset(w / 2, d / 2), r, line);
        c.drawLine(Offset(w / 2 - r * 0.7, d / 2 - r * 0.7), Offset(w / 2 + r * 0.7, d / 2 + r * 0.7), line);
        c.drawLine(Offset(w / 2 + r * 0.7, d / 2 - r * 0.7), Offset(w / 2 - r * 0.7, d / 2 + r * 0.7), line);
      case 'potted plant':
        final r = math.min(w, d) / 2 - 1;
        final centre = Offset(w / 2, d / 2);
        c.drawCircle(centre, r * 0.45, line);
        for (var k = 0; k < 6; k++) {
          final a = k * math.pi / 3;
          final tip = centre + Offset(math.cos(a), math.sin(a)) * r;
          c.drawLine(centre + Offset(math.cos(a), math.sin(a)) * r * 0.45, tip, line);
        }
      case 'rug':
        final inset = math.min(w, d) * 0.07;
        box(inset, inset, w - 2 * inset, d - 2 * inset, r: 2);
        for (var x = 3.0; x < w - 2; x += 5) {                  // fringe on the short sides
          c.drawLine(Offset(x, 0), Offset(x, inset * 0.6), line);
          c.drawLine(Offset(x, d), Offset(x, d - inset * 0.6), line);
        }
      default:
        break;
    }
  }

  @override
  bool shouldRepaint(FurnitureSymbolPainter old) => old.type != type || old.back != back || old.colour != colour;
}
