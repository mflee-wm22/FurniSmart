import 'dart:math' as math;
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../app/app_info.dart';
import '../../data/models/colour_sets.dart';
import '../../data/models/compatibility_result.dart';
import '../../data/models/piece_colours.dart';
import '../../data/models/recommendations.dart';
import '../../data/models/room_analysis.dart';
import '../../data/models/style.dart';
import '../../l10n/l10n.dart';
import '../compatibility/compatibility_screen.dart' show reasonText;
import '../recommendations/layout/layout_check_text.dart';
import '../recommendations/layout/layout_checker.dart';
import '../recommendations/layout/plan_compare.dart' show PlanFigures;

/// Everything that goes into one room report. Pictures are passed in already downloaded,
/// so building the PDF itself needs no network (and can be tested).
class ReportData {
  const ReportData({
    required this.analysis,
    required this.madeAt,
    this.recommendations,
    this.checks = const [],
    this.photo,
    this.plan,
    this.productPhotos = const {},
    this.wallPhotos = const {},
    this.view3d,
    this.style,
    this.pieceColours,
    this.savedPlanImages = const {},
  });

  /// Every piece's colour as in the 3D view (v1.29); null = only the colours the plan has.
  final PieceColours? pieceColours;

  /// The saved plans (A/B/C) drawn as PNGs, by their index in analysis.savedPlans.
  final Map<int, Uint8List> savedPlanImages;

  /// A picture of the plan as a 3D room (JPEG), from the phone's 3D view or the server (v1.28).
  final Uint8List? view3d;

  /// The chosen style's palette and picks, for the style and colours section (v1.28).
  final StyleRecommendation? style;

  /// Photos of the other walls by wall (left, right, bottom), when the user added any.
  final Map<String, Uint8List> wallPhotos;

  final RoomAnalysis analysis;
  final Recommendations? recommendations;
  final List<CompatibilityResult> checks;
  final DateTime madeAt;

  /// The room photo (JPEG/PNG). Null = left out.
  final Uint8List? photo;

  /// The 2D plan as a PNG (see renderPlanPng).
  final Uint8List? plan;

  /// Product photos by compatibility check id.
  final Map<String, Uint8List> productPhotos;
}

/// Fonts for the report. Without them the PDF's built-in Helvetica is used (Latin letters only).
class ReportFonts {
  const ReportFonts({required this.base, required this.bold, this.fallback = const []});
  final pw.Font base;
  final pw.Font bold;

  /// For letters the base font does not have (Chinese).
  final List<pw.Font> fallback;
}

const _brown = PdfColor.fromInt(0xFF8B5E3C);
const _grey = PdfColor.fromInt(0xFF6D6259);
const _line = PdfColor.fromInt(0xFFE0D6CC);
const _good = PdfColor.fromInt(0xFF2E7D32);
const _warning = PdfColor.fromInt(0xFFED6C02);
const _danger = PdfColor.fromInt(0xFFC62828);
const _boxColour = PdfColor.fromInt(0xFF00B0FF);

PdfColor _hex(String hex) {
  final v = int.tryParse(hex.replaceFirst('#', ''), radix: 16);
  return v == null ? PdfColors.grey : PdfColor.fromInt(0xFF000000 | v);
}

String _m(double v, [int digits = 1]) => v.toStringAsFixed(digits);

/// "16 Nov 2026 10:30" in the app's language (same locale tag as History uses).
String _date(DateTime when, String localeName) {
  try {
    return DateFormat.yMMMd(localeName.replaceAll('_', '-')).add_Hm().format(when);
  } on Exception {
    return DateFormat('yyyy-MM-dd HH:mm').format(when); // date names for this language not loaded
  }
}

/// A one-file summary of everything the room has: photo and colours, size and space, the 2D plan
/// with its checks, the plan in 3D, the furniture to add, the style and the colour of every piece,
/// all saved colour sets and saved plans (v1.30), the colour advice, tips, and every product
/// checked against the room. Sections without data are left out.
/// Sections without data (no recommendations yet, no product checks) are left out.
Future<Uint8List> buildReportPdf(ReportData d, AppLocalizations t, {ReportFonts? fonts}) {
  final theme = fonts == null
      ? pw.ThemeData.base()
      : pw.ThemeData.withFont(base: fonts.base, bold: fonts.bold, fontFallback: fonts.fallback);
  final doc = pw.Document(
    title: '${t.reportTitle}: ${d.analysis.title}',
    author: 'FurniSmart',
    creator: 'FurniSmart $appVersion',
    theme: theme.copyWith(defaultTextStyle: theme.defaultTextStyle.copyWith(fontSize: 10, lineSpacing: 1.5)),
  );
  final recs = d.recommendations;
  final date = _date(d.madeAt, t.localeName);

  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 36, 40, 36),
    footer: (ctx) => pw.Container(
      alignment: pw.Alignment.centerRight,
      margin: const pw.EdgeInsets.only(top: 12),
      child: pw.Text(t.reportFooter(appVersion, ctx.pageNumber, ctx.pagesCount),
          style: const pw.TextStyle(fontSize: 8, color: _grey)),
    ),
    build: (ctx) => [
      _header(t, d.analysis, date),
      pw.SizedBox(height: 14),
      if (d.photo != null) _photo(t, d.analysis, d.photo!),
      if (d.wallPhotos.isNotEmpty) ..._titled(t.reportOtherWalls, [_wallPhotos(t, d.wallPhotos)]),
      ..._titled(t.reportRoomTitle, [
        _roomColours(t, d.analysis),
        pw.SizedBox(height: 10),
        _furnitureList(t, d.analysis),
      ]),
      if (recs != null) ...[
        ..._titled(t.spaceTitle, _space(t, recs)),
        if (recs.layout != null) ..._titled(t.layoutTitle, _plan(t, recs.layout!, d.plan)),
        if (recs.layout != null && d.view3d != null) ..._titled(t.report3dTitle, [_view3d(t, d.view3d!)]),
        if (recs.layout != null && recs.layout!.items.any((i) => i.suggested))
          ..._titled(t.reportShoppingTitle, _shopping(t, recs.layout!, d.pieceColours, d.style)),
        if (recs.layout != null)
          ..._titled(t.reportStyleTitle, _styleAndColours(t, d.analysis, recs.layout!, d.style, d.pieceColours)),
        if (d.analysis.colourSets.sets.isNotEmpty) ..._titled(t.reportSetsTitle, _colourSets(t, d.analysis)),
        if (d.analysis.savedPlans.isNotEmpty && recs.layout != null)
          ..._titled(t.reportSavedPlansTitle, _savedPlans(t, d.analysis, recs.layout!, d.savedPlanImages)),
        ..._titled(t.coloursTitle, _colourAdvice(t, recs)),
        if (recs.arrangementSuggestions.isNotEmpty)
          ..._titled(recs.arrangementSuggestions.first.scenario == 'empty' ? t.tipsEmptyTitle : t.tipsTitle, [
            for (final a in recs.arrangementSuggestions)
              if (t.message(a.message.code, a.message.params) case final text when text.isNotEmpty) _bullet(text),
          ]),
      ] else
        ..._titled(t.recTitle, [pw.Text(t.reportNoRecommendations, style: const pw.TextStyle(color: _grey))]),
      if (d.checks.isNotEmpty)
        ..._titled(t.reportProductsTitle, [for (final c in d.checks) _product(t, c, d.productPhotos[c.id])]),
    ],
  ));
  return doc.save();
}

pw.Widget _header(AppLocalizations t, RoomAnalysis a, String date) {
  final facts = [
    t.reportMadeOn(date),
    t.reportRoomType(t.roomTypeName(a.roomType)),
    if (a.selectedStyle != null) t.reportStyle(t.styleName(a.selectedStyle!)),
  ];
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text('FurniSmart · ${t.reportTitle}',
          style: pw.TextStyle(fontSize: 10, color: _brown, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 4),
      pw.Text(a.title, style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 4),
      pw.Text(facts.join('   ·   '), style: const pw.TextStyle(color: _grey)),
      pw.SizedBox(height: 8),
      pw.Container(height: 2, color: _brown),
    ],
  );
}

pw.Widget _section(String title) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 18, bottom: 8),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(title, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: _brown)),
        pw.SizedBox(height: 3),
        pw.Container(height: 0.6, color: _line),
      ]),
    );

/// A section: its title is kept on the same page as the first block under it, and each block
/// moves to the next page whole instead of being split.
List<pw.Widget> _titled(String title, List<pw.Widget> blocks) {
  if (blocks.isEmpty) return const [];
  pw.Widget whole(pw.Widget w) => pw.Inseparable(child: w);
  return [
    whole(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [_section(title), blocks.first])),
    for (final b in blocks.skip(1)) whole(b),
  ];
}

pw.Widget _bullet(String text, {PdfColor colour = _brown}) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 4),
      child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Container(
          width: 6,
          height: 6,
          margin: const pw.EdgeInsets.only(top: 4, right: 8),
          decoration: pw.BoxDecoration(color: colour, shape: pw.BoxShape.circle),
        ),
        pw.Expanded(child: pw.Text(text)),
      ]),
    );

pw.Widget _swatch(String hex, {String? caption, double size = 34}) => pw.Column(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.Container(
          width: size,
          height: size,
          decoration: pw.BoxDecoration(
            color: _hex(hex),
            borderRadius: pw.BorderRadius.circular(6),
            border: pw.Border.all(color: _line, width: 0.6),
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Text(hex.toUpperCase(), style: const pw.TextStyle(fontSize: 7, color: _grey)),
        if (caption != null) pw.Text(caption, style: const pw.TextStyle(fontSize: 8)),
      ],
    );

/// The extra wall photos in one row, each with its wall's name.
pw.Widget _wallPhotos(AppLocalizations t, Map<String, Uint8List> photos) {
  String label(String wall) => switch (wall) { 'left' => t.wallSideLeft, 'right' => t.wallSideRight, _ => t.wallBehind };
  return pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    for (final wall in const ['left', 'right', 'bottom'])
      if (photos[wall] case final bytes?)
        pw.Expanded(
          child: pw.Padding(
            padding: const pw.EdgeInsets.only(right: 8),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.SizedBox(height: 110, child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain)),
              pw.SizedBox(height: 3),
              pw.Text(label(wall), style: const pw.TextStyle(fontSize: 9, color: _grey)),
            ]),
          ),
        ),
  ]);
}

/// The photo with the detected furniture boxed and named, as in the app.
pw.Widget _photo(AppLocalizations t, RoomAnalysis a, Uint8List bytes) {
  const maxW = 515.0, maxH = 300.0;
  final aspect = a.imageWidth / math.max(1, a.imageHeight);
  final w = math.min(maxW, maxH * aspect), h = w / aspect;
  final k = w / a.imageWidth;
  return pw.Center(
    child: pw.SizedBox(
      width: w,
      height: h,
      child: pw.Stack(children: [
        pw.Positioned.fill(child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.fill)),
        for (final f in a.detectedFurniture)
          pw.Positioned(
            left: f.bboxX * k,
            top: f.bboxY * k,
            child: pw.Container(
              width: math.max(2, f.bboxWidth * k),
              height: math.max(2, f.bboxHeight * k),
              decoration: pw.BoxDecoration(border: pw.Border.all(color: _boxColour, width: 1.2)),
              alignment: pw.Alignment.topLeft,
              child: pw.Container(
                color: _boxColour,
                padding: const pw.EdgeInsets.symmetric(horizontal: 2),
                child: pw.Text(t.furniture(f.className), style: const pw.TextStyle(fontSize: 6, color: PdfColors.white)),
              ),
            ),
          ),
      ]),
    ),
  );
}

pw.Widget _roomColours(AppLocalizations t, RoomAnalysis a) {
  pw.Widget labelled(String label, DominantColour? c) => c == null
      ? pw.SizedBox()
      : pw.Padding(
          padding: const pw.EdgeInsets.only(right: 18),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(label, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 3),
            _swatch(c.hexCode, size: 40),
          ]),
        );
  return pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    labelled(t.analysisWall, a.wallColour),
    labelled(t.analysisFloor, a.floorColour),
    pw.Expanded(
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(t.analysisDominantColours, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 3),
        pw.Wrap(spacing: 8, runSpacing: 6, children: [
          for (final c in a.dominantColours) _swatch(c.hexCode, caption: '${c.proportionPct.round()}%', size: 30),
        ]),
      ]),
    ),
  ]);
}

pw.Widget _furnitureList(AppLocalizations t, RoomAnalysis a) {
  final counts = <String, int>{};
  for (final f in a.detectedFurniture) {
    counts[f.className] = (counts[f.className] ?? 0) + 1;
  }
  final text = counts.isEmpty
      ? t.analysisEmptyMessage
      : [for (final e in counts.entries) e.value > 1 ? '${t.furniture(e.key)} × ${e.value}' : t.furniture(e.key)].join(', ');
  return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    pw.Text(t.analysisDetected(a.detectedFurniture.length), style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
    pw.SizedBox(height: 2),
    pw.Text(text),
  ]);
}

List<pw.Widget> _colourAdvice(AppLocalizations t, Recommendations recs) {
  final labels = {
    HarmonyRule.complementary: (t.ruleComplementary, t.ruleComplementaryDesc),
    HarmonyRule.analogous: (t.ruleAnalogous, t.ruleAnalogousDesc),
    HarmonyRule.neutral: (t.ruleNeutral, t.ruleNeutralDesc),
  };
  return [
    for (final rule in HarmonyRule.values)
      if (recs.colourRecommendations.any((r) => r.ruleType == rule))
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 10),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.RichText(
              text: pw.TextSpan(children: [
                pw.TextSpan(text: '${labels[rule]!.$1}  ', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                pw.TextSpan(text: labels[rule]!.$2, style: const pw.TextStyle(color: _grey)),
              ]),
            ),
            pw.SizedBox(height: 4),
            pw.Wrap(spacing: 10, runSpacing: 6, children: [
              for (final r in recs.colourRecommendations.where((r) => r.ruleType == rule))
                _swatch(r.recommendedHex, caption: '${r.harmonyScore.round()}'),
            ]),
          ]),
        ),
    pw.Text(t.reportHarmonyNote, style: const pw.TextStyle(fontSize: 8, color: _grey)),
  ];
}

List<pw.Widget> _space(AppLocalizations t, Recommendations recs) {
  final s = recs.spaceSummary;
  final ratio = (s.occupancyPct / 100).clamp(0.0, 1.0);
  return [
    pw.Text(t.reportRoomSize(_m(recs.roomLengthM, 2), _m(recs.roomWidthM, 2)) +
        (recs.dimensionsEstimated ? '  (${t.reportEstimated})' : '')),
    pw.SizedBox(height: 2),
    pw.Text(t.spaceSummary(_m(s.roomAreaM2), _m(s.occupiedAreaM2), _m(s.remainingAreaM2))),
    pw.SizedBox(height: 4),
    pw.Container(
      height: 7,
      decoration: pw.BoxDecoration(color: _line, borderRadius: pw.BorderRadius.circular(3)),
      child: pw.Row(children: [
        pw.Expanded(
          flex: math.max(1, (ratio * 1000).round()),
          child: pw.Container(
            decoration: pw.BoxDecoration(
                color: s.highOccupancy ? _warning : _good, borderRadius: pw.BorderRadius.circular(3)),
          ),
        ),
        if (ratio < 1) pw.Expanded(flex: math.max(1, ((1 - ratio) * 1000).round()), child: pw.SizedBox()),
      ]),
    ),
    pw.SizedBox(height: 2),
    pw.Text(t.spaceOccupied(s.occupancyPct.toStringAsFixed(0)), style: const pw.TextStyle(fontSize: 8, color: _grey)),
    if (s.highOccupancy) ...[
      pw.SizedBox(height: 4),
      _bullet('${t.highOccupancyTitle}. ${t.highOccupancyMessage}', colour: _warning),
    ],
    if (recs.sizeSuggestions.isNotEmpty) ...[
      pw.SizedBox(height: 8),
      pw.Text(t.sizeTitle, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 4),
      for (final size in recs.sizeSuggestions)
        _bullet(
          '${size.sizeLabel == null ? t.furniture(size.furnitureType) : t.sizeLabel(size.sizeLabel!)}: '
          '${t.message(size.message.code, size.message.params)}',
          colour: size.fits ? _good : _danger,
        ),
    ],
  ];
}

List<pw.Widget> _plan(AppLocalizations t, LayoutPlan plan, Uint8List? png) {
  final report = checkLayout(plan);
  final score = report.score;
  final scoreColour = score >= 85 ? _good : (score >= 60 ? _warning : _danger);
  final ordered = [...report.checks]..sort((a, b) => b.status.index.compareTo(a.status.index));
  // A pale tint on white, as suggested pieces are drawn (15% colour).
  PdfColor paleOf(PdfColor c) => PdfColor(0.85 + c.red * 0.15, 0.85 + c.green * 0.15, 0.85 + c.blue * 0.15);
  pw.Widget key(PdfColor c, String label, {bool pale = false, bool dashed = false}) =>
      pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
        pw.Container(
          width: 12,
          height: 9,
          decoration: pw.BoxDecoration(
            color: pale ? paleOf(c) : c,
            border: pw.Border.all(color: c, width: 0.8, style: dashed ? pw.BorderStyle.dashed : pw.BorderStyle.solid),
          ),
        ),
        pw.SizedBox(width: 4),
        pw.Text(label, style: const pw.TextStyle(fontSize: 8)),
      ]);
  return [
    if (png != null)
      pw.Column(children: [
        pw.Text('${t.layoutBackWall} · ${_m(plan.roomLengthM, 2)} m', style: const pw.TextStyle(fontSize: 8, color: _grey)),
        pw.SizedBox(height: 3),
        pw.ConstrainedBox(
          constraints: const pw.BoxConstraints(maxHeight: 340, maxWidth: 515),
          child: pw.Image(pw.MemoryImage(png), fit: pw.BoxFit.contain),
        ),
        pw.SizedBox(height: 3),
        pw.Text('${t.layoutCamera} · ${t.reportPlanDepth(_m(plan.roomWidthM, 2))}',
            style: const pw.TextStyle(fontSize: 8, color: _grey)),
        pw.SizedBox(height: 6),
        pw.Wrap(spacing: 14, runSpacing: 4, alignment: pw.WrapAlignment.center, children: [
          // Pieces have their own colours: the border tells them apart (solid / dashed).
          key(_grey, t.layoutExisting, pale: true),
          key(_grey, t.layoutSuggested, pale: true, dashed: true),
          if (plan.openings.any((o) => o.isDoor)) key(const PdfColor.fromInt(0xFF8D6E63), t.furnDoor),
          if (plan.openings.any((o) => !o.isDoor)) key(const PdfColor.fromInt(0xFF4FC3F7), t.furnWindow),
        ]),
      ]),
    pw.SizedBox(height: 10),
    pw.Row(children: [
      pw.Container(
        width: 44,
        height: 44,
        alignment: pw.Alignment.center,
        decoration: pw.BoxDecoration(shape: pw.BoxShape.circle, border: pw.Border.all(color: scoreColour, width: 3)),
        child: pw.Text('$score', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: scoreColour)),
      ),
      pw.SizedBox(width: 10),
      pw.Expanded(
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(t.layoutChecksTitle, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Text(t.layoutScore('$score'), style: const pw.TextStyle(color: _grey)),
        ]),
      ),
    ]),
    pw.SizedBox(height: 6),
    for (final c in ordered)
      if (t.layoutCheckText(c) case final text when text.isNotEmpty)
        _bullet(text,
            colour: switch (c.status) {
              CheckStatus.pass => _good,
              CheckStatus.warning => _warning,
              CheckStatus.error => _danger,
            }),
  ];
}

pw.Widget _view3d(AppLocalizations t, Uint8List jpeg) => pw.Column(children: [
      pw.ConstrainedBox(
        constraints: const pw.BoxConstraints(maxHeight: 360, maxWidth: 515),
        child: pw.ClipRRect(
          horizontalRadius: 6,
          verticalRadius: 6,
          child: pw.Image(pw.MemoryImage(jpeg), fit: pw.BoxFit.contain),
        ),
      ),
      pw.SizedBox(height: 4),
      pw.Text(t.report3dNote, style: const pw.TextStyle(fontSize: 8, color: _grey)),
    ]);

/// The chosen style (its name, what it is, its palette), the colour set in use, and the colour
/// of every piece on the plan: its own colour from the photo, the set's, or the style's.
List<pw.Widget> _styleAndColours(
    AppLocalizations t, RoomAnalysis a, LayoutPlan plan, StyleRecommendation? style, PieceColours? colours) {
  final key = a.selectedStyle;
  final picks = <String, String>{
    if (style != null)
      for (final p in style.picks.reversed) p.furnitureType: p.hexCode, // reversed: the first pick wins
  };
  final set = a.colourSets.activeSet;
  // One line per kind of piece and colour: "Sofa", "Chair × 2", "TV stand (new)".
  // With the room's piece colours every piece has the colour the 3D view shows; pieces that keep
  // their photo colour say so.
  final rows = <(String, String?, bool, bool), int>{};
  for (final item in plan.items) {
    final hex = colours?.of(item) ?? item.colourHex ?? (item.suggested ? picks[item.furnitureType] : null);
    final photo = colours == null ? item.colourHex == null && !item.suggested : colours.fromPhoto(item);
    final k = (item.furnitureType, hex?.toUpperCase(), item.suggested, photo);
    rows[k] = (rows[k] ?? 0) + 1;
  }
  pw.Widget piece((String, String?, bool, bool) k, int n) => pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: _line, width: 0.6), borderRadius: pw.BorderRadius.circular(4)),
        child: pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
          pw.Container(
            width: 12,
            height: 12,
            decoration: pw.BoxDecoration(
              color: k.$2 == null ? PdfColors.white : _hex(k.$2!),
              border: pw.Border.all(color: k.$2 == null ? _grey : _line, width: 0.6),
              borderRadius: pw.BorderRadius.circular(2),
            ),
          ),
          pw.SizedBox(width: 5),
          pw.Text(
            '${t.furniture(k.$1)}${n > 1 ? ' × $n' : ''}${k.$3 ? ' (${t.reportNewPiece})' : ''}'
            '${k.$4 ? ' · ${t.reportPhotoColour}' : ''}${k.$2 == null ? '' : ' · ${k.$2}'}',
            style: const pw.TextStyle(fontSize: 8),
          ),
        ]),
      );
  return [
    pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      if (key == null)
        pw.Text(t.reportNoStyle, style: const pw.TextStyle(color: _grey))
      else ...[
        pw.Text(t.styleName(key), style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        pw.Text(t.styleDescription(key), style: const pw.TextStyle(color: _grey)),
        if (style != null && style.palette.isNotEmpty) ...[
          pw.SizedBox(height: 6),
          pw.Text(t.stylePalette, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 3),
          pw.Wrap(spacing: 8, runSpacing: 6, children: [for (final hex in style.palette) _swatch(hex, size: 26)]),
        ],
      ],
      pw.SizedBox(height: 8),
      pw.Text(set == null ? t.reportNoColourSet : t.reportColourSet(set.name),
          style: pw.TextStyle(fontWeight: set == null ? pw.FontWeight.normal : pw.FontWeight.bold)),
    ]),
    if (rows.isNotEmpty)
      pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.SizedBox(height: 8),
        pw.Text(t.reportPieceColours, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        pw.Text(t.reportPieceColoursHint, style: const pw.TextStyle(color: _grey)),
        pw.SizedBox(height: 4),
        pw.Wrap(spacing: 6, runSpacing: 6, children: [for (final e in rows.entries) piece(e.key, e.value)]),
      ]),
  ];
}

/// A small colour square with a name next to it.
pw.Widget _chip(String? hex, String text) => pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: pw.BoxDecoration(border: pw.Border.all(color: _line, width: 0.6), borderRadius: pw.BorderRadius.circular(4)),
      child: pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
        pw.Container(
          width: 12,
          height: 12,
          decoration: pw.BoxDecoration(
            color: hex == null ? PdfColors.white : _hex(hex),
            border: pw.Border.all(color: hex == null ? _grey : _line, width: 0.6),
            borderRadius: pw.BorderRadius.circular(2),
          ),
        ),
        pw.SizedBox(width: 5),
        pw.Text(text, style: const pw.TextStyle(fontSize: 8)),
      ]),
    );

/// The new pieces the plan suggests, as a shopping list: name, floor space, colour.
List<pw.Widget> _shopping(AppLocalizations t, LayoutPlan plan, PieceColours? colours, StyleRecommendation? style) {
  final picks = <String, String>{
    if (style != null)
      for (final p in style.picks.reversed) p.furnitureType: p.hexCode,
  };
  String cm(double m) => (m * 100).round().toString();
  // The same piece twice (two chairs of one size and colour) is one line "× 2".
  final rows = <(String, String, String?), int>{};
  for (final item in plan.items.where((i) => i.suggested)) {
    final hex = colours?.of(item) ?? item.colourHex ?? picks[item.furnitureType];
    final k = (item.furnitureType, '${cm(item.widthM)} × ${cm(item.depthM)} cm', hex?.toUpperCase());
    rows[k] = (rows[k] ?? 0) + 1;
  }
  pw.Widget cell(String text, {bool bold = false, pw.TextAlign align = pw.TextAlign.left}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: pw.Text(text, textAlign: align, style: pw.TextStyle(fontWeight: bold ? pw.FontWeight.bold : null)),
      );
  return [
    pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text(t.reportShoppingHint, style: const pw.TextStyle(color: _grey)),
      pw.SizedBox(height: 6),
      pw.Table(
        border: pw.TableBorder.all(color: _line, width: 0.6),
        columnWidths: const {
          0: pw.FixedColumnWidth(24),
          1: pw.FlexColumnWidth(3),
          2: pw.FlexColumnWidth(2),
          3: pw.FlexColumnWidth(2),
        },
        children: [
          for (final (i, e) in rows.entries.indexed)
            pw.TableRow(children: [
              cell('${i + 1}', align: pw.TextAlign.center),
              cell('${t.furniture(e.key.$1)}${e.value > 1 ? ' × ${e.value}' : ''}', bold: true),
              cell(e.key.$2),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: pw.Row(children: [
                  if (e.key.$3 != null) ...[
                    pw.Container(
                      width: 12,
                      height: 12,
                      decoration: pw.BoxDecoration(
                          color: _hex(e.key.$3!),
                          border: pw.Border.all(color: _line, width: 0.6),
                          borderRadius: pw.BorderRadius.circular(2)),
                    ),
                    pw.SizedBox(width: 5),
                    pw.Text(e.key.$3!, style: const pw.TextStyle(fontSize: 8)),
                  ],
                ]),
              ),
            ]),
        ],
      ),
    ]),
  ];
}

/// Every saved colour set: its name, style, whether it is in use, and its colour per piece.
List<pw.Widget> _colourSets(AppLocalizations t, RoomAnalysis a) {
  final names = {for (final f in a.detectedFurniture) f.id: f.className};
  pw.Widget one(ColourScheme set) {
    final inUse = set.id == a.colourSets.active;
    final chips = <pw.Widget>[
      for (final e in set.colours.entries)
        if (names[e.key] case final type?) _chip(e.value.toUpperCase(), '${t.furniture(type)} · ${e.value.toUpperCase()}'),
      for (final e in set.byType.entries) _chip(e.value.toUpperCase(), '${t.furniture(e.key)} · ${e.value.toUpperCase()}'),
      for (final e in set.styleColours.entries)
        _chip(e.value.toUpperCase(), '${t.furniture(e.key)} (${t.reportNewPiece}) · ${e.value.toUpperCase()}'),
    ];
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 8),
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: inUse ? _brown : _line, width: inUse ? 1.2 : 0.6),
        borderRadius: pw.BorderRadius.circular(6),
      ),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Row(children: [
          pw.Text(set.name, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(width: 6),
          pw.Text(t.styleName(set.style), style: const pw.TextStyle(color: _grey)),
          if (inUse) ...[
            pw.SizedBox(width: 6),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: pw.BoxDecoration(color: _brown, borderRadius: pw.BorderRadius.circular(3)),
              child: pw.Text(t.styleSchemeInUse, style: const pw.TextStyle(fontSize: 8, color: PdfColors.white)),
            ),
          ],
        ]),
        if (chips.isNotEmpty) ...[
          pw.SizedBox(height: 5),
          pw.Wrap(spacing: 6, runSpacing: 6, children: chips),
        ],
      ]),
    );
  }

  return [
    pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 6),
      child: pw.Text(t.reportSetsHint, style: const pw.TextStyle(color: _grey)),
    ),
    for (final set in a.colourSets.sets) one(set),
  ];
}

/// Every saved plan (A/B/C): its picture and the figures used to compare plans.
List<pw.Widget> _savedPlans(AppLocalizations t, RoomAnalysis a, LayoutPlan current, Map<int, Uint8List> images) {
  String sameKey(LayoutPlan p) => [
        for (final i in p.items) '${i.furnitureType}:${(i.xM * 100).round()}:${(i.yM * 100).round()}:${(i.widthM * 100).round()}'
      ].join('|');
  final currentKey = sameKey(current);
  return [
    for (final (i, saved) in a.savedPlans.indexed)
      () {
        final f = PlanFigures(saved.plan);
        return pw.Container(
          margin: const pw.EdgeInsets.only(bottom: 10),
          padding: const pw.EdgeInsets.all(8),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: _line), borderRadius: pw.BorderRadius.circular(6)),
          child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            if (images[i] case final png?) ...[
              pw.SizedBox(width: 200, height: 150, child: pw.Image(pw.MemoryImage(png), fit: pw.BoxFit.contain)),
              pw.SizedBox(width: 10),
            ],
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text(saved.name + (sameKey(saved.plan) == currentKey ? '  ${t.reportCurrentPlan}' : ''),
                    style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
                pw.Text(t.cmpSavedOn(_date(saved.savedAt, t.localeName)), style: const pw.TextStyle(color: _grey)),
                pw.SizedBox(height: 4),
                pw.Text(t.reportPlanFacts(f.score, f.problems, f.freePct.round(), f.pieces)),
                pw.Text(t.reportRoomSize(_m(saved.plan.roomLengthM, 2), _m(saved.plan.roomWidthM, 2)),
                    style: const pw.TextStyle(fontSize: 8, color: _grey)),
              ]),
            ),
          ]),
        );
      }(),
  ];
}

pw.Widget _product(AppLocalizations t, CompatibilityResult c, Uint8List? photo) {
  final score = c.compatibilityScorePct;
  final (colour, verdict, hint) = c.hasColourClash
      ? (_danger, t.compVerdictClash, t.compVerdictClashHint)
      : score >= 75
          ? (_good, t.compVerdictGood, t.compVerdictGoodHint)
          : (_warning, t.compVerdictOk, t.compVerdictOkHint);
  final colours = c.productColours.isNotEmpty
      ? [for (final p in c.productColours) (p.hexCode, '${p.proportionPct.round()}%', reasonText(t, p))]
      : [(c.productColour.hexCode, null, null)];
  return pw.Container(
    margin: const pw.EdgeInsets.only(bottom: 10),
    padding: const pw.EdgeInsets.all(10),
    decoration: pw.BoxDecoration(border: pw.Border.all(color: _line), borderRadius: pw.BorderRadius.circular(6)),
    child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      if (photo != null) ...[
        pw.SizedBox(width: 80, height: 80, child: pw.Image(pw.MemoryImage(photo), fit: pw.BoxFit.contain)),
        pw.SizedBox(width: 10),
      ],
      pw.Expanded(
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Row(children: [
            pw.Text('${score.round()}%', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: colour)),
            pw.SizedBox(width: 8),
            pw.Expanded(child: pw.Text(verdict, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: colour))),
          ]),
          pw.Text(hint, style: const pw.TextStyle(fontSize: 8, color: _grey)),
          pw.SizedBox(height: 6),
          pw.Wrap(spacing: 10, runSpacing: 6, children: [
            for (final (hex, caption, _) in colours) _swatch(hex, caption: caption, size: 26),
          ]),
          for (final why in {for (final (_, _, why) in colours) ?why})
            pw.Text('· $why', style: const pw.TextStyle(fontSize: 8)),
          if (c.roomEffect case final e?) ...[
            pw.SizedBox(height: 4),
            pw.Text(t.compRoomEffectHarmony(e.harmonyBefore.round().toString(), e.harmonyAfter.round().toString()),
                style: const pw.TextStyle(fontSize: 8)),
          ],
        ]),
      ),
    ]),
  );
}
