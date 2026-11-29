import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/colour_utils.dart';
import '../../data/models/recommendations.dart';
import '../recommendations/layout/furniture_symbol.dart';
import '../recommendations/layout/geometry.dart';
import '../recommendations/layout/layout_checker.dart';
import '../recommendations/layout/plan_pieces.dart';

/// Colours of the plan in the report: the app's light theme, so it prints well on white paper.
final _scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF8B5E3C));
const _doorColour = Color(0xFF8D6E63);
const _windowColour = Color(0xFF4FC3F7);

/// The 2D plan drawn as a PNG for the PDF report, the same way the app draws it: floor-plan
/// symbols facing their wall, a 1 m grid, door swings, doors and windows, and each piece's name.
///
/// [label] turns a furniture type into its name in the user's language. [colours] are the
/// room's recommended colours, best first (new pieces are drawn in the first one, as in the app).
/// [colourOf] gives every piece its colour as in the 3D view (PieceColours.of, v1.29).
Future<Uint8List> renderPlanPng(
  LayoutPlan plan, {
  required String Function(String type) label,
  List<String> colours = const [],
  double maxWidthPx = 1400,
  String? Function(LayoutItem item)? colourOf,
}) async {
  final length = plan.roomLengthM, width = plan.roomWidthM;
  final scale = math.min(160.0, maxWidthPx / length); // pixels per metre
  const pad = 8.0; // room for the thick back wall line
  final size = Size(length * scale + pad * 2, width * scale + pad * 2);

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
  canvas.translate(pad, pad);
  final room = Rect.fromLTWH(0, 0, length * scale, width * scale);
  canvas.drawRect(room, Paint()..color = _scheme.surfaceContainerHighest);

  // 1 m grid.
  final grid = Paint()
    ..color = _scheme.outline.withValues(alpha: 0.2)
    ..strokeWidth = 1;
  for (var x = scale; x < room.width - 1; x += scale) {
    canvas.drawLine(Offset(x, 0), Offset(x, room.height), grid);
  }
  for (var y = scale; y < room.height - 1; y += scale) {
    canvas.drawLine(Offset(0, y), Offset(room.width, y), grid);
  }

  // Door swings under the furniture.
  for (final o in plan.openings.where((o) => o.isDoor)) {
    final b = doorSwing(o, length, width);
    _paintAt(canvas, b, scale, DoorSwingPainter(wall: o.wall, colour: StatusColours.warning));
  }

  // Pieces: rugs first, as they lie under the rest.
  final report = checkLayout(plan);
  final order = List.generate(plan.items.length, (i) => i)
    ..sort((a, b) => (plan.items[a].furnitureType == 'rug' ? 0 : 1).compareTo(plan.items[b].furnitureType == 'rug' ? 0 : 1));
  for (final i in order) {
    _piece(canvas, plan, i, scale, report.statusOf(i), colours.firstOrNull, label, colourOf);
  }

  // Doors and windows on top.
  for (final o in plan.openings) {
    final b = openingBand(o, length, width);
    final r = Rect.fromLTWH(b.x * scale, b.y * scale, b.w * scale, b.d * scale);
    final c = o.isDoor ? _doorColour : _windowColour;
    canvas.drawRect(r, Paint()..color = o.isDoor ? c : c.withValues(alpha: 0.55));
    canvas.drawRect(r, Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5);
  }

  // Walls: the one seen in the photo is thick.
  final side = Paint()
    ..color = _scheme.outline
    ..strokeWidth = 3;
  canvas.drawLine(room.bottomLeft, room.bottomRight, side);
  canvas.drawLine(room.topLeft, room.bottomLeft, side);
  canvas.drawLine(room.topRight, room.bottomRight, side);
  canvas.drawLine(room.topLeft, room.topRight, Paint()
    ..color = _scheme.onSurface
    ..strokeWidth = 6);

  final image = await recorder.endRecording().toImage(size.width.ceil(), size.height.ceil());
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

void _paintAt(Canvas canvas, Box b, double scale, CustomPainter painter) {
  canvas.save();
  canvas.translate(b.x * scale, b.y * scale);
  painter.paint(canvas, Size(b.w * scale, b.d * scale));
  canvas.restore();
}

void _piece(Canvas canvas, LayoutPlan plan, int i, double scale, CheckStatus? status, String? newColour,
    String Function(String) label, String? Function(LayoutItem item)? colourOf) {
  final item = plan.items[i];
  final hex = item.colourHex ?? colourOf?.call(item) ?? (item.suggested ? newColour : null);
  final colour = hex == null ? null : colorFromHex(hex);
  final base = colour ?? (item.suggested ? _scheme.tertiary : _scheme.primary);
  final isRug = item.furnitureType == 'rug';
  // Same look as PlanPiece in the app.
  final fill = isRug
      ? base.withValues(alpha: colour != null ? 0.35 : 0.12)
      : colour != null
          ? base.withValues(alpha: item.suggested ? 0.8 : 0.9)
          : item.suggested
              ? base.withValues(alpha: 0.15)
              : base.withValues(alpha: 0.85);
  final floor = Color.alphaBlend(fill, _scheme.surfaceContainerHighest);
  final ink = colour != null
      ? (isRug ? _scheme.onSurface : onColour(floor))
      : (!item.suggested && !isRug) ? Colors.white : _scheme.onSurface;
  final outline = statusColour(status) ?? base;

  final box = Box.of(item);
  final rect = Rect.fromLTWH(box.x * scale, box.y * scale, box.w * scale, box.d * scale);
  canvas.drawRect(rect, Paint()..color = fill);
  _paintAt(canvas, box, scale,
      FurnitureSymbolPainter(type: item.furnitureType, back: pieceBack(plan.items, i, plan.roomLengthM, plan.roomWidthM), colour: ink.withValues(alpha: 0.55)));
  _paintAt(canvas, box, scale,
      DashedBorderPainter(colour: outline, dashed: item.suggested && status == null, width: status == null ? 2 : 3));

  // The name on a soft tag, shrunk to fit the piece.
  final text = TextPainter(
    text: TextSpan(text: label(item.furnitureType), style: TextStyle(color: ink, fontSize: 18, fontWeight: FontWeight.w600)),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final room = math.max(1.0, rect.width - 6);
  final fit = math.min(1.0, math.min(room / (text.width + 6), (rect.height - 4) / text.height));
  if (fit < 0.35) return; // too small to read: the legend and the list name it
  canvas.save();
  canvas.translate(rect.center.dx, rect.center.dy);
  canvas.scale(fit);
  final tag = Rect.fromCenter(center: Offset.zero, width: text.width + 6, height: text.height);
  canvas.drawRRect(RRect.fromRectAndRadius(tag, const Radius.circular(4)), Paint()..color = floor.withValues(alpha: 0.85));
  text.paint(canvas, Offset(-text.width / 2, -text.height / 2));
  canvas.restore();
}
