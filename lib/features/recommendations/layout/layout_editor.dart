import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/recommendations.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/feedback.dart';
import 'layout_check_text.dart';
import 'layout_checker.dart';
import 'piece_catalog.dart';
import 'piece_gesture.dart';
import 'plan_pieces.dart';

enum _SaveState { idle, saving, saved, failed }

/// Drag-and-drop 2D plan with live advice.
///
/// * Drag a piece to move it (snaps to a 5 cm grid and magnets to walls).
/// * Tap a piece to rotate or remove it; "Add a piece" puts a new one in a free spot.
/// * After every change the layout is judged again ([checkLayout]) and shown as a
///   fit score plus a checklist, so the user knows whether a position works.
/// * Changes are saved automatically a moment after the last edit.
class LayoutEditor extends StatefulWidget {
  const LayoutEditor({
    super.key,
    required this.plan,
    required this.edited,
    required this.onSave,
    required this.onReset,
  });

  final LayoutPlan plan;

  /// True if the stored layout was already changed by the user.
  final bool edited;

  /// Persist the whole plan. Should throw [ApiException] on failure.
  final Future<void> Function(LayoutPlan plan) onSave;

  /// Replace the layout with a freshly generated suggestion.
  final Future<void> Function() onReset;

  @override
  State<LayoutEditor> createState() => _LayoutEditorState();
}

class _LayoutEditorState extends State<LayoutEditor> with AutomaticKeepAliveClientMixin {
  static const _grid = 0.05;
  static const _wallMagnet = 0.12;
  static const _autosaveDelay = Duration(milliseconds: 1200);
  static const _minTouch = 44.0;
  static const _maxPieces = 40;
  static const _dragThreshold = 6.0; // logical px before a touch counts as a drag

  late List<LayoutItem> _items = List.of(widget.plan.items);
  final _undo = <List<LayoutItem>>[];
  late LayoutReport _report = checkLayout(widget.plan);
  late bool _edited = widget.edited;
  int? _selected;
  bool _dirty = false;
  int _revision = 0;
  Timer? _timer;
  _SaveState _saveState = _SaveState.idle;
  Offset? _dragRaw; // un-snapped position (metres) of the piece being dragged
  Offset _travel = Offset.zero; // finger movement since touching, until it becomes a drag
  bool _dragging = false;

  @override
  bool get wantKeepAlive => true;

  LayoutPlan get _plan => widget.plan.withItems(_items);
  double get _length => widget.plan.roomLengthM;
  double get _width => widget.plan.roomWidthM;

  @override
  void didUpdateWidget(LayoutEditor old) {
    super.didUpdateWidget(old);
    // A new plan from outside (regenerated recommendations) replaces ours,
    // unless the user has unsaved changes in flight.
    if (!identical(old.plan, widget.plan) && !_dirty && _saveState != _SaveState.saving) {
      _items = List.of(widget.plan.items);
      _undo.clear();
      _selected = null;
      _edited = widget.edited;
      _report = checkLayout(widget.plan);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_dirty) {
      // Leaving with an unsaved change: send it now, nobody is left to show an error to.
      unawaited(widget.onSave(_plan).catchError((_) {}));
    }
    super.dispose();
  }

  // --- changes ------------------------------------------------------------

  void _pushUndo() {
    _undo.add(List.of(_items));
    if (_undo.length > 50) _undo.removeAt(0);
  }

  void _commit(List<LayoutItem> items, {bool pushUndo = true}) {
    if (pushUndo) _pushUndo();
    setState(() {
      _items = items;
      _report = checkLayout(_plan);
      _dirty = true;
      _revision++;
      _saveState = _SaveState.idle;
    });
    _timer?.cancel();
    _timer = Timer(_autosaveDelay, _saveNow);
  }

  Future<void> _saveNow() async {
    if (!_dirty || !mounted) return;
    final startedAt = _revision;
    setState(() => _saveState = _SaveState.saving);
    try {
      await widget.onSave(_plan);
      if (!mounted) return;
      setState(() {
        if (_revision == startedAt) _dirty = false;
        _edited = true;
        _saveState = _dirty ? _SaveState.idle : _SaveState.saved;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _saveState = _SaveState.failed);
      showSnack(context, context.l10n.apiError(e), error: true);
    }
  }

  // --- dragging -----------------------------------------------------------

  /// A finger landed on piece [i]: select it. It only becomes a drag after a few pixels of movement,
  /// so a plain tap changes nothing.
  void _touch(int i) {
    setState(() => _selected = i);
    _travel = Offset.zero;
    _dragging = false;
    _dragRaw = null;
  }

  void _move(int i, Offset deltaPx, double pxPerMetre) {
    if (!_dragging) {
      _travel += deltaPx;
      if (_travel.distance < _dragThreshold) return;
      _dragging = true;
      _pushUndo();
      _dragRaw = Offset(_items[i].xM, _items[i].yM) + _travel / pxPerMetre;
    } else {
      _dragRaw = _dragRaw! + deltaPx / pxPerMetre;
    }
    final raw = _dragRaw!;
    final item = _items[i];
    final moved = item.copyWith(xM: _snapAxis(raw.dx, item.widthM, _length), yM: _snapAxis(raw.dy, item.depthM, _width));
    final next = List.of(_items)..[i] = moved;
    setState(() {
      _items = next;
      _report = checkLayout(_plan);
      _dirty = true;
      _revision++;
    });
  }

  void _release() {
    if (!_dragging) return;
    _dragging = false;
    _dragRaw = null;
    _timer?.cancel();
    _timer = Timer(_autosaveDelay, _saveNow);
    setState(() => _saveState = _SaveState.idle);
  }

  /// Grid snap, then a magnet to the nearest wall, then keep the piece inside the room.
  double _snapAxis(double value, double size, double room) {
    var v = (value / _grid).round() * _grid;
    if (v < _wallMagnet) v = 0;
    if (room - (v + size) < _wallMagnet) v = room - size;
    return math.max(0, math.min(v, room - size));
  }

  // --- actions ----------------------------------------------------------------

  void _rotate(int i) {
    final item = _items[i];
    final cx = item.xM + item.widthM / 2, cy = item.yM + item.depthM / 2;
    final w = item.depthM, d = item.widthM;
    if (w > _length || d > _width) return; // would not fit in the room that way
    final rotated = item.copyWith(
      widthM: w,
      depthM: d,
      xM: math.max(0, math.min(cx - w / 2, _length - w)),
      yM: math.max(0, math.min(cy - d / 2, _width - d)),
    );
    _commit(List.of(_items)..[i] = rotated);
  }

  void _remove(int i) {
    setState(() => _selected = null);
    _commit(List.of(_items)..removeAt(i));
  }

  void _mirror() {
    _commit([for (final it in _items) it.copyWith(xM: math.max(0, _length - it.xM - it.widthM))]);
    setState(() => _selected = null);
  }

  void _undoLast() {
    if (_undo.isEmpty) return;
    final previous = _undo.removeLast();
    setState(() => _selected = null);
    _commit(previous, pushUndo: false);
  }

  Future<void> _add() async {
    final t = context.l10n;
    if (_items.length >= _maxPieces) return;
    final type = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(t.layoutAddTitle, style: Theme.of(ctx).textTheme.titleMedium),
            ),
            for (final entry in pieceCatalog.entries)
              ListTile(
                title: Text(t.furniture(entry.key)),
                subtitle: Text('${entry.value.$1.toStringAsFixed(2)} × ${entry.value.$2.toStringAsFixed(2)} m'),
                onTap: () => Navigator.pop(ctx, entry.key),
              ),
          ],
        ),
      ),
    );
    if (type == null || !mounted) return;
    final (w, d) = pieceCatalog[type]!;
    if (w > _length || d > _width) return;
    final spot = _freeSpot(w, d, isRug: type == 'rug');
    _commit([..._items, LayoutItem(furnitureType: type, xM: spot.dx, yM: spot.dy, widthM: w, depthM: d, suggested: true)]);
    setState(() => _selected = _items.length - 1);
  }

  /// First position, nearest the room centre, where the new piece touches no other piece.
  Offset _freeSpot(double w, double d, {required bool isRug}) {
    final centre = Offset((_length - w) / 2, (_width - d) / 2);
    if (isRug) return centre;
    Offset best = centre;
    var bestDistance = double.infinity;
    var found = false;
    for (var x = 0.0; x <= _length - w + 1e-6; x += 0.25) {
      for (var y = 0.0; y <= _width - d + 1e-6; y += 0.25) {
        final free = _items.every((o) =>
            o.furnitureType == 'rug' ||
            x + w <= o.xM || o.xM + o.widthM <= x || y + d <= o.yM || o.yM + o.depthM <= y);
        if (!free) continue;
        final dist = (Offset(x, y) - centre).distance;
        if (dist < bestDistance) {
          best = Offset(x, y);
          bestDistance = dist;
          found = true;
        }
      }
    }
    return found ? best : centre;
  }

  Future<void> _reset() async {
    final t = context.l10n;
    final ok = await confirmDialog(context,
        title: t.layoutResetTitle, message: t.layoutResetMessage, confirmLabel: t.layoutReset);
    if (!ok) return;
    _timer?.cancel();
    _dirty = false;
    try {
      await widget.onReset();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
    }
  }

  // --- build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    super.build(context); // keeps the editor alive in the TabBarView
    final t = context.l10n;
    final selected = _selected != null && _selected! < _items.length ? _selected : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t.layoutEditHint, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        _toolbar(t, selected),
        const SizedBox(height: 8),
        Text(t.layoutBackWall, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 4),
        _canvas(),
        const SizedBox(height: 4),
        Text(t.layoutCamera, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 8),
        const PlanLegend(),
        const SizedBox(height: 4),
        _statusLine(t),
        const SizedBox(height: 12),
        _Advice(report: _report, selected: selected, onSelect: (i) => setState(() => _selected = i), items: _items),
      ],
    );
  }

  Widget _toolbar(AppLocalizations t, int? selected) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        _ToolButton(icon: Icons.undo, label: t.layoutUndo, onPressed: _undo.isEmpty ? null : _undoLast),
        _ToolButton(icon: Icons.flip, label: t.layoutMirror, onPressed: _items.isEmpty ? null : _mirror),
        _ToolButton(icon: Icons.add, label: t.layoutAddPiece, onPressed: _items.length >= _maxPieces ? null : _add),
        if (selected != null) ...[
          _ToolButton(icon: Icons.rotate_90_degrees_cw, label: t.layoutRotate, onPressed: () => _rotate(selected)),
          _ToolButton(
              icon: Icons.delete_outline,
              label: t.layoutRemove,
              onPressed: () => _remove(selected),
              colour: Theme.of(context).colorScheme.error),
        ],
        if (_edited) _ToolButton(icon: Icons.auto_fix_high, label: t.layoutReset, onPressed: _reset),
      ],
    );
  }

  Widget _canvas() {
    final scheme = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: _length / _width,
      child: LayoutBuilder(builder: (context, c) {
        final scale = c.maxWidth / _length; // pixels per metre
        return Container(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            border: Border(
              top: BorderSide(color: scheme.onSurface, width: 4), // the wall seen in the photo
              left: BorderSide(color: scheme.outline, width: 2),
              right: BorderSide(color: scheme.outline, width: 2),
              bottom: BorderSide(color: scheme.outline, width: 2),
            ),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => setState(() => _selected = null)),
              ),
              for (final i in _paintOrder()) _piece(i, scale),
            ],
          ),
        );
      }),
    );
  }

  /// Rugs first (they lie under other pieces), the selected piece last (on top).
  List<int> _paintOrder() {
    final order = List.generate(_items.length, (i) => i);
    order.sort((a, b) {
      int rank(int i) => _items[i].furnitureType == 'rug' ? 0 : (i == _selected ? 2 : 1);
      return rank(a).compareTo(rank(b));
    });
    return order;
  }

  Widget _piece(int i, double scale) {
    final item = _items[i];
    final w = item.widthM * scale, h = item.depthM * scale;
    // Small pieces still get a finger-sized touch area.
    final padX = math.max(0.0, (_minTouch - w) / 2), padY = math.max(0.0, (_minTouch - h) / 2);
    return Positioned(
      left: item.xM * scale - padX,
      top: item.yM * scale - padY,
      width: w + padX * 2,
      height: h + padY * 2,
      child: PieceGesture(
        onTouch: (_) => _touch(i),
        onMove: (d) => _move(i, d, scale),
        onRelease: _release,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: padX, vertical: padY),
          child: PlanPiece(
            type: item.furnitureType,
            suggested: item.suggested,
            status: _report.statusOf(i),
            selected: i == _selected,
          ),
        ),
      ),
    );
  }

  Widget _statusLine(AppLocalizations t) {
    final (IconData, String, Color?)? info = switch (_saveState) {
      _SaveState.saving => (Icons.sync, t.layoutSaving, null),
      _SaveState.saved => (Icons.cloud_done_outlined, t.layoutSaved, StatusColours.good),
      _SaveState.failed => (Icons.error_outline, t.layoutSaveFailed, StatusColours.danger),
      _SaveState.idle => _edited || _dirty ? (Icons.edit_outlined, t.layoutEdited, null) : null,
    };
    if (info == null) return const SizedBox(height: 20);
    final row = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(info.$1, size: 16, color: info.$3),
        const SizedBox(width: 6),
        Text(info.$2, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: info.$3)),
      ],
    );
    return _saveState == _SaveState.failed ? InkWell(onTap: _saveNow, child: Padding(padding: const EdgeInsets.all(4), child: row)) : Padding(padding: const EdgeInsets.all(4), child: row);
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({required this.icon, required this.label, required this.onPressed, this.colour});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? colour;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 18, color: onPressed == null ? null : colour),
        label: Text(label, style: TextStyle(color: onPressed == null ? null : colour)),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
      );
}

/// Fit score and the checklist: problems first, then what is fine.
class _Advice extends StatelessWidget {
  const _Advice({required this.report, required this.selected, required this.onSelect, required this.items});

  final LayoutReport report;
  final int? selected;
  final ValueChanged<int> onSelect;
  final List<LayoutItem> items;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final score = report.score;
    final colour = score >= 85 ? StatusColours.good : (score >= 60 ? StatusColours.warning : StatusColours.danger);
    final ordered = [...report.checks]..sort((a, b) => b.status.index.compareTo(a.status.index));
    final mine = selected == null ? const <LayoutCheck>[] : report.checksFor(selected!);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox.square(
                  dimension: 56,
                  child: Stack(fit: StackFit.expand, children: [
                    CircularProgressIndicator(
                      value: score / 100,
                      strokeWidth: 6,
                      color: colour,
                      backgroundColor: colour.withValues(alpha: 0.15),
                    ),
                    Center(child: Text('$score', style: theme.textTheme.titleMedium)),
                  ]),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t.layoutChecksTitle, style: theme.textTheme.titleSmall),
                    Text(t.layoutScore('$score'), style: theme.textTheme.bodySmall),
                    if (selected != null)
                      Text(t.layoutSelected(t.furniture(items[selected!].furnitureType)),
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary)),
                  ]),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!report.hasProblems)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(t.layoutAllGood, style: TextStyle(color: StatusColours.good, fontWeight: FontWeight.w600)),
              ),
            for (final c in ordered) _CheckRow(check: c, highlighted: mine.contains(c), onTap: c.items.isEmpty ? null : () => onSelect(c.items.first)),
          ],
        ),
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.check, required this.highlighted, required this.onTap});

  final LayoutCheck check;
  final bool highlighted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final (icon, colour) = switch (check.status) {
      CheckStatus.pass => (Icons.check_circle_outline, StatusColours.good),
      CheckStatus.warning => (Icons.warning_amber_rounded, StatusColours.warning),
      CheckStatus.error => (Icons.error_outline, StatusColours.danger),
    };
    final text = t.layoutCheckText(check);
    if (text.isEmpty) return const SizedBox.shrink();
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        decoration: highlighted
            ? BoxDecoration(color: colour.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(8))
            : null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: colour),
            const SizedBox(width: 8),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }
}
