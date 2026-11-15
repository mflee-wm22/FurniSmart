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
  bool _showOriginal = false;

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
            children: [for (final hex in widget.colours) _swatch(hex)],
          ),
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
    final showResult = _result != null && !_showOriginal;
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
                  if (showResult)
                    Image.memory(
                      _result!,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    )
                  else
                    Image.network(widget.analysis.imageUrl, fit: BoxFit.cover),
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
        if (_result != null) ...[
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, label: Text(t.previewOriginal)),
              ButtonSegment(value: false, label: Text(t.previewResult)),
            ],
            selected: {_showOriginal},
            onSelectionChanged: (s) => setState(() => _showOriginal = s.first),
          ),
        ],
      ],
    );
  }

  Widget _swatch(String hex) {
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
            _showOriginal = false;
          });
          _render();
        },
        child: Container(
          width: 44,
          height: 44,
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
