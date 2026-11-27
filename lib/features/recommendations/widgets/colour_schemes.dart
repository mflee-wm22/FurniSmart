import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/models/recommendations.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/feedback.dart';

/// A named set of furniture colours for one room (v1.23): up to [ColourSchemeStore.max] per room,
/// so the user can keep e.g. "MUJI light" and "Nordic blue" and switch between them. Using one
/// puts its colours into the plan, which the 2D plan, the 3D view and the photo then show.
class ColourScheme {
  const ColourScheme({
    required this.id,
    required this.name,
    required this.style,
    required this.colours,
    this.byType = const {},
    this.styleColours = const {},
  });

  factory ColourScheme.fromJson(Map<String, dynamic> j) => ColourScheme(
        id: j['id'] as String,
        name: j['name'] as String,
        style: j['style'] as String,
        colours: Map<String, String>.from(j['colours'] as Map? ?? const {}),
        byType: Map<String, String>.from(j['by_type'] as Map? ?? const {}),
        styleColours: Map<String, String>.from(j['style_colours'] as Map? ?? const {}),
      );

  final String id;
  final String name;

  /// The style it was made in (muji, nordic, ...).
  final String style;

  /// Detected furniture id -> #RRGGBB (a piece not in here keeps its own colour from the photo).
  final Map<String, String> colours;

  /// Furniture type -> #RRGGBB, for plans from before v1.20 whose pieces do not say which
  /// detection they are.
  final Map<String, String> byType;

  /// Furniture type -> the style's first colour, for the plan's new (suggested) pieces.
  final Map<String, String> styleColours;

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'style': style, 'colours': colours, 'by_type': byType, 'style_colours': styleColours};

  ColourScheme renamed(String name) => ColourScheme(
      id: id, name: name, style: style, colours: colours, byType: byType, styleColours: styleColours);

  /// [plan] with this set's colours: pieces from the photo get their colour (or lose it when kept
  /// as in the photo), new pieces get the style's colour for their type.
  LayoutPlan applyTo(LayoutPlan plan, Set<String> photoIds) => plan.withItems([
        for (final p in plan.items)
          if (p.photoId != null && photoIds.contains(p.photoId))
            p.withColour(colours[p.photoId])
          else if (p.photoId == null && !p.suggested && byType.containsKey(p.furnitureType))
            p.withColour(byType[p.furnitureType])
          else if (p.suggested && styleColours.containsKey(p.furnitureType))
            p.withColour(styleColours[p.furnitureType])
          else
            p,
      ]);
}

/// Keeps each room's colour sets on the phone (SharedPreferences), with an in-memory copy when
/// there are no preferences (tests).
class ColourSchemeStore {
  ColourSchemeStore(this._prefs);

  static const max = 3;
  static final _memory = <String, String>{};

  final SharedPreferences? _prefs;

  String _listKey(String analysisId) => 'style.schemes.$analysisId';
  String _activeKey(String analysisId) => 'style.active.$analysisId';

  String? _get(String key) {
    try {
      return _prefs?.getString(key) ?? _memory[key];
    } catch (_) {
      return _memory[key];
    }
  }

  Future<void> _set(String key, String? value) async {
    if (value == null) {
      _memory.remove(key);
    } else {
      _memory[key] = value;
    }
    try {
      if (value == null) {
        await _prefs?.remove(key);
      } else {
        await _prefs?.setString(key, value);
      }
    } catch (_) {
      // The in-memory copy is enough.
    }
  }

  List<ColourScheme> load(String analysisId) {
    final raw = _get(_listKey(analysisId));
    if (raw == null) return [];
    try {
      return [for (final e in jsonDecode(raw) as List) ColourScheme.fromJson(e as Map<String, dynamic>)];
    } catch (_) {
      return [];
    }
  }

  Future<void> save(String analysisId, List<ColourScheme> schemes) =>
      _set(_listKey(analysisId), jsonEncode([for (final s in schemes.take(max)) s.toJson()]));

  String? activeId(String analysisId) => _get(_activeKey(analysisId));

  Future<void> setActive(String analysisId, String? id) => _set(_activeKey(analysisId), id);

  /// For tests: forget everything kept in memory.
  static void clearMemory() => _memory.clear();
}

/// Asks for a colour set's name. Null = cancelled.
Future<String?> showSchemeNameDialog(BuildContext context, {required String initial}) =>
    showDialog<String>(context: context, builder: (_) => _NameDialog(initial: initial));

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initial});
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _done() {
    final name = _controller.text.trim();
    Navigator.pop(context, name.isEmpty ? widget.initial : name);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return AlertDialog(
      title: Text(t.styleSchemeNameTitle),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 30,
        decoration: InputDecoration(labelText: t.styleSchemeNameLabel),
        onSubmitted: (_) => _done(),
      ),
      actions: [DialogActions(confirmLabel: t.actionSave, onConfirm: _done)],
    );
  }
}

/// When all [ColourSchemeStore.max] places are taken: which set to replace. Null = cancelled.
Future<String?> showReplaceSchemeDialog(BuildContext context, List<ColourScheme> schemes) => showDialog<String>(
      context: context,
      builder: (ctx) {
        final t = ctx.l10n;
        return AlertDialog(
          title: Text(t.styleSchemeReplaceTitle),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(t.styleSchemeReplaceBody),
            const SizedBox(height: 8),
            for (final s in schemes)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.swap_horiz),
                title: Text(s.name),
                subtitle: Text(t.styleName(s.style)),
                onTap: () => Navigator.pop(ctx, s.id),
              ),
          ]),
          actions: [
            OutlinedButton(onPressed: () => Navigator.pop(ctx), child: Text(t.actionCancel)),
          ],
        );
      },
    );
