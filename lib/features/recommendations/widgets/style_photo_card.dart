import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
import 'colour_schemes.dart';

/// "Your room in this style": as soon as a style is chosen, the furniture in the user's photo is
/// repainted in that style's colours (its first pick for each type). The user can change any
/// piece (the colour sheet, limited to the style's picks), go back to their own colours, and save
/// the set as one of up to three named colour sets of the room (v1.23, colour_schemes.dart). The
/// set in use is put into the plan: the 2D plan, the 3D view and the photo then use its colours.
class StylePhotoCard extends ConsumerStatefulWidget {
  const StylePhotoCard({
    super.key,
    required this.analysis,
    required this.styleKey,
    required this.styleName,
    required this.palette,
    required this.picksByType,
    this.onPickStyle,
  });

  final RoomAnalysis analysis;
  final String styleKey;
  final String styleName;
  final List<String> palette;

  /// The style's colours per furniture type, best first (e.g. sofa -> its 2 colours).
  final Map<String, List<String>> picksByType;

  /// Switches the style tab to another style (to use a colour set made in that style).
  final ValueChanged<String>? onPickStyle;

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

  SharedPreferences? _prefs() {
    try {
      return ref.read(sharedPreferencesProvider);
    } catch (_) {
      return null;                                // no preferences (tests)
    }
  }

  /// The room's colour sets, kept with the room on the server (v1.25).
  ColourSets get _sets => ref.read(currentAnalysisProvider)?.analysis.colourSets ?? widget.analysis.colourSets;
  List<ColourScheme> get _schemes => _sets.sets;
  String? get _activeId => _sets.active;
  ColourScheme? get _active => _sets.activeSet;

  Future<void> _store(ColourSets sets) => ref.read(currentAnalysisProvider.notifier).saveColourSets(sets);

  /// Sets an older version kept only on this phone go to the server once (if the room has none).
  Future<void> _moveOldSets() async {
    final legacy = LegacyColourSets(_prefs());
    final old = legacy.load(widget.analysis.id);
    if (old.sets.isEmpty) return;
    try {
      if (_schemes.isEmpty) await _store(old);
      await legacy.forget(widget.analysis.id);
      if (mounted) {
        setState(() => _chosen = _startingColours());
        _render();
      }
    } on ApiException {
      // Tried again the next time the card opens.
    }
  }

  /// The colours of [s] for the pieces of this photo.
  Map<String, String> _coloursOf(ColourScheme s) {
    final ids = {for (final i in _items) i.id};
    return {for (final e in s.colours.entries) if (ids.contains(e.key)) e.key: e.value};
  }

  /// The saved set that has exactly the colours shown now (in this style), if any.
  ColourScheme? get _matching =>
      _schemes.where((s) => s.style == widget.styleKey && _same(_coloursOf(s), _chosen)).firstOrNull;

  @override
  void initState() {
    super.initState();
    _chosen = _startingColours();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _render();
      _moveOldSets();
    });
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

  /// The set in use if it was made in this style, else the colours saved in the plan for this
  /// style if there are any, else the style's own.
  Map<String, String> _startingColours() {
    final active = _active;
    if (active != null && active.style == widget.styleKey) return _coloursOf(active);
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

  /// Saves the colours shown now as a named set of this room (replacing one when all three
  /// places are taken), and uses it.
  Future<void> _saveScheme() async {
    final t = context.l10n;
    var schemes = List.of(_schemes);
    String? replace;
    if (schemes.length >= ColourSets.max) {
      replace = await showReplaceSchemeDialog(context, schemes);
      if (replace == null || !mounted) return;
    }
    final number = schemes.where((s) => s.style == widget.styleKey && s.id != replace).length + 1;
    final name = await showSchemeNameDialog(context, initial: t.styleSchemeDefaultName(widget.styleName, number));
    if (name == null || !mounted) return;
    final byType = <String, String>{};
    for (final i in _items) {
      final hex = _chosen[i.id];
      if (hex != null) byType.putIfAbsent(i.className, () => hex);
    }
    final scheme = ColourScheme(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name,
      style: widget.styleKey,
      colours: Map.of(_chosen),
      byType: byType,
      styleColours: {
        for (final e in widget.picksByType.entries)
          if (e.value.isNotEmpty) e.key: e.value.first,
      },
    );
    schemes = [for (final s in schemes) if (s.id != replace) s, scheme];
    try {
      await _store(ColourSets(sets: schemes, active: _activeId == replace ? null : _activeId));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
      return;
    }
    if (!mounted) return;
    await _use(scheme, announce: false);
    if (mounted) showSnack(context, t.stylePhotoSaved);
  }

  /// Uses a saved set: its colours go into the plan (2D plan, 3D view, photo). A set made in
  /// another style switches the style tab to that style first.
  Future<void> _use(ColourScheme scheme, {bool announce = true}) async {
    final t = context.l10n;
    final plan = _plan;
    try {
      await _store(ColourSets(sets: _schemes, active: scheme.id));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
      return;
    }
    if (!mounted) return;
    if (scheme.style != widget.styleKey) {
      widget.onPickStyle?.call(scheme.style);       // the card for that style then shows the set
    } else if (!_same(_coloursOf(scheme), _chosen)) {
      setState(() {
        _chosen = _coloursOf(scheme);
        _split = 0;
      });
      _render();
    }
    if (plan == null) return;
    setState(() => _saving = true);
    try {
      final notifier = ref.read(currentAnalysisProvider.notifier);
      if (widget.analysis.selectedStyle != scheme.style) await notifier.chooseStyle(scheme.style);
      await notifier.saveLayout(scheme.applyTo(plan, {for (final i in _items) i.id}));
      _justSaved = scheme.style;
      try {
        await ref.read(sharedPreferencesProvider).setString(_savedStyleKey, scheme.style);
      } catch (_) {
        // No preferences (tests).
      }
      if (mounted && announce) showSnack(context, t.styleSchemeUsed(scheme.name));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _rename(ColourScheme scheme) async {
    final name = await showSchemeNameDialog(context, initial: scheme.name);
    if (name == null || name == scheme.name) return;
    final schemes = [for (final s in _schemes) s.id == scheme.id ? s.renamed(name) : s];
    try {
      await _store(ColourSets(sets: schemes, active: _activeId));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, context.l10n.apiError(e), error: true);
    }
  }

  Future<void> _delete(ColourScheme scheme) async {
    final t = context.l10n;
    final ok = await confirmDialog(context,
        title: t.styleSchemeDeleteTitle(scheme.name), message: t.styleSchemeDeleteBody);
    if (!ok) return;
    final schemes = [for (final s in _schemes) if (s.id != scheme.id) s];
    try {
      await _store(ColourSets(sets: schemes, active: _activeId == scheme.id ? null : _activeId));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    if (_items.isEmpty) return const SizedBox.shrink();
    // Rebuild when the plan changes (saved here or in the 2D editor).
    final hasPlan = ref.watch(currentAnalysisProvider.select((c) => c?.recommendations?.layout != null));
    ref.watch(currentAnalysisProvider.select((c) => c?.analysis.colourSets));
    final image = _image;
    final aspect = widget.analysis.imageWidth / widget.analysis.imageHeight;
    final matching = _matching;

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
            onPressed: !hasPlan || _saving || matching != null ? null : _saveScheme,
            icon: Icon(matching != null ? Icons.check : Icons.save_outlined),
            label: Text(matching != null ? t.styleSchemeIsSaved(matching.name) : t.styleSchemeSave),
          ),
          const SizedBox(height: 4),
          Text(hasPlan ? t.stylePhotoSaveHint : t.stylePhotoNoPlan,
              textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
          if (_schemes.isNotEmpty) ...[
            const Divider(height: 24),
            Text(t.styleSchemesTitle(_schemes.length), style: theme.textTheme.titleSmall),
            Text(t.styleSchemesHint, style: theme.textTheme.bodySmall),
            for (final s in _schemes) _schemeTile(t, theme, s, hasPlan),
          ],
        ]),
      ),
    );
  }

  Widget _schemeTile(AppLocalizations t, ThemeData theme, ColourScheme s, bool hasPlan) {
    final inUse = s.id == _activeId;
    final dots = {...s.colours.values, ...s.styleColours.values}.take(5).toList();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      enabled: hasPlan && !_saving,
      onTap: inUse && s.style == widget.styleKey ? null : () => _use(s),
      leading: SizedBox(
        width: 56,
        child: Wrap(spacing: 2, runSpacing: 2, children: [
          for (final hex in dots)
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: colorFromHex(hex),
                shape: BoxShape.circle,
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
            ),
        ]),
      ),
      title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(inUse ? '${t.styleName(s.style)} · ${t.styleSchemeInUse}' : t.styleName(s.style)),
      trailing: PopupMenuButton<String>(
        tooltip: t.styleSchemeMore,
        onSelected: (v) => v == 'rename' ? _rename(s) : _delete(s),
        itemBuilder: (_) => [
          PopupMenuItem(value: 'rename', child: Text(t.styleSchemeRename)),
          PopupMenuItem(value: 'delete', child: Text(t.actionDelete)),
        ],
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
