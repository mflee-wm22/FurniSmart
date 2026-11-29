import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/colour_utils.dart';
import '../../../data/models/piece_colours.dart';
import '../../../data/models/recommendations.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/colour_palette.dart';
import '../../../shared/widgets/feedback.dart';
import 'geometry.dart';
import 'layout_check_text.dart';
import 'layout_checker.dart';
import 'layout_note_text.dart';
import 'layout_planner.dart';
import 'piece_catalog.dart';
import 'piece_gesture.dart';
import 'plan_compare.dart' show samePlan;
import 'plan_pieces.dart';
import 'size_dialog.dart';

enum _SaveState { idle, saving, saved, failed }

/// Everything an undo has to bring back.
class _Snapshot {
  const _Snapshot(this.items, this.openings);
  final List<LayoutItem> items;
  final List<LayoutOpening> openings;
}

/// Drag-and-drop 2D plan with live advice.
///
/// * "Arrange for me" places every piece by interior-design rules and says why.
/// * Drag a piece (or a door or window) to move it; pieces snap to a 5 cm grid and magnet to walls.
/// * Tap a piece to change its size, rotate or remove it. "Add a piece" asks for the real size.
/// * Doors and windows can be added, moved along a wall, moved to another wall and resized.
/// * After every change the layout is judged again ([checkLayout]) and shown as a fit score
///   plus a checklist, so the user knows whether a position works.
/// * Changes are saved automatically a moment after the last edit.
class LayoutEditor extends StatefulWidget {
  const LayoutEditor({
    super.key,
    required this.plan,
    required this.edited,
    required this.onSave,
    required this.onReset,
    this.colours = const [],
    this.stylePicks = const {},
    this.pieceColours,
    this.onShow3D,
  });

  /// How the 3D view colours pieces without a colour of their own (v1.29): with it, every piece in
  /// the 2D plan has the same colour as in the 3D view (photo pieces their photo colour too).
  final PieceColours? pieceColours;

  final LayoutPlan plan;

  /// "3D view" of the plan as it is now (unsaved changes included). Null = no button.
  final void Function(LayoutPlan plan)? onShow3D;

  /// Colours recommended for this room (#RRGGBB, best first). New pieces are drawn in the first one
  /// and any piece can be given one of them, so the plan shows the colours the app suggests.
  final List<String> colours;

  /// The chosen style's colours per furniture type, best first. A new piece with no colour of its
  /// own is drawn in its type's first one (as in the 3D view), and they are offered first when
  /// the user colours a piece.
  final Map<String, List<String>> stylePicks;

  /// True if the stored layout was already changed by the user.
  final bool edited;

  /// Persist the whole plan. Should throw [ApiException] on failure.
  final Future<void> Function(LayoutPlan plan) onSave;

  /// Replace the layout with a freshly generated suggestion.
  final Future<void> Function() onReset;

  /// Picks the next "Arrange for me" layout (tests set a seeded one).
  @visibleForTesting
  static math.Random arrangeRandom = math.Random();

  @override
  State<LayoutEditor> createState() => _LayoutEditorState();
}

class _LayoutEditorState extends State<LayoutEditor> with AutomaticKeepAliveClientMixin {
  static const _grid = 0.05;
  static const _wallMagnet = 0.12;
  static const _autosaveDelay = Duration(milliseconds: 1200);
  static const _minTouch = 44.0;
  static const _maxPieces = 40;
  static const _maxOpenings = 12;
  static const _dragThreshold = 6.0; // logical px before a touch counts as a drag
  static const _openingThickness = 0.14; // metres, the symbol on the wall

  late List<LayoutItem> _items = List.of(widget.plan.items);
  late List<LayoutOpening> _openings = List.of(widget.plan.openings);
  final _undo = <_Snapshot>[];
  late LayoutReport _report = checkLayout(widget.plan);
  late bool _edited = widget.edited;
  List<PlanNote>? _notes; // why the planner put things where it did (until the next manual edit)
  int? _selected; // a piece
  int? _selectedOpening; // or a door/window
  bool _dirty = false;
  int _revision = 0;
  Timer? _timer;
  _SaveState _saveState = _SaveState.idle;

  Offset? _dragRaw; // un-snapped position (metres) of the piece being dragged
  Offset _travel = Offset.zero; // finger movement since touching, until it becomes a drag
  bool _dragging = false;
  double? _openingRaw;
  double _openingTravel = 0;
  bool _openingDragging = false;

  @override
  bool get wantKeepAlive => true;

  LayoutPlan get _plan => widget.plan.withItems(_items).withOpenings(_openings);
  double get _length => widget.plan.roomLengthM;
  double get _width => widget.plan.roomWidthM;

  @override
  void didUpdateWidget(LayoutEditor old) {
    super.didUpdateWidget(old);
    // A new plan from outside (regenerated recommendations) replaces ours,
    // unless the user has unsaved changes in flight.
    if (!identical(old.plan, widget.plan) && !_dirty && _saveState != _SaveState.saving) {
      _items = List.of(widget.plan.items);
      _openings = List.of(widget.plan.openings);
      _undo.clear();
      _selected = null;
      _selectedOpening = null;
      _notes = null;
      _edited = widget.edited;
      _report = checkLayout(widget.plan);
    } else if (!identical(old.plan, widget.plan) && old.plan.items.length == widget.plan.items.length) {
      // Colours changed elsewhere (a colour set used on the style page) while a move here is not
      // saved yet: keep both, so the save that follows does not put the old colours back.
      final items = List.of(_items);
      var changed = false;
      for (var i = 0; i < widget.plan.items.length && i < items.length; i++) {
        final was = old.plan.items[i], now = widget.plan.items[i];
        if (was.colourHex != now.colourHex && items[i].furnitureType == now.furnitureType) {
          items[i] = items[i].withColour(now.colourHex);
          changed = true;
        }
      }
      if (changed) setState(() => _items = items);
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
    _undo.add(_Snapshot(List.of(_items), List.of(_openings)));
    if (_undo.length > 50) _undo.removeAt(0);
  }

  void _commit({List<LayoutItem>? items, List<LayoutOpening>? openings, bool pushUndo = true, List<PlanNote>? notes}) {
    if (pushUndo) _pushUndo();
    setState(() {
      _items = items ?? _items;
      _openings = openings ?? _openings;
      _notes = notes;
      _report = checkLayout(_plan);
      _dirty = true;
      _revision++;
      _saveState = _SaveState.idle;
    });
    _scheduleSave();
  }

  void _scheduleSave() {
    _timer?.cancel();
    _timer = Timer(_autosaveDelay, _saveNow);
  }

  /// Opens a view of the plan as it is now; unsaved changes are saved first (in the background).
  void _show(void Function(LayoutPlan plan) open) {
    if (_dirty) {
      _timer?.cancel();
      unawaited(_saveNow());
    }
    open(_plan);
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

  /// A change while dragging: no undo step per frame (one was pushed when the drag began).
  void _liveUpdate({List<LayoutItem>? items, List<LayoutOpening>? openings}) {
    setState(() {
      _items = items ?? _items;
      _openings = openings ?? _openings;
      _notes = null;
      _report = checkLayout(_plan);
      _dirty = true;
      _revision++;
    });
  }

  // --- dragging a piece ------------------------------------------------------

  /// A finger landed on piece [i]: select it. It only becomes a drag after a few pixels of movement,
  /// so a plain tap changes nothing.
  void _touch(int i) {
    setState(() {
      _selected = i;
      _selectedOpening = null;
    });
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
    _liveUpdate(items: List.of(_items)..[i] = moved);
  }

  void _release() {
    if (!_dragging) return;
    _dragging = false;
    _dragRaw = null;
    _scheduleSave();
    setState(() => _saveState = _SaveState.idle);
  }

  /// Grid snap, then a magnet to the nearest wall, then keep the piece inside the room.
  double _snapAxis(double value, double size, double room) {
    var v = (value / _grid).round() * _grid;
    if (v < _wallMagnet) v = 0;
    if (room - (v + size) < _wallMagnet) v = room - size;
    return math.max(0, math.min(v, room - size));
  }

  // --- dragging a door or window ----------------------------------------------

  void _openingTouch(int i) {
    setState(() {
      _selectedOpening = i;
      _selected = null;
    });
    _openingTravel = 0;
    _openingDragging = false;
    _openingRaw = null;
  }

  void _openingMove(int i, Offset deltaPx, double pxPerMetre) {
    final o = _openings[i];
    final wall = Wall.parse(o.wall);
    final along = wall.alongX ? deltaPx.dx : deltaPx.dy;
    if (!_openingDragging) {
      _openingTravel += along;
      if (_openingTravel.abs() < _dragThreshold) return;
      _openingDragging = true;
      _pushUndo();
      _openingRaw = o.offsetM + _openingTravel / pxPerMetre;
    } else {
      _openingRaw = _openingRaw! + along / pxPerMetre;
    }
    final run = wallLength(wall, _length, _width);
    final snapped = ((_openingRaw! / _grid).round() * _grid).clamp(0.0, math.max(0.0, run - o.widthM)).toDouble();
    _liveUpdate(openings: List.of(_openings)..[i] = o.copyWith(offsetM: snapped));
  }

  void _openingRelease() {
    if (!_openingDragging) return;
    _openingDragging = false;
    _openingRaw = null;
    _scheduleSave();
    setState(() => _saveState = _SaveState.idle);
  }

  // --- actions ----------------------------------------------------------------

  /// "Arrange for me": up to three layouts to choose from (only one when the room allows no other).
  /// "Arrange for me" (v1.29): the best layout first; pressed again right after, another of the
  /// planner's layouts at random (never the one on screen), so each press tries something new.
  void _arrange() {
    final plan = _plan;
    final results = arrangeLayouts(plan);
    if (results.isEmpty) return;
    final shown = [for (var i = 0; i < results.length; i++) if (samePlan(plan.withItems(results[i].items), plan)) i];
    final others = [for (var i = 0; i < results.length; i++) if (!shown.contains(i)) i];
    final pick = shown.isEmpty || others.isEmpty ? 0 : others[LayoutEditor.arrangeRandom.nextInt(others.length)];
    final result = results[pick];
    setState(() {
      _selected = null;
      _selectedOpening = null;
    });
    _commit(items: result.items, notes: result.notes);
  }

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
    _commit(items: List.of(_items)..[i] = rotated);
  }

  void _remove(int i) {
    setState(() => _selected = null);
    _commit(items: List.of(_items)..removeAt(i));
  }

  void _mirror() {
    final mirrored = [for (final it in _items) it.copyWith(xM: math.max(0, _length - it.xM - it.widthM))];
    // Doors and windows on the walls that run along x flip with the room; side walls swap.
    final openings = [
      for (final o in _openings)
        switch (Wall.parse(o.wall)) {
          Wall.top || Wall.bottom => o.copyWith(offsetM: math.max(0.0, _length - o.offsetM - o.widthM)),
          Wall.left => o.copyWith(wall: 'right'),
          Wall.right => o.copyWith(wall: 'left'),
        },
    ];
    setState(() {
      _selected = null;
      _selectedOpening = null;
    });
    _commit(items: mirrored, openings: openings);
  }

  void _undoLast() {
    if (_undo.isEmpty) return;
    final previous = _undo.removeLast();
    setState(() {
      _selected = null;
      _selectedOpening = null;
    });
    _commit(items: previous.items, openings: previous.openings, pushUndo: false);
  }

  /// Change the real size of the selected piece (the user measured their own furniture).
  Future<void> _resize(int i) async {
    final t = context.l10n;
    final item = _items[i];
    final result = await showSizeDialog(
      context,
      title: t.layoutSizeTitle(t.furniture(item.furnitureType)),
      widthM: item.widthM,
      depthM: item.depthM,
      maxWidthM: _length,
      maxDepthM: _width,
    );
    if (result == null || !mounted) return;
    final (w, d) = (result.$1, result.$2!);
    _commit(
      items: List.of(_items)
        ..[i] = item.copyWith(
          widthM: w,
          depthM: d,
          xM: math.max(0, math.min(item.xM, _length - w)),
          yM: math.max(0, math.min(item.yM, _width - d)),
        ),
    );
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
    final (defW, defD) = pieceCatalog[type]!;
    // The user's piece is rarely the catalogue size: ask for the real one.
    final size = await showSizeDialog(
      context,
      title: t.layoutSizeTitle(t.furniture(type)),
      widthM: math.min(defW, _length),
      depthM: math.min(defD, _width),
      maxWidthM: _length,
      maxDepthM: _width,
    );
    if (size == null || !mounted) return;
    final (w, d) = (size.$1, size.$2!);
    final spot = _freeSpot(w, d, isRug: type == 'rug');
    _commit(items: [..._items, LayoutItem(furnitureType: type, xM: spot.dx, yM: spot.dy, widthM: w, depthM: d, suggested: true)]);
    setState(() {
      _selected = _items.length - 1;
      _selectedOpening = null;
    });
  }

  /// First position, nearest the room centre, where the new piece touches no other piece or door swing.
  Offset _freeSpot(double w, double d, {required bool isRug}) {
    final centre = Offset((_length - w) / 2, (_width - d) / 2);
    if (isRug) return centre;
    final swings = [for (final o in _openings) if (o.isDoor) doorSwing(o, _length, _width)];
    Offset best = centre;
    var bestDistance = double.infinity;
    var found = false;
    for (var x = 0.0; x <= _length - w + 1e-6; x += 0.25) {
      for (var y = 0.0; y <= _width - d + 1e-6; y += 0.25) {
        final box = Box(x, y, w, d);
        final free = _items.every((o) => o.furnitureType == 'rug' || !box.overlaps(Box.of(o))) &&
            swings.every((s) => !box.overlaps(s));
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

  // --- colours --------------------------------------------------------------------

  /// The colour a piece is drawn in: the user's choice, else the room's best recommended colour
  /// for new pieces. Pieces that already exist keep the plain look unless the user colours them.
  Color? _colourOf(LayoutItem item) {
    final hex = _hexOf(item);
    return hex == null ? null : colorFromHex(hex);
  }

  /// The piece's colour: as in the 3D view when its colours are known, else (loading, offline)
  /// the user's choice or the new-piece colour below.
  String? _hexOf(LayoutItem item) => widget.pieceColours?.of(item) ?? item.colourHex ?? _newPieceColour(item);

  /// A new piece without a colour of its own: the style's colour for its type, else the room's
  /// best recommended colour.
  String? _newPieceColour(LayoutItem item) =>
      item.suggested ? (widget.stylePicks[item.furnitureType]?.firstOrNull ?? widget.colours.firstOrNull) : null;

  Future<void> _pickColour(int i) async {
    final t = context.l10n;
    final item = _items[i];
    final current = _hexOf(item);
    final options = {...?widget.stylePicks[item.furnitureType], ...widget.colours}.toList();
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.layoutColourTitle(t.furniture(item.furnitureType)), style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(t.layoutColourHint, style: Theme.of(ctx).textTheme.bodySmall),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final hex in options)
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => Navigator.pop(ctx, hex),
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                              color: hex.toLowerCase() == current?.toLowerCase()
                                  ? Theme.of(ctx).colorScheme.primary
                                  : Colors.transparent,
                              width: 3),
                        ),
                        child: ColourChip(hex: hex),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextButton(onPressed: () => Navigator.pop(ctx, ''), child: Text(t.layoutColourDefault)),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    _commit(items: List.of(_items)..[i] = item.withColour(picked.isEmpty ? null : picked));
  }

  // --- doors and windows ---------------------------------------------------------

  void _addOpening(String kind) {
    if (_openings.length >= _maxOpenings) return;
    final width = kind == 'door' ? 0.9 : 1.2;
    // First wall with a free stretch, starting with the wall seen in the photo.
    for (final wall in const [Wall.top, Wall.right, Wall.bottom, Wall.left]) {
      final run = wallLength(wall, _length, _width);
      if (width > run) continue;
      final taken = [for (final o in _openings) if (o.wall == wall.name) (o.offsetM, o.offsetM + o.widthM)];
      final centred = (run - width) / 2;
      final candidates = [centred, for (var off = 0.0; off <= run - width + 1e-9; off += 0.1) off];
      for (final off in candidates) {
        final clash = taken.any((t) => off < t.$2 + 0.1 && t.$1 < off + width + 0.1);
        if (clash) continue;
        _commit(openings: [..._openings, LayoutOpening(kind: kind, wall: wall.name, offsetM: off, widthM: width)]);
        setState(() {
          _selectedOpening = _openings.length - 1;
          _selected = null;
        });
        return;
      }
    }
  }

  void _nextWall(int i) {
    final o = _openings[i];
    final next = Wall.parse(o.wall).next;
    final run = wallLength(next, _length, _width);
    if (o.widthM > run) return;
    _commit(openings: List.of(_openings)..[i] = o.copyWith(wall: next.name, offsetM: math.min(o.offsetM, run - o.widthM)));
  }

  Future<void> _resizeOpening(int i) async {
    final t = context.l10n;
    final o = _openings[i];
    final run = wallLength(Wall.parse(o.wall), _length, _width);
    final result = await showSizeDialog(
      context,
      title: t.layoutSizeTitle(o.isDoor ? t.furnDoor : t.furnWindow),
      widthM: o.widthM,
      maxWidthM: math.min(run, 4.0),
      minM: 0.4,
      widthLabel: t.layoutSizeLength,
    );
    if (result == null || !mounted) return;
    final w = result.$1;
    _commit(openings: List.of(_openings)..[i] = o.copyWith(widthM: w, offsetM: math.min(o.offsetM, run - w)));
  }

  void _removeOpening(int i) {
    setState(() => _selectedOpening = null);
    _commit(openings: List.of(_openings)..removeAt(i));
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
    final selectedOpening = _selectedOpening != null && _selectedOpening! < _openings.length ? _selectedOpening : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: _items.isEmpty ? null : _arrange,
          icon: const Icon(Icons.auto_fix_high),
          label: Text(t.layoutArrange),
        ),
        const SizedBox(height: 12),
        // The longer explanations (Arrange for me, 3D, colours) are in the page's first-time tip
        // and its "How to use this page" sheet (v1.28), so the plan itself stays short.
        Text(t.layoutEditHint, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        _toolbar(t, selected, selectedOpening),
        const SizedBox(height: 8),
        Text('${t.layoutBackWall} · ${_metres(_length)} m',
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 4),
        Row(
          children: [
            RotatedBox(
              quarterTurns: 3,
              child: Text('${_metres(_width)} m', style: Theme.of(context).textTheme.labelSmall),
            ),
            const SizedBox(width: 4),
            Expanded(child: _canvas()),
          ],
        ),
        const SizedBox(height: 4),
        Text(t.layoutCamera, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelSmall),
        if (widget.onShow3D != null) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _items.isEmpty ? null : () => _show(widget.onShow3D!),
            icon: const Icon(Icons.view_in_ar),
            label: Text(t.roomViewButton),
          ),
        ],
        if (selected != null) ...[
          const SizedBox(height: 4),
          Text(_pieceInfo(t, selected),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
        ],
        const SizedBox(height: 8),
        PlanLegend(showOpenings: _openings.isNotEmpty),
        const SizedBox(height: 4),
        _statusLine(t),
        if (_notes != null && _notes!.isNotEmpty) ...[
          const SizedBox(height: 8),
          _NotesCard(notes: _notes!, onHide: () => setState(() => _notes = null)),
        ],
        const SizedBox(height: 12),
        _Advice(
          report: _report,
          selected: selected,
          onSelect: (i) => setState(() {
            _selected = i;
            _selectedOpening = null;
          }),
          items: _items,
        ),
      ],
    );
  }

  static String _metres(double m) => m.toStringAsFixed(m == m.roundToDouble() ? 1 : 2);

  /// "Sofa: 2.10 × 0.90 m, 0.00 m from the nearest wall" for the selected piece.
  String _pieceInfo(AppLocalizations t, int i) {
    final b = Box.of(_items[i]);
    final gap = [b.x, b.y, _length - b.x2, _width - b.y2].reduce(math.min).clamp(0.0, double.infinity);
    return t.layoutPieceInfo(t.furniture(_items[i].furnitureType), b.w.toStringAsFixed(2),
        b.d.toStringAsFixed(2), gap.toStringAsFixed(2));
  }

  Widget _toolbar(AppLocalizations t, int? selected, int? selectedOpening) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        _ToolButton(icon: Icons.undo, label: t.layoutUndo, onPressed: _undo.isEmpty ? null : _undoLast),
        _ToolButton(icon: Icons.flip, label: t.layoutMirror, onPressed: _items.isEmpty && _openings.isEmpty ? null : _mirror),
        _ToolButton(icon: Icons.add, label: t.layoutAddPiece, onPressed: _items.length >= _maxPieces ? null : _add),
        _ToolButton(icon: Icons.door_front_door_outlined, label: t.layoutAddDoor, onPressed: () => _addOpening('door')),
        _ToolButton(icon: Icons.window_outlined, label: t.layoutAddWindow, onPressed: () => _addOpening('window')),
        if (selected != null) ...[
          _ToolButton(icon: Icons.straighten, label: t.layoutSize, onPressed: () => _resize(selected)),
          _ToolButton(icon: Icons.rotate_90_degrees_cw, label: t.layoutRotate, onPressed: () => _rotate(selected)),
          if (widget.colours.isNotEmpty)
            _ToolButton(icon: Icons.palette_outlined, label: t.layoutColour, onPressed: () => _pickColour(selected)),
          _ToolButton(
              icon: Icons.delete_outline,
              label: t.layoutRemove,
              onPressed: () => _remove(selected),
              colour: Theme.of(context).colorScheme.error),
        ],
        if (selectedOpening != null) ...[
          _ToolButton(icon: Icons.straighten, label: t.layoutSize, onPressed: () => _resizeOpening(selectedOpening)),
          _ToolButton(icon: Icons.turn_right, label: t.layoutNextWall, onPressed: () => _nextWall(selectedOpening)),
          _ToolButton(
              icon: Icons.delete_outline,
              label: t.layoutRemove,
              onPressed: () => _removeOpening(selectedOpening),
              colour: Theme.of(context).colorScheme.error),
        ],
        if (_edited) _ToolButton(icon: Icons.restart_alt, label: t.layoutReset, onPressed: _reset),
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
              // A faint 1 m grid, so distances can be judged by eye.
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(painter: _MetreGrid(scale, scheme.outline.withValues(alpha: 0.18))),
                ),
              ),
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() {
                    _selected = null;
                    _selectedOpening = null;
                  }),
                ),
              ),
              for (final o in _openings)
                if (o.isDoor) _swing(o, scale),
              for (final i in _paintOrder()) _piece(i, scale),
              for (var i = 0; i < _openings.length; i++) _opening(i, scale),
            ],
          ),
        );
      }),
    );
  }

  /// The floor a door needs to swing open, drawn under the furniture.
  Widget _swing(LayoutOpening o, double scale) {
    final box = doorSwing(o, _length, _width);
    return Positioned(
      left: box.x * scale,
      top: box.y * scale,
      width: box.w * scale,
      height: box.d * scale,
      child: IgnorePointer(
        child: CustomPaint(painter: DoorSwingPainter(wall: o.wall, colour: StatusColours.warning)),
      ),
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
            colour: _colourOf(item),
            back: pieceBack(_items, i, _length, _width),
          ),
        ),
      ),
    );
  }

  /// A door or window symbol just inside its wall, with a finger-sized touch area reaching into the room.
  Widget _opening(int i, double scale) {
    final o = _openings[i];
    final wall = Wall.parse(o.wall);
    final band = openingBand(o, _length, _width, thickness: _openingThickness);
    final bandW = band.w * scale, bandH = band.d * scale;
    // Grow the touch area along the wall to a finger width, and into the room only
    // (outside the plan it could not be touched).
    final alongX = wall.alongX;
    final growAlong = math.max(0.0, ((alongX ? _minTouch - bandW : _minTouch - bandH)) / 2);
    final growInto = math.max(0.0, (alongX ? _minTouch - bandH : _minTouch - bandW));
    final left = band.x * scale - (alongX ? growAlong : (wall == Wall.right ? growInto : 0));
    final top = band.y * scale - (alongX ? (wall == Wall.bottom ? growInto : 0) : growAlong);
    final width = bandW + (alongX ? growAlong * 2 : growInto);
    final height = bandH + (alongX ? growInto : growAlong * 2);
    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: PieceGesture(
        onTouch: (_) => _openingTouch(i),
        onMove: (d) => _openingMove(i, d, scale),
        onRelease: _openingRelease,
        child: Padding(
          padding: EdgeInsets.only(
            left: alongX ? growAlong : (wall == Wall.right ? growInto : 0),
            right: alongX ? growAlong : (wall == Wall.left ? growInto : 0),
            top: alongX ? (wall == Wall.bottom ? growInto : 0) : growAlong,
            bottom: alongX ? (wall == Wall.top ? growInto : 0) : growAlong,
          ),
          child: OpeningSymbol(isDoor: o.isDoor, selected: i == _selectedOpening),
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
    final row = Padding(
      padding: const EdgeInsets.all(4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(info.$1, size: 16, color: info.$3),
          const SizedBox(width: 6),
          Text(info.$2, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: info.$3)),
        ],
      ),
    );
    return _saveState == _SaveState.failed ? InkWell(onTap: _saveNow, child: row) : row;
  }
}

class _MetreGrid extends CustomPainter {
  _MetreGrid(this.pxPerMetre, this.colour);

  final double pxPerMetre;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    if (pxPerMetre < 8) return;
    final paint = Paint()
      ..color = colour
      ..strokeWidth = 1;
    for (var x = pxPerMetre; x < size.width - 1; x += pxPerMetre) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = pxPerMetre; y < size.height - 1; y += pxPerMetre) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_MetreGrid old) => old.pxPerMetre != pxPerMetre || old.colour != colour;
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

/// "Why it is arranged this way": the planner's reasons, one per rule it applied.
class _NotesCard extends StatelessWidget {
  const _NotesCard({required this.notes, required this.onHide});

  final List<PlanNote> notes;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final rows = [for (final n in notes) (n, t.layoutNoteText(n))].where((r) => r.$2.isNotEmpty).toList();
    return Card(
      color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(Icons.lightbulb_outline, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(t.layoutNotesTitle, style: theme.textTheme.titleSmall)),
              TextButton(onPressed: onHide, child: Text(t.layoutNotesClose)),
            ]),
            const SizedBox(height: 4),
            for (final (note, text) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      note.code == 'unplaced' ? Icons.info_outline : Icons.check,
                      size: 18,
                      color: note.code == 'unplaced' ? StatusColours.warning : StatusColours.good,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(text)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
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
                child: Text(t.layoutAllGood, style: const TextStyle(color: StatusColours.good, fontWeight: FontWeight.w600)),
              ),
            for (final c in ordered)
              _CheckRow(check: c, highlighted: mine.contains(c), onTap: c.items.isEmpty ? null : () => onSelect(c.items.first)),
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
