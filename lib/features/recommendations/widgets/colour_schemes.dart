import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/models/colour_sets.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/feedback.dart';

export '../../../data/models/colour_sets.dart';

/// Colour sets that v1.24 kept only on the phone. Since v1.25 they live with the room on the
/// server (RoomAnalysis.colourSets); this reads what an older version left on this phone, so
/// it can be moved to the server once and then forgotten here. An in-memory copy stands in when
/// there are no preferences (tests).
class LegacyColourSets {
  LegacyColourSets(this._prefs);

  static final _memory = <String, String>{};

  final SharedPreferences? _prefs;

  static String _listKey(String analysisId) => 'style.schemes.$analysisId';
  static String _activeKey(String analysisId) => 'style.active.$analysisId';

  String? _get(String key) {
    try {
      return _prefs?.getString(key) ?? _memory[key];
    } catch (_) {
      return _memory[key];
    }
  }

  /// What this phone kept for the room (empty when nothing).
  ColourSets load(String analysisId) {
    final raw = _get(_listKey(analysisId));
    if (raw == null) return const ColourSets();
    try {
      return ColourSets.fromJson({'sets': jsonDecode(raw), 'active': _get(_activeKey(analysisId))});
    } catch (_) {
      return const ColourSets();
    }
  }

  Future<void> forget(String analysisId) async {
    _memory
      ..remove(_listKey(analysisId))
      ..remove(_activeKey(analysisId));
    try {
      await _prefs?.remove(_listKey(analysisId));
      await _prefs?.remove(_activeKey(analysisId));
    } catch (_) {
      // Nothing more to do.
    }
  }

  /// For tests: what an older version would have left on the phone.
  static void putForTest(String analysisId, List<ColourScheme> sets, {String? active}) {
    _memory[_listKey(analysisId)] = jsonEncode([for (final s in sets) s.toJson()]);
    if (active != null) _memory[_activeKey(analysisId)] = active;
  }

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

/// When all [ColourSets.max] places are taken: which set to replace. Null = cancelled.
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
