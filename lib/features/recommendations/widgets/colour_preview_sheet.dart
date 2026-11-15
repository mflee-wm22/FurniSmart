import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../../core/utils/colour_utils.dart';
import '../../../data/models/room_analysis.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/photo_viewer.dart';

/// Opens the colour preview. [initialHex] preselects a colour (e.g. the one the
/// user tapped); [initialFurnitureType] preselects the matching item if present.
Future<void> showColourPreview(
  BuildContext context, {
  required RoomAnalysis analysis,
  required List<String> colours,
  String? initialHex,
  String? initialFurnitureType,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => ColourPreviewSheet(
      analysis: analysis,
      colours: colours,
      initialHex: initialHex,
      initialFurnitureType: initialFurnitureType,
    ),
  );
}

/// "Furniture recolour preview": pick an item from the photo and a colour;
/// the backend repaints that item on the user's own photo.
class ColourPreviewSheet extends ConsumerStatefulWidget {
  const ColourPreviewSheet({
    super.key,
    required this.analysis,
    required this.colours,
    this.initialHex,
    this.initialFurnitureType,
  });

  final RoomAnalysis analysis;
  final List<String> colours;
  final String? initialHex;
  final String? initialFurnitureType;

  @override
  ConsumerState<ColourPreviewSheet> createState() => _ColourPreviewSheetState();
}

class _ColourPreviewSheetState extends ConsumerState<ColourPreviewSheet> {
  late final List<DetectedFurniture> _items = _recolourable(
    widget.analysis.detectedFurniture,
  );
  DetectedFurniture? _item;
  String? _hex;
  Uint8List? _result;
  String? _error;
  bool _busy = false;

  /// Where the before/after divider is: 0 = all "after", 1 = all "before".
  double _split = 0;

  /// Colours the user picked with the custom picker, shown with the others.
  final _custom = <String>[];

  /// Common furniture colours and materials, offered next to the recommended ones.
  static const _common = [
    '#F4F2EE', '#EDE3D1', '#D8C3A5', '#C9C9C7', '#A39E93', '#3C3C3C', '#1E1E1E', '#B58A5B',
    '#5D4030', '#22324F', '#6B6E3E', '#9CAF88', '#B5603F', '#C99A2E', '#D9A9A0', '#2F6B4F',
  ];

  // Cache so switching back and forth between colours does not hit the server again.
  final _cache = <String, Uint8List>{};

  @override
  void initState() {
    super.initState();
    if (_items.isNotEmpty) {
      _item = _items.firstWhere(
        (i) => i.className == widget.initialFurnitureType,
        orElse: () => _items.first,
      );
    }
    _hex =
        widget.initialHex ??
        (widget.colours.isEmpty ? null : widget.colours.first);
    if (_item != null && _hex != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _render());
    }
  }

  /// Largest items first; at most 8 so the chip row stays usable.
  static List<DetectedFurniture> _recolourable(List<DetectedFurniture> all) {
    final list = all.where((f) => f.recolorable).toList()
      ..sort(
        (a, b) =>
            (b.bboxWidth * b.bboxHeight).compareTo(a.bboxWidth * a.bboxHeight),
      );
    return list.take(8).toList();
  }

  Future<void> _render() async {
    final item = _item, hex = _hex;
    if (item == null || hex == null) return;
    final key = '${item.id}|$hex';
    final cached = _cache[key];
    if (cached != null) {
      setState(() {
        _result = cached;
        _error = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await ref
          .read(furniSmartRepositoryProvider)
          .recolourPreview(widget.analysis.id, furnitureId: item.id, hex: hex);
      _cache[key] = bytes;
      // Ignore a late answer if the user already picked something else.
      if (mounted && _item == item && _hex == hex) {
        setState(() => _result = bytes);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      final t = context.l10n;
      setState(
        () => _error = e.code == ApiErrorCode.productNotDetected
            ? t.errPreviewFailed
            : t.apiError(e),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);

    if (_items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(32),
        child: Text(t.previewNoItems, textAlign: TextAlign.center),
      );
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text(t.previewTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          _imageArea(t),
          const SizedBox(height: 16),
          Text(t.previewChooseItem, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final (i, f) in _items.indexed)
                ChoiceChip(
                  label: Text(_chipLabel(t, f, i)),
                  selected: _item == f,
                  onSelected: (_) {
                    setState(() => _item = f);
                    _render();
                  },
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(t.previewChooseColour, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final hex in [...widget.colours, ..._custom]) _swatch(hex),
              _customButton(t),
            ],
          ),
          const SizedBox(height: 16),
          Text(t.previewMoreColours, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [for (final hex in _common) _swatch(hex, size: 36)],
          ),
          const SizedBox(height: 12),
          Text(t.previewTip, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }

  /// "sofa", "chair 2", ... so several items of one type can be told apart.
  String _chipLabel(AppLocalizations t, DetectedFurniture f, int index) {
    final name = t.furniture(f.className);
    final same = _items.where((x) => x.className == f.className).toList();
    return same.length > 1 ? '$name ${same.indexOf(f) + 1}' : name;
  }

  Widget _imageArea(AppLocalizations t) {
    final aspect = widget.analysis.imageWidth / widget.analysis.imageHeight;
    final showResult = _result != null;
    return Column(
      children: [
        TapToZoom(
          onOpen: () => showPhotoViewer(
            context,
            title: widget.analysis.title,
            builder: (_, _) => showResult
                ? Image.memory(_result!, fit: BoxFit.contain)
                : Image.network(widget.analysis.imageUrl, fit: BoxFit.contain),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: aspect,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.network(widget.analysis.imageUrl, fit: BoxFit.cover),
                  if (showResult)
                    // "After" covers the photo right of the divider; "before" shows on its left.
                    ClipRect(
                      clipper: _RightOf(_split),
                      child: Image.memory(_result!, fit: BoxFit.cover, gaplessPlayback: true),
                    ),
                  if (showResult && _split > 0)
                    Align(
                      alignment: Alignment(_split * 2 - 1, 0),
                      child: Container(width: 2, color: Colors.white),
                    ),
                  if (_busy)
                    ColoredBox(
                      color: Colors.black38,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(
                              color: Colors.white,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              t.previewBusy,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_result != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              Text(t.previewAfter, style: Theme.of(context).textTheme.labelSmall),
              Expanded(
                child: Slider(
                  value: _split,
                  semanticFormatterCallback: (_) => t.previewCompare,
                  onChanged: (v) => setState(() => _split = v),
                ),
              ),
              Text(t.previewBefore, style: Theme.of(context).textTheme.labelSmall),
            ]),
          ),
      ],
    );
  }

  Widget _customButton(AppLocalizations t) {
    return Tooltip(
      message: t.previewCustom,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () async {
          final hex = await showCustomColourPicker(context, initial: _hex);
          if (hex == null || !mounted) return;
          setState(() {
            if (!widget.colours.contains(hex) && !_custom.contains(hex)) _custom.add(hex);
            _hex = hex;
            _split = 0;
          });
          _render();
        },
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            gradient: const SweepGradient(colors: [
              Colors.red, Colors.yellow, Colors.green, Colors.cyan, Colors.blue, Colors.purple, Colors.red,
            ]),
          ),
          child: const Icon(Icons.add, color: Colors.white),
        ),
      ),
    );
  }

  Widget _swatch(String hex, {double size = 44}) {
    final selected = _hex == hex;
    final colour = colorFromHex(hex);
    return Semantics(
      button: true,
      selected: selected,
      label: hex,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () {
          setState(() {
            _hex = hex;
            _split = 0;
          });
          _render();
        },
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: colour,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.outlineVariant,
              width: selected ? 3 : 1,
            ),
          ),
          child: selected ? Icon(Icons.check, color: onColour(colour)) : null,
        ),
      ),
    );
  }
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

/// Any colour: hue, strength and brightness sliders with a live preview. Returns "#RRGGBB".
Future<String?> showCustomColourPicker(BuildContext context, {String? initial}) {
  var hsv = HSVColor.fromColor(initial == null ? const Color(0xFF8A9A7B) : colorFromHex(initial));
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
      final t = ctx.l10n;
      final colour = hsv.toColor();
      Widget slider(String label, double value, double max, ValueChanged<double> onChanged) => Row(children: [
            SizedBox(width: 88, child: Text(label)),
            Expanded(child: Slider(value: value, max: max, onChanged: (v) => setSheet(() => onChanged(v)))),
          ]);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(t.previewCustom, style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 12),
            Container(
              height: 56,
              decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(12)),
              alignment: Alignment.center,
              child: Text(hexFromColor(colour), style: TextStyle(color: onColour(colour))),
            ),
            slider(t.previewHue, hsv.hue, 360, (v) => hsv = hsv.withHue(v)),
            slider(t.previewSaturation, hsv.saturation, 1, (v) => hsv = hsv.withSaturation(v)),
            slider(t.previewBrightness, hsv.value, 1, (v) => hsv = hsv.withValue(v)),
            FilledButton(onPressed: () => Navigator.pop(ctx, hexFromColor(colour)), child: Text(t.previewUse)),
          ]),
        ),
      );
    }),
  );
}
