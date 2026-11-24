import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/utils/colour_utils.dart';
import '../../../data/models/recommendations.dart';
import '../../../data/models/room_analysis.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/photo_viewer.dart';
import '../../analysis/current_analysis_controller.dart';
import 'colour_preview_sheet.dart';

/// "Your room in this style": as soon as a style is chosen, the furniture in the user's photo is
/// repainted in that style's colours (its first pick for each type). The user can change any
/// piece (the colour sheet, limited to the style's picks), go back to their own colours, and save
/// the set into the plan: the 2D plan and the photo view then use the same colours, and the set is
/// still there the next time the room is opened.
class StylePhotoCard extends ConsumerStatefulWidget {
  const StylePhotoCard({
    super.key,
    required this.analysis,
    required this.styleKey,
    required this.styleName,
    required this.palette,
    required this.picksByType,
  });

  final RoomAnalysis analysis;
  final String styleKey;
  final String styleName;
  final List<String> palette;

  /// The style's colours per furniture type, best first (e.g. sofa -> its 2 colours).
  final Map<String, List<String>> picksByType;

  @override
  ConsumerState<StylePhotoCard> createState() => _StylePhotoCardState();
}

class _StylePhotoCardState extends ConsumerState<StylePhotoCard> {
  late List<DetectedFurniture> _items = recolourableItems(widget.analysis.detectedFurniture);

  /// Furniture id -> its colour in this set (#RRGGBB). Empty = the photo's own colours.
  Map<String, String> _chosen = {};
  Uint8List? _image;
  String? _error;
  bool _busy = false;
  bool _saving = false;
  double _split = 0;
  final _cache = <String, Uint8List>{};

  @override
  void initState() {
    super.initState();
    _chosen = _startingColours();
    WidgetsBinding.instance.addPostFrameCallback((_) => _render());
  }

  @override
  void didUpdateWidget(StylePhotoCard old) {
    super.didUpdateWidget(old);
    if (old.styleKey != widget.styleKey || old.analysis.id != widget.analysis.id) {
      _items = recolourableItems(widget.analysis.detectedFurniture);
      _chosen = _startingColours();
      _split = 0;
      _render();
    }
  }

  LayoutPlan? get _plan => ref.read(currentAnalysisProvider)?.recommendations?.layout;

  /// Which style the colours saved in the plan came from (kept on the phone, per room).
  String get _savedStyleKey => 'style.saved.${widget.analysis.id}';

  /// The style saved from this card while it is open (also kept on the phone, below).
  String? _justSaved;

  String? _savedStyle() {
    try {
      return ref.read(sharedPreferencesProvider).getString(_savedStyleKey) ?? _justSaved;
    } catch (_) {
      return _justSaved;                          // no preferences (tests)
    }
  }

  /// The colours saved in the plan for this style if there are any, else the style's own.
  Map<String, String> _startingColours() {
    final saved = _savedColours();
    if (saved.isNotEmpty && _savedStyle() == widget.styleKey) return saved;
    return {
      for (final i in _items)
        if (widget.picksByType[i.className]?.isNotEmpty ?? false) i.id: widget.picksByType[i.className]!.first,
    };
  }

  /// Colours the plan already gives the pieces of this photo.
  Map<String, String> _savedColours() {
    final plan = _plan;
    if (plan == null) return {};
    final ids = {for (final i in _items) i.id};
    return {
      for (final p in plan.items)
        if (p.photoId != null && ids.contains(p.photoId) && p.colourHex != null) p.photoId!: p.colourHex!,
    };
  }

  bool get _isSaved {
    if (_savedStyle() != widget.styleKey && _chosen.isNotEmpty) return false;
    final saved = _savedColours();
    return saved.length == _chosen.length && _chosen.entries.every((e) => saved[e.key] == e.value);
  }

  Future<void> _render() async {
    final wanted = Map.of(_chosen);
    if (wanted.isEmpty) {
      setState(() {
        _image = null;
        _error = null;
      });
      return;
    }
    final key = (wanted.entries.map((e) => '${e.key}|${e.value}').toList()..sort()).join(',');
    final cached = _cache[key];
    if (cached != null) {
      setState(() => _image = cached);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await ref.read(furniSmartRepositoryProvider).recolourPreview(widget.analysis.id, wanted);
      _cache[key] = bytes;
      if (mounted && _same(wanted, _chosen)) setState(() => _image = bytes);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = context.l10n.apiError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static bool _same(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  void _adjust({String? furnitureType}) {
    showColourPreview(
      context,
      analysis: widget.analysis,
      colours: widget.palette,
      picksByType: widget.picksByType,
      styleName: widget.styleName,
      initialFurnitureType: furnitureType,
      initialChoices: _chosen,
      onChanged: (m) {
        if (!mounted || _same(m, _chosen)) return;
        setState(() {
          _chosen = m;
          _split = 0;
        });
        _render();
      },
    );
  }

  void _keepOwn() {
    setState(() {
      _chosen = {};
      _split = 0;
    });
    _render();
  }

  void _useStyle() {
    setState(() {
      _chosen = {
        for (final i in _items)
          if (widget.picksByType[i.className]?.isNotEmpty ?? false) i.id: widget.picksByType[i.className]!.first,
      };
      _split = 0;
    });
    _render();
  }

  /// Puts this set into the plan: the photo's pieces get their colour (or lose it, if kept as in
  /// the photo), new pieces get the style's colour for their type.
  Future<void> _save() async {
    final plan = _plan;
    if (plan == null) return;
    final t = context.l10n;
    final byType = <String, String>{};
    for (final i in _items) {
      final hex = _chosen[i.id];
      if (hex != null) byType.putIfAbsent(i.className, () => hex);
    }
    final ids = {for (final i in _items) i.id};
    final items = [
      for (final p in plan.items)
        if (p.photoId != null && ids.contains(p.photoId))
          p.withColour(_chosen[p.photoId])
        else if (p.photoId == null && !p.suggested && byType.containsKey(p.furnitureType))
          p.withColour(byType[p.furnitureType])                       // plans from before v1.20
        else if (p.suggested && (widget.picksByType[p.furnitureType]?.isNotEmpty ?? false))
          p.withColour(widget.picksByType[p.furnitureType]!.first)
        else
          p,
    ];
    setState(() => _saving = true);
    try {
      final notifier = ref.read(currentAnalysisProvider.notifier);
      if (widget.analysis.selectedStyle != widget.styleKey) await notifier.chooseStyle(widget.styleKey);
      await notifier.saveLayout(plan.withItems(items));
      _justSaved = widget.styleKey;
      try {
        await ref.read(sharedPreferencesProvider).setString(_savedStyleKey, widget.styleKey);
      } catch (_) {
        // No preferences (tests).
      }
      if (mounted) showSnack(context, t.stylePhotoSaved);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    if (_items.isEmpty) return const SizedBox.shrink();
    // Rebuild when the plan changes (saved here or in the 2D editor).
    final hasPlan = ref.watch(currentAnalysisProvider.select((c) => c?.recommendations?.layout != null));
    final image = _image;
    final aspect = widget.analysis.imageWidth / widget.analysis.imageHeight;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.format_paint_outlined, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(t.stylePhotoTitle(widget.styleName), style: theme.textTheme.titleMedium)),
          ]),
          const SizedBox(height: 4),
          Text(t.stylePhotoHint, style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
          TapToZoom(
            onOpen: () => showPhotoViewer(context,
                title: t.stylePhotoTitle(widget.styleName),
                builder: (_, _) => image != null
                    ? Image.memory(image, fit: BoxFit.contain)
                    : Image.network(widget.analysis.imageUrl, fit: BoxFit.contain)),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: AspectRatio(
                aspectRatio: aspect,
                child: Stack(fit: StackFit.expand, children: [
                  Image.network(widget.analysis.imageUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => ColoredBox(color: theme.colorScheme.surfaceContainerHighest)),
                  if (image != null && _chosen.isNotEmpty)
                    ClipRect(
                      clipper: _RightOf(_split),
                      child: Image.memory(image, fit: BoxFit.cover, gaplessPlayback: true),
                    ),
                  if (image != null && _chosen.isNotEmpty && _split > 0)
                    Align(alignment: Alignment(_split * 2 - 1, 0), child: Container(width: 2, color: Colors.white)),
                  if (_busy)
                    ColoredBox(
                      color: Colors.black38,
                      child: Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const CircularProgressIndicator(color: Colors.white),
                          const SizedBox(height: 8),
                          Text(t.previewBusy, style: const TextStyle(color: Colors.white)),
                        ]),
                      ),
                    ),
                ]),
              ),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ),
          if (image != null && _chosen.isNotEmpty)
            Row(children: [
              Text(t.previewAfter, style: theme.textTheme.labelSmall),
              Expanded(
                child: Slider(
                  value: _split,
                  semanticFormatterCallback: (_) => t.previewCompare,
                  onChanged: (v) => setState(() => _split = v),
                ),
              ),
              Text(t.previewBefore, style: theme.textTheme.labelSmall),
            ]),
          const SizedBox(height: 4),
          // Every piece with its colour in this set; tap one to change it.
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final i in _items)
              ActionChip(
                avatar: _dot(theme, _chosen[i.id]),
                label: Text(t.furniture(i.className)),
                onPressed: () => _adjust(furnitureType: i.className),
              ),
          ]),
          if (_chosen.isEmpty) ...[
            const SizedBox(height: 4),
            Text(t.stylePhotoOwn, style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _adjust(),
                icon: const Icon(Icons.palette_outlined),
                label: Text(t.stylePhotoAdjust),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _chosen.isEmpty
                  ? OutlinedButton.icon(
                      onPressed: _useStyle,
                      icon: const Icon(Icons.auto_awesome),
                      label: Text(t.stylePhotoUseStyle),
                    )
                  : OutlinedButton.icon(
                      onPressed: _keepOwn,
                      icon: const Icon(Icons.format_color_reset_outlined),
                      label: Text(t.stylePhotoKeepOwn),
                    ),
            ),
          ]),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: !hasPlan || _saving || _isSaved ? null : _save,
            icon: Icon(_isSaved ? Icons.check : Icons.save_outlined),
            label: Text(_isSaved ? t.stylePhotoIsSaved : t.stylePhotoSave),
          ),
          const SizedBox(height: 4),
          Text(hasPlan ? t.stylePhotoSaveHint : t.stylePhotoNoPlan,
              textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
        ]),
      ),
    );
  }

  Widget _dot(ThemeData theme, String? hex) => Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          color: hex == null ? theme.colorScheme.surface : colorFromHex(hex),
          shape: BoxShape.circle,
          border: Border.all(color: theme.colorScheme.outline),
        ),
        child: hex == null ? Icon(Icons.format_color_reset_outlined, size: 12, color: theme.colorScheme.outline) : null,
      );
}

/// Clips to the part right of [fraction] of the width.
class _RightOf extends CustomClipper<Rect> {
  const _RightOf(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(size.width * fraction, 0, size.width, size.height);

  @override
  bool shouldReclip(_RightOf oldClipper) => oldClipper.fraction != fraction;
}
