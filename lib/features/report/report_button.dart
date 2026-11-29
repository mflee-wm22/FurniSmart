import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

import '../../core/providers.dart';
import '../../data/models/piece_colours.dart';
import '../../data/models/style.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/feedback.dart';
import '../analysis/current_analysis_controller.dart';
import '../recommendations/layout/room_view_screen.dart';
import 'plan_image.dart';
import 'report_pdf.dart';

/// Makes the PDF report of the current room and opens the share sheet (save to Files, send by
/// WhatsApp or e-mail, print). Returns false if it could not be made.
///
/// The report has the plan in 3D (v1.28): [view3d] when the user shares from the 3D view (the
/// angle they turned to), else the picture the 3D view took of this exact plan when it was last
/// opened, else the server's picture of it.
Future<bool> shareRoomReport(BuildContext context, WidgetRef ref, {Uint8List? view3d}) async {
  final t = context.l10n;
  final current = ref.read(currentAnalysisProvider);
  if (current == null) return false;
  showSnack(context, t.reportBusy, info: true);
  final repo = ref.read(furniSmartRepositoryProvider);
  final id = current.analysis.id;
  final plan = current.recommendations?.layout;
  final styleKey = current.analysis.selectedStyle;

  Future<StyleRecommendation?> style() async {
    if (styleKey == null) return null;
    try {
      return await repo.styleRecommendation(id, styleKey);
    } catch (_) {
      return null; // the report still has the style's name and the colours of the plan
    }
  }

  Future<PieceColours?> pieceColours() async {
    if (plan == null) return null;
    try {
      return await repo.pieceColours(id);
    } catch (_) {
      return null; // the plan's own colours only
    }
  }

  Future<Uint8List?> picture() async {
    if (plan == null) return null;
    final shot = view3d ?? RoomViewScreen.shotFor(id, plan);
    if (shot != null) return shot;
    try {
      return await repo.roomView(id, plan, 'front');
    } catch (_) {
      return null; // left out
    }
  }

  try {
    final styleF = style(), pictureF = picture(), coloursF = pieceColours();
    final bytes = await makeRoomReport(current, t,
        view3d: await pictureF, style: await styleF, pieceColours: await coloursF);
    if (!context.mounted) return false;
    await Printing.sharePdf(bytes: bytes, filename: reportFileName(current.analysis.title));
    return true;
  } catch (_) {
    if (context.mounted) showSnack(context, t.reportFailed, error: true);
    return false;
  }
}

/// App-bar action: share the PDF report of the current room (see [shareRoomReport]).
class ReportButton extends ConsumerStatefulWidget {
  const ReportButton({super.key});

  @override
  ConsumerState<ReportButton> createState() => _ReportButtonState();
}

class _ReportButtonState extends ConsumerState<ReportButton> {
  bool _busy = false;

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      await shareRoomReport(context, ref);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(currentAnalysisProvider);
    if (current == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: context.l10n.reportButton,
      onPressed: _busy ? null : _export,
      icon: _busy
          ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.share_outlined),
    );
  }
}

/// "FurniSmart-Living room.pdf": the room title without characters file systems refuse.
String reportFileName(String title) {
  final safe = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final short = safe.length > 60 ? safe.substring(0, 60).trim() : safe;
  return short.isEmpty ? 'FurniSmart.pdf' : 'FurniSmart-$short.pdf';
}

/// Downloads the pictures, draws the plan and builds the PDF.
Future<Uint8List> makeRoomReport(CurrentAnalysis current, AppLocalizations t,
    {Uint8List? view3d, StyleRecommendation? style, PieceColours? pieceColours}) async {
  final recs = current.recommendations;
  final dio = Dio(BaseOptions(responseType: ResponseType.bytes, receiveTimeout: const Duration(seconds: 30)));
  Future<Uint8List?> fetch(String url) async {
    try {
      final r = await dio.get<List<int>>(url);
      return r.data == null ? null : Uint8List.fromList(r.data!);
    } on DioException {
      return null; // a missing picture is left out, the rest of the report still works
    }
  }

  final colours = recs == null
      ? const <String>[]
      : ([...recs.colourRecommendations]..sort((a, b) => b.harmonyScore.compareTo(a.harmonyScore)))
          .map((r) => r.recommendedHex)
          .toSet()
          .toList();
  final photoF = fetch(current.analysis.imageUrl);
  final productF = Future.wait([for (final c in current.checks) fetch(c.productImageUrl)]);
  final walls = current.analysis.extraPhotos;
  final wallF = Future.wait([for (final w in walls) fetch(w.imageUrl)]);
  final fontsF = _loadFonts(t, current);
  final colourOf = pieceColours?.of;
  final plan = recs?.layout == null
      ? null
      : await renderPlanPng(recs!.layout!, label: t.furniture, colours: colours, colourOf: colourOf);
  final saved = current.analysis.savedPlans;
  final savedImages = <int, Uint8List>{
    if (recs != null)
      for (var i = 0; i < saved.length; i++)
        i: await renderPlanPng(saved[i].plan, label: t.furniture, colours: colours, colourOf: colourOf, maxWidthPx: 600),
  };
  final products = await productF;
  final wallBytes = await wallF;

  return buildReportPdf(
    ReportData(
      analysis: current.analysis,
      recommendations: recs,
      checks: current.checks,
      madeAt: DateTime.now(),
      photo: await photoF,
      plan: plan,
      productPhotos: {
        for (var i = 0; i < current.checks.length; i++)
          if (products[i] != null) current.checks[i].id: products[i]!,
      },
      wallPhotos: {
        for (var i = 0; i < walls.length; i++)
          if (wallBytes[i] != null) walls[i].wall: wallBytes[i]!,
      },
      view3d: view3d,
      style: style,
      pieceColours: pieceColours,
      savedPlanImages: savedImages,
    ),
    t,
    fonts: await fontsF,
  );
}

final _cjk = RegExp(r'[　-鿿豈-﫿]');

/// Noto Sans for Latin letters, plus Noto Sans TC/SC when the report has Chinese in it
/// (the app is in Chinese, or the user gave the room a Chinese name). Fonts are downloaded
/// once from Google Fonts and kept on the phone.
Future<ReportFonts> _loadFonts(AppLocalizations t, CurrentAnalysis current) async {
  final dir = Directory('${(await getApplicationSupportDirectory()).path}/report_fonts');
  PdfBaseCache.defaultCache = _DiskCache(dir);
  final needsCjk = t.localeName.startsWith('zh') || _cjk.hasMatch(current.analysis.title);
  final base = PdfGoogleFonts.notoSansRegular();
  final bold = PdfGoogleFonts.notoSansBold();
  // Simplified Chinese only when the app is in Simplified Chinese; otherwise Traditional.
  final cjk = !needsCjk
      ? null
      : (t.localeName == 'zh' ? PdfGoogleFonts.notoSansSCRegular() : PdfGoogleFonts.notoSansTCRegular());
  return ReportFonts(base: await base, bold: await bold, fallback: [if (cjk != null) await cjk]);
}

/// Keeps downloaded fonts in the app's own folder, so the 7-10 MB Chinese font is fetched only once.
class _DiskCache extends PdfBaseCache {
  _DiskCache(this.dir);
  final Directory dir;

  File _file(String key) => File('${dir.path}/${key.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_')}');

  @override
  Future<void> add(String key, Uint8List bytes) async {
    await dir.create(recursive: true);
    await _file(key).writeAsBytes(bytes, flush: true);
  }

  @override
  Future<Uint8List?> get(String key) async {
    final f = _file(key);
    return await f.exists() ? f.readAsBytes() : null;
  }

  @override
  Future<bool> contains(String key) => _file(key).exists();

  @override
  Future<void> remove(String key) async {
    final f = _file(key);
    if (await f.exists()) await f.delete();
  }

  @override
  Future<void> clear() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
