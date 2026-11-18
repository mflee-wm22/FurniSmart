import 'package:flutter/material.dart';

import '../../../data/furniture_types.dart';
import '../../../data/models/room_analysis.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/feedback.dart';

/// "Measure the room from one piece": the user picks a piece in the photo and types its real width;
/// the server turns that into the room size. Returns (piece id, width in metres), or null.
Future<(String, double)?> showMeasureDialog(BuildContext context, RoomAnalysis analysis) {
  // Pieces with a definite width (not curtains, mirrors or rugs, whose edges are vague).
  const skip = {'curtain', 'mirror', 'rug', 'window'};
  final pieces = [
    for (final d in analysis.detectedFurniture)
      if (!skip.contains(d.className) && (detectableFurniture.contains(d.className) || d.className == 'door')) d,
  ];
  return showDialog<(String, double)>(
    context: context,
    builder: (_) => _MeasureDialog(analysis: analysis, pieces: pieces),
  );
}

class _MeasureDialog extends StatefulWidget {
  const _MeasureDialog({required this.analysis, required this.pieces});
  final RoomAnalysis analysis;
  final List<DetectedFurniture> pieces;

  @override
  State<_MeasureDialog> createState() => _MeasureDialogState();
}

class _MeasureDialogState extends State<_MeasureDialog> {
  final _cm = TextEditingController();
  late DetectedFurniture? _piece = widget.pieces.isEmpty ? null : widget.pieces.first;
  String? _error;

  @override
  void dispose() {
    _cm.dispose();
    super.dispose();
  }

  String _label(AppLocalizations t, DetectedFurniture d) {
    final centre = (d.bboxX + d.bboxWidth / 2) / widget.analysis.imageWidth;
    final side = centre < 1 / 3 ? 'left' : (centre > 2 / 3 ? 'right' : 'centre');
    return '${t.furniture(d.className)} · ${t.side(side)}';
  }

  void _apply(AppLocalizations t) {
    final cm = double.tryParse(_cm.text.trim().replaceAll(',', '.'));
    if (_piece == null || cm == null || cm < 20 || cm > 500) {
      setState(() => _error = t.recMeasureInvalid);
      return;
    }
    Navigator.pop(context, (_piece!.id, cm / 100));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return AlertDialog(
      title: Text(t.recMeasureTitle),
      content: widget.pieces.isEmpty
          ? Text(t.recMeasureNeedPieces)
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.recMeasureHint),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<DetectedFurniture>(
                    initialValue: _piece,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: t.recMeasurePiece),
                    items: [for (final d in widget.pieces) DropdownMenuItem(value: d, child: Text(_label(t, d)))],
                    onChanged: (d) => setState(() => _piece = d),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _cm,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: t.recMeasureWidth, suffixText: 'cm', errorText: _error),
                    onSubmitted: (_) => _apply(t),
                  ),
                ],
              ),
            ),
      actions: [
        if (widget.pieces.isNotEmpty)
          DialogActions(confirmLabel: t.recMeasureApply, onConfirm: () => _apply(t))
        else
          TextButton(onPressed: () => Navigator.pop(context), child: Text(t.actionCancel)),
      ],
    );
  }
}
